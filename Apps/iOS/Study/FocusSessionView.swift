import SwiftUI
import UIKit
import Combine

struct ReaderFocusTimerBar: View {
    @EnvironmentObject private var focus: FocusStore
    let onEnd: () -> Void
    @State private var now = Date()
    @State private var showsTime = false
    @State private var hideTimeTask: Task<Void, Never>?
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        if let session = focus.active {
            let remaining = max(0, session.plannedSeconds - focus.elapsed(now: now))
            HStack(spacing: 12) {
                Image(systemName: "timer").font(.callout).foregroundStyle(AppTheme.assistant)
                VStack(alignment: .leading, spacing: 1) {
                    Text(showsTime ? "专注阅读 · \(timeText(remaining))" : "专注阅读").font(.caption.weight(.semibold))
                    Text(session.title).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
                Button {
                    if showsTime {
                        showsTime = false
                    } else {
                        revealTime()
                    }
                } label: {
                    Image(systemName: showsTime ? "eye.slash" : "clock")
                        .font(.caption)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .accessibilityLabel(showsTime ? "隐藏时间" : "显示时间")
                Spacer(minLength: 0)
                Button(session.runningSince == nil ? "继续" : "暂停") {
                    if session.runningSince == nil { focus.resume(now: Date()) } else { focus.pause(now: Date()) }
                }
                .font(.caption.weight(.medium))
                Button("结束") { onEnd() }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(AppTheme.review)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(.ultraThinMaterial, in: Capsule())
            .shadow(color: .black.opacity(0.12), radius: 12, y: 6)
            .padding(.horizontal, 20)
            .onReceive(timer) { value in
                now = value
                if focus.elapsed(now: value) >= session.plannedSeconds {
                    focus.finish(completed: true, now: value)
                    onEnd()
                }
            }
            .onDisappear { hideTimeTask?.cancel() }
        }
    }

    private func revealTime() {
        showsTime = true
        hideTimeTask?.cancel()
        hideTimeTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            guard !Task.isCancelled else { return }
            showsTime = false
        }
    }

    private func timeText(_ seconds: Int) -> String {
        String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }
}

struct FocusSessionView: View {
    @EnvironmentObject private var focus: FocusStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var customMinutes = 45
    @State private var durationTag = 25
    @State private var kind = FocusSession.Kind.free
    @State private var now = Date()
    @State private var finished = false
    @State private var endConfirmation = false
    @State private var timeRevealed = false
    @State private var hideTimeTask: Task<Void, Never>?
    @State private var restRemaining: Int?
    @StateObject private var ambience = FocusAmbience()
    @AppStorage("focusAmbienceSound") private var ambienceSoundRaw = FocusAmbienceSound.none.rawValue
    @AppStorage("focusAmbienceVolume") private var ambienceVolume = 0.35
    @AppStorage("focusCustomMinutes") private var storedCustomMinutes = 45

    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
    private let initialTitle: String?
    private let autoStart: Bool
    @State private var autoStarted = false

    init(initialKind: FocusSession.Kind = .free, initialMinutes: Int = 25,
         initialTitle: String? = nil, autoStart: Bool = false) {
        _kind = State(initialValue: initialKind)
        _durationTag = State(initialValue: [15, 25, 50].contains(initialMinutes) ? initialMinutes : 0)
        _customMinutes = State(initialValue: initialMinutes)
        self.initialTitle = initialTitle
        self.autoStart = autoStart
    }

