import AVFoundation
import SwiftUI

enum FocusAmbienceSound: String, CaseIterable, Identifiable {
    case none, brown, rain

    static let soundKey = "focusAmbienceSound"
    static let volumeKey = "focusAmbienceVolume"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .none: "无"
        case .brown: "棕噪音"
        case .rain: "雨声"
        }
    }
}

@MainActor
final class FocusAmbience: ObservableObject {
    @Published private(set) var sound: FocusAmbienceSound = .none
    @Published private(set) var isPlaying = false
    @Published var volume: Double = 0.35 {
        didSet { player?.volume = Float(max(0, min(1, volume))) }
    }

    private var engine: AVAudioEngine?
    private var player: AVAudioPlayerNode?

    func start(_ sound: FocusAmbienceSound, volume: Double? = nil) {
        if let volume { self.volume = volume }
        guard sound != .none else { stop(); return }
        stop()
        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        let sampleRate = 44_100.0
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1),
              let buffer = Self.buffer(for: sound, format: format) else {
            return
        }
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
        engine.mainMixerNode.outputVolume = 0.85
        do {
            #if os(iOS)
            try AVAudioSession.sharedInstance().setCategory(.ambient, mode: .default, options: [.mixWithOthers])
            try AVAudioSession.sharedInstance().setActive(true)
            #endif
            try engine.start()
            player.volume = Float(max(0, min(1, self.volume)))
            player.scheduleBuffer(buffer, at: nil, options: .loops)
            player.play()
            self.engine = engine
            self.player = player
            self.sound = sound
            isPlaying = true
        } catch {
            engine.stop()
            stop()
        }
    }

    func stop() {
        let wasPlaying = isPlaying
        player?.stop()
        engine?.stop()
        player = nil
        engine = nil
        isPlaying = false
        sound = .none
        #if os(iOS)
        if wasPlaying {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
        #endif
    }

    nonisolated static func samples(_ sound: FocusAmbienceSound, count: Int, seed: UInt64 = 0x9e37_79b9) -> [Float] {
        guard count > 0, sound != .none else { return [] }
        var state = seed ^ 0x2545_f491_4f6c_dd1d
        if state == 0 { state = 0x9e37_79b9_7f4a_7c15 }
        func random() -> Float {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            let value = Float((state >> 33) & 0x7fff_ffff) / Float(0x7fff_ffff)
            return value * 2 - 1
        }
        var output = [Float](repeating: 0, count: count)
        switch sound {
        case .none:
            break
        case .brown:
            var value: Float = 0
            for index in 0..<count {
                value = max(-1, min(1, value + random() * 0.02))
                output[index] = value * 0.85
            }
        case .rain:
            var lowPass: Float = 0
            for index in 0..<count {
                lowPass = lowPass * 0.72 + random() * 0.28
                let drop = index % 4_410 == 0 ? random() * 0.35 : 0
                output[index] = max(-1, min(1, lowPass * 0.32 + drop))
            }
        }
        return output
    }

    nonisolated private static func buffer(for sound: FocusAmbienceSound, format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let samples = samples(sound, count: 44_100 * 6)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
              let channel = buffer.floatChannelData?[0] else {
            return nil
        }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        for index in samples.indices { channel[index] = samples[index] }
        return buffer
    }
}
