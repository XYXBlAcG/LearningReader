import AVFoundation
import Foundation
import LearningCore
import UIKit

struct EnglishListeningItem: Identifiable, Equatable {
    let sectionID: String
    let sectionTitle: String
    let clip: EnglishPaper.AudioClip
    let url: URL

    var id: String { clip.id }
}

enum EnglishListeningPolicy {
    static func isLocked(_ clip: EnglishPaper.AudioClip, in section: EnglishPaper.Section,
                         attempt: EnglishAttempt) -> Bool {
        attempt.runMode == .exam && section.playbackPolicy.playLimit == .once && attempt.hasPlayedAudio(clip.id)
    }

    static func transcriptVisible(in section: EnglishPaper.Section, attempt: EnglishAttempt,
                                  submitted: Bool) -> Bool {
        if attempt.runMode == .debug { return section.playbackPolicy.transcriptPolicy != .never }
        switch section.playbackPolicy.transcriptPolicy {
        case .always:
            return true
        case .never:
            return false
        case .afterSubmit:
            return submitted || attempt.isComplete
        case .afterAudio:
            let clips = section.audioClips
            return !clips.isEmpty && clips.allSatisfy { attempt.audio?.completed.contains($0.id) == true }
        }
    }
}

@MainActor
final class EnglishListeningController: NSObject, ObservableObject {
    enum State: Equatable {
        case idle, playing, paused, waiting, finished, failed(String)
    }

    @Published private(set) var state: State = .idle
    @Published private(set) var item: EnglishListeningItem?
    @Published private(set) var currentTime: Double = 0
    @Published private(set) var duration: Double = 0
    @Published private(set) var partID: String?
    @Published private(set) var queueCount = 0
    @Published private(set) var index = 0

    var onStart: ((EnglishListeningItem) -> Void)?
    var onProgress: ((EnglishListeningItem, Double) -> Void)?
    var onFinish: ((EnglishListeningItem) -> Void)?
    var onQueueFinish: (() -> Void)?

    private var player: AVAudioPlayer?
    private var queue: [EnglishListeningItem] = []
    private var timer: Timer?
    private var advanceWork: DispatchWorkItem?
    private var interruptionObserver: NSObjectProtocol?
    private var endTime: Double = 0
    private var allowPause = true
    private var interrupted = false
    private var finishing = false
    private var previousIdleTimerDisabled = false
    private var changedIdleTimer = false

    var isPlaying: Bool { state == .playing }

    func play(_ items: [EnglishListeningItem], partID: String, allowPause: Bool = true) {
        guard !items.isEmpty else { return }
        if self.partID == partID {
            if state == .paused { resume(); return }
            if state == .playing || state == .waiting { return }
        }
        stop()
        guard configureSession() else { return }
        observeInterruptions()
        queue = items
        queueCount = items.count
        index = 0
        self.partID = partID
        self.allowPause = allowPause
        startCurrent()
    }

    func pause() {
        guard state == .playing, let player else { return }
        player.pause()
        currentTime = player.currentTime
        state = .paused
        timer?.invalidate()
        timer = nil
        restoreIdleTimer()
        if let item { onProgress?(item, currentTime) }
    }

    func resume() {
        guard state == .paused, let player else { return }
        guard player.play() else {
            fail("音频无法继续播放，请重新选择文件。")
            return
        }
        state = .playing
        startTimer()
        preventIdleSleep()
    }

    func stop() {
        if let item { onProgress?(item, player?.currentTime ?? currentTime) }
        advanceWork?.cancel()
        advanceWork = nil
        timer?.invalidate()
        timer = nil
        finishing = false
        player?.stop()
        player = nil
        queue = []
        queueCount = 0
        index = 0
        item = nil
        partID = nil
        currentTime = 0
        duration = 0
        state = .idle
        restoreIdleTimer()
        deactivateSession()
    }