    var body: some View {
        ZStack {
            ReviewSessionBackground(tint: AppTheme.assistant)
            if finished, let session = focus.sessions.last {
                summary(session)
            } else if let session = focus.active {
                running(session)
            } else {
                setup
            }
        }
        .onReceive(timer) { value in
            now = value
            if let session = focus.active, focus.elapsed(now: value) >= session.plannedSeconds {
                focus.finish(completed: true, now: value)
                ambience.stop()
                finished = true
                beginRest()
            } else if finished, let rest = restRemaining, rest > 0 {
                restRemaining = rest - 1
            }
        }
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            if focus.active?.runningSince != nil {
                startAmbienceIfNeeded()
            } else if autoStart, !autoStarted {
                autoStarted = true
                startSession()
            }
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            hideTimeTask?.cancel()
            ambience.stop()
        }
        .onChange(of: durationTag) { _, value in
            if value == 0 { customMinutes = max(5, storedCustomMinutes) }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                if focus.active?.runningSince != nil { startAmbienceIfNeeded() }
            } else {
                ambience.stop()
            }
        }
    }

    private var setup: some View {
        VStack(spacing: 22) {
            Spacer(minLength: 0)
            Image(systemName: "timer")
                .font(.system(size: 44, weight: .semibold))
                .foregroundStyle(AppTheme.assistant)
                .frame(width: 92, height: 92)
                .background(AppTheme.assistant.opacity(0.12), in: Circle())
            Text("专注学习").font(.title.bold())
            Text("离开 App 会暂停并记录一次中断。")
                .font(.subheadline).foregroundStyle(.secondary)
            VStack(spacing: 14) {
                Picker("时长", selection: $durationTag) {
                    Text("15 分钟").tag(15)
                    Text("25 分钟").tag(25)
                    Text("50 分钟").tag(50)
                    Text("自定义").tag(0)
                }
                .pickerStyle(.segmented)
                if durationTag == 0 {
                    Stepper("自定义 \(customMinutes) 分钟", value: $customMinutes, in: 5...180, step: 5)
                        .font(.subheadline)
                }
                Picker("类型", selection: $kind) {
                    ForEach([FocusSession.Kind.free, .reading, .review, .random], id: \.self) { kind in
                        Text(kind.title).tag(kind)
                    }
                }
                .pickerStyle(.segmented)
            }
            .padding(18)
            .catalogCard(radius: 24)
            VStack(spacing: 10) {
                Picker("环境音", selection: $ambienceSoundRaw) {
                    ForEach(FocusAmbienceSound.allCases) { sound in
                        Text(sound.title).tag(sound.rawValue)
                    }
                }
                .pickerStyle(.segmented)
                if storedAmbience != .none {
                    HStack(spacing: 10) {
                        Image(systemName: "speaker.wave.1")
                        Slider(value: $ambienceVolume, in: 0...1)
                        Image(systemName: "speaker.wave.3")
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
            .padding(18)
            .catalogCard(radius: 24)
            Button {
                startSession()
            } label: {
                Text("开始专注 · \(effectiveMinutes) 分钟")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 15)
                    .foregroundStyle(.white)
                    .background(AppTheme.assistant.gradient, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
            .buttonStyle(CatalogPressStyle())
            Button("取消") { dismiss() }
                .font(.subheadline).foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
        .padding(24)
        .frame(maxWidth: 520)
    }

    private func running(_ session: FocusSession) -> some View {
        let elapsed = focus.elapsed(now: now)
        let remaining = max(0, session.plannedSeconds - elapsed)
        let progress = session.plannedSeconds > 0 ? Double(elapsed) / Double(session.plannedSeconds) : 0
        return VStack(spacing: 22) {
            Spacer(minLength: 0)
            Text(session.title).font(.title2.weight(.semibold))
            Text(session.kind.title).font(.caption).foregroundStyle(.secondary)
            ZStack {
                Circle().stroke(Color.primary.opacity(0.08), lineWidth: 12)
                Circle()
                    .trim(from: 0, to: min(1, max(0, progress)))
                    .stroke(AppTheme.assistant.gradient, style: StrokeStyle(lineWidth: 12, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.linear(duration: 0.4), value: progress)
                VStack(spacing: 4) {
                    if timeRevealed {
                        Text(timeText(remaining))
                            .font(.system(size: 48, weight: .bold, design: .rounded).monospacedDigit())
                        Text(session.runningSince == nil ? "已暂停" : "剩余时间")
                            .font(.caption).foregroundStyle(.secondary)
                    } else {
                        Text(session.runningSince == nil ? "已暂停" : "专注中")
                            .font(.title3.weight(.semibold))
                        Text(session.runningSince == nil ? "轻点继续" : "轻点显示时间")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .frame(width: 250, height: 250)
            .contentShape(Circle())
            .onTapGesture { revealTime() }
            if session.interruptions > 0 {
                Label("本次已中断 \(session.interruptions) 次", systemImage: "exclamationmark.circle")
                    .font(.caption).foregroundStyle(AppTheme.review)
            }
            Button {
                if timeRevealed {
                    timeRevealed = false
                } else {
                    revealTime()
                }
            } label: {
                Label(timeRevealed ? "隐藏时间" : "查看时间", systemImage: timeRevealed ? "eye.slash" : "clock")
                    .font(.caption)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            HStack(spacing: 12) {
                Button(session.runningSince == nil ? "继续" : "暂停") {
                    if session.runningSince == nil {
                        focus.resume(now: Date())
                        startAmbienceIfNeeded()
                    } else {
                        focus.pause(now: Date())
                        ambience.stop()
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(AppTheme.assistant)
                Button("结束专注") { endConfirmation = true }
                    .buttonStyle(.bordered)
            }
            Spacer(minLength: 0)
        }
        .padding(24)
        .confirmationDialog("结束本次专注？", isPresented: $endConfirmation, titleVisibility: .visible) {
            Button("结束并记录", role: .destructive) {
                focus.finish(completed: false, now: Date())
                ambience.stop()
                finished = true
            }
            Button("继续专注", role: .cancel) {}
        }
    }

    private func summary(_ session: FocusSession) -> some View {
        VStack(spacing: 18) {
            Spacer(minLength: 0)
            Image(systemName: "checkmark")
                .font(.system(size: 40, weight: .bold))
                .foregroundStyle(AppTheme.assistant)
                .frame(width: 96, height: 96)
                .background(AppTheme.assistant.opacity(0.12), in: Circle())
            Text("专注完成").font(.title.bold())
            Text("本次 \(session.activeSeconds / 60) 分钟 · 中断 \(session.interruptions) 次")
                .font(.subheadline).foregroundStyle(.secondary)
            let summary = focus.summary(now: Date())
            Text("本周累计 \(summary.weekMinutes) 分钟 · 连续 \(summary.streakDays) 天")
                .font(.caption).foregroundStyle(.secondary)
            if let rest = restRemaining {
                VStack(spacing: 8) {
                    Label("休息一下", systemImage: "cup.and.saucer")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.assistant)
                    if rest > 0 {
                        Text(timeText(rest))
                            .font(.system(size: 30, weight: .bold, design: .rounded).monospacedDigit())
                        ProgressView(value: Double(300 - rest), total: 300)
                            .tint(AppTheme.assistant)
                            .frame(maxWidth: 220)
                        Button("跳过休息") { restRemaining = nil }
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("休息结束，可以继续了").font(.subheadline)
                    }
                }
                .padding(14)
                .frame(maxWidth: 300)
                .catalogCard(radius: 20)
            }
            Button("完成") { dismiss() }
                .buttonStyle(.borderedProminent)
                .tint(AppTheme.assistant)
                .controlSize(.large)
            Spacer(minLength: 0)
        }
        .padding(24)
    }

    private var effectiveMinutes: Int {
        durationTag == 0 ? max(5, customMinutes) : durationTag
    }

    private func revealTime() {
        timeRevealed = true
        hideTimeTask?.cancel()
        hideTimeTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            guard !Task.isCancelled else { return }
            timeRevealed = false
        }
    }

    private func beginRest() {
        restRemaining = 300
    }

    private func startSession() {
        if durationTag == 0 { storedCustomMinutes = customMinutes }
        focus.start(kind: kind, title: initialTitle ?? kind.title, plannedMinutes: effectiveMinutes)
        now = Date()
        startAmbienceIfNeeded()
    }

    private var storedAmbience: FocusAmbienceSound {
        FocusAmbienceSound(rawValue: ambienceSoundRaw) ?? .none
    }

    private func startAmbienceIfNeeded() {
        ambience.volume = ambienceVolume
        if storedAmbience != .none { ambience.start(storedAmbience, volume: ambienceVolume) }
    }

    private func timeText(_ seconds: Int) -> String {
        String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }
}
