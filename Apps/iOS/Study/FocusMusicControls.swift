import MediaPlayer
import SwiftUI

struct FocusMusicControls: View {
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(FocusAmbienceSound.soundKey) private var ambience = FocusAmbienceSound.none.rawValue
    @AppStorage(FocusAmbienceSound.volumeKey) private var ambienceVolume = 0.35
    @State private var authorization = MPMediaLibrary.authorizationStatus()
    @State private var player: MPMusicPlayerController?
    @State private var playing = false
    @State private var item: MPMediaItem?
    @State private var cover: UIImage?
    @State private var expanded = false

    private var sound: FocusAmbienceSound { FocusAmbienceSound(rawValue: ambience) ?? .none }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                artwork
                Button {
                    withAnimation(.snappy) { expanded.toggle() }
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item?.title ?? "专注音乐").font(.subheadline.weight(.semibold)).lineLimit(1)
                        Text(item?.artist ?? (sound == .none ? "Apple Music 与环境音" : sound.title))
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if player != nil, item != nil, !expanded {
                    Button(playing ? "暂停" : "播放", systemImage: playing ? "pause.fill" : "play.fill") { togglePlayback() }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.glass)
                }
                Button(expanded ? "收起音乐控制" : "展开音乐控制", systemImage: expanded ? "chevron.up" : "chevron.down") {
                    withAnimation(.snappy) { expanded.toggle() }
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.glass)
            }
            if expanded {
                if let player {
                    if item != nil {
                        HStack(spacing: 16) {
                            Button("上一首", systemImage: "backward.fill") { player.skipToPreviousItem() }
                                .buttonStyle(.glass)
                            Button(playing ? "暂停" : "播放", systemImage: playing ? "pause.fill" : "play.fill") { togglePlayback() }
                                .buttonStyle(CompactPrimaryButtonStyle())
                            Button("下一首", systemImage: "forward.fill") { player.skipToNextItem() }
                                .buttonStyle(.glass)
                        }
                        .labelStyle(.iconOnly)
                        .controlSize(.large)
                        .frame(maxWidth: .infinity)
                    } else {
                        Text("在 Apple Music 开始播放后，可在这里切歌。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                } else if authorization == .notDetermined {
                    Button("连接 Apple Music", systemImage: "music.note") {
                        MPMediaLibrary.requestAuthorization { _ in Task { @MainActor in connect() } }
                    }
                    .buttonStyle(.glass)
                } else {
                    Text("可在系统设置中允许知序访问媒体与 Apple Music。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Divider()
                Picker("环境音", selection: $ambience) {
                    ForEach(FocusAmbienceSound.allCases) { Text($0.title).tag($0.rawValue) }
                }
                .pickerStyle(.segmented)
                if sound != .none {
                    Slider(value: $ambienceVolume, in: 0...1) { Text("环境音音量") }
                }
            }
        }
        .padding(12)
        .frame(maxWidth: 380)
        .background(.regularMaterial, in: .rect(cornerRadius: StudyAppearance.radiusSecondaryCard))
        .onAppear { connect() }
        .onDisappear {
            player?.endGeneratingPlaybackNotifications()
            player = nil
        }
        .onChange(of: scenePhase) { _, phase in if phase == .active { connect() } }
        .onReceive(NotificationCenter.default.publisher(for: .MPMusicPlayerControllerNowPlayingItemDidChange)) { _ in refresh() }
        .onReceive(NotificationCenter.default.publisher(for: .MPMusicPlayerControllerPlaybackStateDidChange)) { _ in refresh() }
    }

    private var artwork: some View {
        ZStack {
            RoundedRectangle(cornerRadius: StudyAppearance.radiusControl).fill(AppTheme.assistant.opacity(0.13))
            if let image = cover {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: "music.note").foregroundStyle(AppTheme.assistant)
            }
        }
        .frame(width: 44, height: 44)
        .clipShape(.rect(cornerRadius: StudyAppearance.radiusControl))
        .accessibilityHidden(true)
    }

    private func connect() {
        authorization = MPMediaLibrary.authorizationStatus()
        guard authorization == .authorized else {
            player?.endGeneratingPlaybackNotifications()
            player = nil
            refresh()
            return
        }
        if player == nil {
            let system = MPMusicPlayerController.systemMusicPlayer
            system.beginGeneratingPlaybackNotifications()
            player = system
        }
        refresh()
    }

    private func refresh() {
        let next = player?.nowPlayingItem
        if item?.persistentID != next?.persistentID || (cover == nil && next?.artwork != nil) {
            cover = next?.artwork?.image(at: CGSize(width: 88, height: 88))
        }
        item = next
        playing = player?.playbackState == .playing
    }

    private func togglePlayback() {
        if playing { player?.pause() } else { player?.play() }
    }
}