    private func startCurrent() {
        guard index < queue.count else {
            finishQueue()
            return
        }
        let item = queue[index]
        self.item = item
        finishing = false
        guard let player = try? AVAudioPlayer(contentsOf: item.url) else {
            fail("找不到音频文件，请重新导入。")
            return
        }
        player.delegate = self
        player.prepareToPlay()
        let begin = min(max(0, item.clip.begin), max(0, player.duration - 0.05))
        player.currentTime = begin
        guard player.play() else {
            fail("音频无法播放，请检查文件格式。")
            return
        }
        self.player = player
        duration = player.duration
        currentTime = begin
        endTime = min(player.duration, max(begin + 0.1,
            item.clip.end ?? item.clip.duration.map { begin + $0 } ?? player.duration))
        state = .playing
        startTimer()
        preventIdleSleep()
        onStart?(item)
    }

    private func startTimer() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    private func tick() {
        guard let player, state == .playing else { return }
        currentTime = player.currentTime
        if currentTime >= endTime - 0.05 {
            finishCurrent(completed: true)
        } else if !player.isPlaying {
            finishCurrent(completed: true)
        }
    }

    private func finishCurrent(completed: Bool) {
        guard !finishing, let item else { return }
        finishing = true
        timer?.invalidate()
        timer = nil
        let position = player?.currentTime ?? currentTime
        player?.stop()
        player = nil
        currentTime = position
        restoreIdleTimer()
        if completed {
            onProgress?(item, position)
            onFinish?(item)
        }
        let wait = completed ? max(0, item.clip.pauseAfter ?? 0) : 0
        if wait > 0 {
            state = .waiting
            let work = DispatchWorkItem { [weak self] in
                Task { @MainActor in self?.advance() }
            }
            advanceWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + wait, execute: work)
        } else if completed {
            advance()
        } else {
            fail("音频播放中断。")
        }
    }

    private func advance() {
        advanceWork?.cancel()
        advanceWork = nil
        guard index + 1 < queue.count else {
            finishQueue()
            return
        }
        index += 1
        startCurrent()
    }

    private func finishQueue() {
        advanceWork?.cancel()
        advanceWork = nil
        timer?.invalidate()
        timer = nil
        player?.stop()
        player = nil
        finishing = false
        state = .finished
        currentTime = duration
        restoreIdleTimer()
        deactivateSession()
        onQueueFinish?()
    }

    private func fail(_ message: String) {
        advanceWork?.cancel()
        advanceWork = nil
        timer?.invalidate()
        timer = nil
        player?.stop()
        player = nil
        finishing = false
        state = .failed(message)
        restoreIdleTimer()
        deactivateSession()
    }

    private func configureSession() -> Bool {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .spokenAudio, options: [])
            try session.setActive(true)
            return true
        } catch {
            state = .failed("无法启用音频播放：\(error.localizedDescription)")
            return false
        }
    }

    private func deactivateSession() {
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func preventIdleSleep() {
        guard !changedIdleTimer else { return }
        previousIdleTimerDisabled = UIApplication.shared.isIdleTimerDisabled
        changedIdleTimer = true
        UIApplication.shared.isIdleTimerDisabled = true
    }

    private func restoreIdleTimer() {
        guard changedIdleTimer else { return }
        changedIdleTimer = false
        UIApplication.shared.isIdleTimerDisabled = previousIdleTimerDisabled
    }

    private func observeInterruptions() {
        guard interruptionObserver == nil else { return }
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let self else { return }
            let rawType = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let rawOptions = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt
            Task { @MainActor in
                guard let rawType, let type = AVAudioSession.InterruptionType(rawValue: rawType) else { return }
                if type == .began {
                    self.interrupted = true
                    self.pause()
                } else if type == .ended, self.interrupted {
                    self.interrupted = false
                    let options = rawOptions.map { AVAudioSession.InterruptionOptions(rawValue: $0) }
                    if options?.contains(.shouldResume) == true { self.resume() }
                }
            }
        }
    }

    deinit {
        if let interruptionObserver {
            NotificationCenter.default.removeObserver(interruptionObserver)
        }
        timer?.invalidate()
        advanceWork?.cancel()
    }
}

extension EnglishListeningController: AVAudioPlayerDelegate {
    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor [weak self] in
            guard let self, self.player === player else { return }
            if flag { self.finishCurrent(completed: true) }
            else { self.fail("音频播放中断。") }
        }
    }
}
