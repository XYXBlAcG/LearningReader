import SwiftUI
import UIKit
import Combine

struct FocusTimerBar: View {
    @EnvironmentObject private var focus: FocusStore
    let onOpen: () -> Void

    var body: some View {
        if let session = focus.active, session.mode == .inApp {
            TimelineView(.periodic(from: .now, by: 1)) { timeline in
                HStack(spacing: 12) {
                    Button(action: onOpen) {
                        Label {
                            Text(session.runningSince == nil ? "专注已暂停" : "专注进行中")
                                .fontWeight(.semibold)
                            Text(focusTime(session.plannedSeconds - focus.elapsed(now: timeline.date)))
                                .monospacedDigit()
                        } icon: { Image(systemName: "timer") }
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("打开计时页")
                    Spacer(minLength: 0)
                    Button(session.runningSince == nil ? "继续" : "暂停",
                           systemImage: session.runningSince == nil ? "play.fill" : "pause.fill") {
                        if session.runningSince == nil { focus.resume() } else { focus.pause() }
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .frame(minWidth: 44, minHeight: 44)
                }
                .padding(.horizontal, 16)
                .font(.footnote)
                .background(.regularMaterial, in: Capsule())
                .frame(maxWidth: 380)
                .padding(.horizontal, 16)
            }
        } else if let result = focus.latestResult, result.mode == .inApp {
            Button(action: onOpen) {
                Label(result.completed ? "查看专注小结" : "查看专注记录", systemImage: "checkmark.circle")
                    .font(.footnote.weight(.medium))
                    .padding(.horizontal, 16)
                    .frame(minHeight: 44)
                    .background(.regularMaterial, in: Capsule())
            }
            .buttonStyle(.plain)
        }
    }
}

private func focusTime(_ seconds: Int) -> String {
    let value = max(0, seconds)
    return String(format: "%02d:%02d", value / 60, value % 60)
}

struct FocusSessionView: View {
    @EnvironmentObject private var focus: FocusStore
    @Environment(\.dismiss) private var dismiss
    @State private var customMinutes = 45
    @State private var durationTag = 25
    @State private var kind = FocusSession.Kind.free
    @State private var now = Date()
    @State private var exitConfirmation = false
    @State private var endConfirmation = false
    @State private var timeRevealed = false
    @State private var hideTimeTask: Task<Void, Never>?
    @State private var skippedRest = false
    @AppStorage(FocusAmbienceSound.soundKey) private var ambienceSoundRaw = FocusAmbienceSound.none.rawValue
    @AppStorage(FocusAmbienceSound.volumeKey) private var ambienceVolume = 0.35
    @AppStorage("focusCustomMinutes") private var storedCustomMinutes = 45
    @AppStorage("focusMode") private var mode: FocusSession.Mode = .timer

    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                Group {
                    if let session = focus.active {
                        running(session)
                    } else if let result = focus.latestResult {
                        summary(result)
                    } else {
                        setup
                    }
                }
                .frame(minHeight: geometry.size.height)
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
            .background { ReviewSessionBackground(tint: AppTheme.assistant) }
        }
        .onReceive(timer) { now = $0 }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            hideTimeTask?.cancel()
        }
        .onChange(of: durationTag) { _, value in
            if value == 0 { customMinutes = max(5, storedCustomMinutes) }
        }
        .onChange(of: focus.active?.runningSince, initial: true) { _, running in
            UIApplication.shared.isIdleTimerDisabled = running != nil
        }
        .confirmationDialog("离开计时页？", isPresented: $exitConfirmation, titleVisibility: .visible) {
            Button("暂停并返回") {
                focus.pause()
                dismiss()
            }
            Button("结束并记录", role: .destructive) { focus.finish(completed: false) }
            Button("留在计时页", role: .cancel) {}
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
                Picker("专注方式", selection: $mode) {
                    ForEach(FocusSession.Mode.allCases, id: \.self) { item in
                        Text(item.title).tag(item)
                    }
                }
                .pickerStyle(.segmented)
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
                        Text(focusTime(remaining))
                            .font(.system(size: 48, weight: .bold, design: .rounded).monospacedDigit())
                        Text(session.runningSince == nil ? "已暂停" : "剩余时间")
                            .font(.caption).foregroundStyle(.secondary)
                    } else {
                        Text(session.runningSince == nil ? "已暂停" : "专注中")
                            .font(.title3.weight(.semibold))
                        Text("轻点显示时间")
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
                    } else {
                        focus.pause(now: Date())
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(AppTheme.assistant)
                Button("结束专注") { endConfirmation = true }
                    .buttonStyle(.bordered)
            }
            FocusMusicControls()
            Button(session.mode == .inApp ? "继续在知序学习" : "返回") {
                if session.mode == .inApp { dismiss() } else { exitConfirmation = true }
            }
            .font(.subheadline)
            Spacer(minLength: 0)
        }
        .padding(24)
        .confirmationDialog("结束本次专注？", isPresented: $endConfirmation, titleVisibility: .visible) {
            Button("结束并记录", role: .destructive) {
                focus.finish(completed: false, now: Date())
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
            Text(session.completed ? "专注完成" : "专注已记录").font(.title.bold())
            Text("本次 \(session.activeSeconds / 60) 分钟 · 中断 \(session.interruptions) 次")
                .font(.subheadline).foregroundStyle(.secondary)
            let summary = focus.summary(now: Date())
            Text("本周累计 \(summary.weekMinutes) 分钟 · 连续 \(summary.streakDays) 天")
                .font(.caption).foregroundStyle(.secondary)
            if session.completed, !skippedRest, let endedAt = session.endedAt {
                let rest = max(0, 300 - Int(now.timeIntervalSince(endedAt)))
                VStack(spacing: 8) {
                    Label("休息一下", systemImage: "cup.and.saucer")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.assistant)
                    if rest > 0 {
                        Text(focusTime(rest))
                            .font(.system(size: 30, weight: .bold, design: .rounded).monospacedDigit())
                        ProgressView(value: Double(300 - rest), total: 300)
                            .tint(AppTheme.assistant)
                            .frame(maxWidth: 220)
                        Button("跳过休息") { skippedRest = true }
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
            Button("完成") {
                focus.dismissResult()
                dismiss()
            }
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

    private func startSession() {
        if durationTag == 0 { storedCustomMinutes = customMinutes }
        focus.start(kind: kind, title: kind.title, plannedMinutes: effectiveMinutes, mode: mode)
        now = Date()
        if mode == .inApp { dismiss() }
    }

    private var storedAmbience: FocusAmbienceSound {
        FocusAmbienceSound(rawValue: ambienceSoundRaw) ?? .none
    }

}
