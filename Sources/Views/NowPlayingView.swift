import SwiftUI

struct NowPlayingView: View {
    let onBack: () -> Void
    @EnvironmentObject private var player: AudioPlayerEngine
    @EnvironmentObject private var lyrics: LyricService

    @State private var displayMode: Int = PreferencesStore.shared.bool(forKey: PreferencesStore.Key.preferVinylMode, defaultValue: true) ? 0 : 1 // 0=黑胶, 1=封面, 2=歌词
    @State private var showQueueSheet: Bool = false
    @State private var isDraggingSlider: Bool = false
    @State private var sliderValue: Double = 0
    @State private var favoriteSyncFailure: PlexFavoriteSyncFailure?

    var body: some View {
        GeometryReader { viewport in
            Group {
                if viewport.size.height < 600 {
                    ScrollView {
                        playerContent(stageHeight: 300)
                    }
                } else {
                    playerContent()
                }
            }
            .frame(width: viewport.size.width, height: viewport.size.height)
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            playerHeader
        }
        .background { playbackBackground }
        .modifier(PlexFavoriteSyncAlert(failure: $favoriteSyncFailure))
        .sheet(isPresented: $showQueueSheet) {
            NavigationStack {
                List {
                    let queue = player.queue
                    ForEach(Array(player.playbackQueueIndices.enumerated()), id: \.element) { position, idx in
                        let item = queue[idx]
                        Button {
                            player.playQueueIndex(idx)
                            showQueueSheet = false
                        } label: {
                            HStack {
                                Text("\(position + 1)")
                                    .font(.caption.monospaced())
                                    .foregroundStyle(idx == player.currentIndex ? BrandTheme.accent : .secondary)
                                    .frame(width: 26)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.title)
                                        .fontWeight(idx == player.currentIndex ? .bold : .regular)
                                        .foregroundStyle(idx == player.currentIndex ? BrandTheme.accent : .primary)
                                        .lineLimit(1)
                                    Text(item.artistName)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                                if idx == player.currentIndex {
                                    Image(systemName: "waveform")
                                        .foregroundStyle(BrandTheme.accent)
                                }
                            }
                        }
                    }
                }
                .navigationTitle("播放队列 (\(player.queue.count))")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("返回播放") { showQueueSheet = false }
                    }
                }
            }
            .presentationDetents([.medium, .large])
        }
    }

    private var playbackBackground: some View {
        ZStack {
            // Immersive Ambient Artwork Blur
            Color(red: 0.06, green: 0.06, blue: 0.09).ignoresSafeArea()
            if let thumb = player.currentTrack?.thumb, !thumb.isEmpty {
                GeometryReader { bounds in
                    AsyncArtworkView(urlString: thumb, cornerRadius: 0)
                        .frame(width: bounds.size.width, height: bounds.size.height)
                        .clipped()
                        .opacity(0.34)
                        .blur(radius: 70)
                        .scaleEffect(1.25)
                }
                .ignoresSafeArea()
                .allowsHitTesting(false)
            }
            LinearGradient(
                colors: [Color.black.opacity(0.32), Color.black.opacity(0.55), Color.black.opacity(0.78)],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    private func playerContent(stageHeight: CGFloat? = nil) -> some View {
        VStack(spacing: 16) {
            // Center Stage: Vinyl / Cover / Synchronized Lyrics
            Group {
                if displayMode == 0 {
                    vinylTurntableStage
                } else if displayMode == 1 {
                    coverArtStage
                } else {
                    synchronizedLyricsStage
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .frame(height: stageHeight)

            // Track Meta + Favorite + Quality Badge
            if let track = player.currentTrack {
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(track.title)
                            .font(.system(size: 21, weight: .bold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        HStack(spacing: 8) {
                            Text(track.artistName)
                                .font(.subheadline)
                                .foregroundStyle(.white.opacity(0.76))
                                .lineLimit(1)
                            Text(track.qualityBadgeText + (track.bitrate > 0 ? " · \(track.bitrate)k" : ""))
                                .font(.system(size: 10.5, weight: .bold))
                                .foregroundStyle(BrandTheme.accent)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(Color.white.opacity(0.14)))
                        }
                    }
                    Spacer()
                    Button {
                        Task {
                            do { try await player.toggleFavorite(track) }
                            catch { favoriteSyncFailure = PlexFavoriteSyncFailure(track: track, error: error) }
                        }
                    } label: {
                        Image(systemName: player.isFavorite(track) ? "heart.fill" : "heart")
                            .font(.system(size: 22))
                            .foregroundStyle(player.isFavorite(track) ? BrandTheme.accent : .white.opacity(0.85))
                    }
                    .disabled(player.syncingPlexFavorites.contains(track.id))
                    .accessibilityLabel(player.isFavorite(track) ? "取消收藏" : "收藏歌曲")
                }
                .padding(.horizontal, 24)
            }

            if !player.statusMessage.isEmpty {
                Text(player.statusMessage)
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 24)
            }

            // Scrubber Slider
            VStack(spacing: 6) {
                Slider(
                    value: Binding(
                        get: { isDraggingSlider ? sliderValue : player.progressFraction },
                        set: { newVal in
                            isDraggingSlider = true
                            sliderValue = newVal
                        }
                    ),
                    in: 0...1,
                    onEditingChanged: { editing in
                        if !editing {
                            isDraggingSlider = false
                            let target = Int(sliderValue * Double(max(1, player.durationMs)))
                            player.seek(toMs: target)
                        }
                    }
                )
                .tint(.white)

                HStack {
                    Text(DurationFormatter.formatMs(isDraggingSlider ? Int(sliderValue * Double(player.durationMs)) : player.currentTimeMs))
                        .font(.caption2.monospaced())
                        .foregroundStyle(.white.opacity(0.7))
                    Spacer()
                    if player.isBuffering {
                        Text("音频缓冲中…")
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.76))
                            .accessibilityIdentifier("playbackBufferingStatus")
                        Spacer()
                    }
                    Text(DurationFormatter.formatMs(player.durationMs))
                        .font(.caption2.monospaced())
                        .foregroundStyle(.white.opacity(0.7))
                }
            }
            .padding(.horizontal, 24)

            // Primary Transport Controls
            HStack(spacing: 20) {
                Button {
                    if player.currentTrack?.isAudiobook == true {
                        player.skipBy(seconds: -15)
                    } else {
                        player.previousTrack()
                    }
                } label: {
                    Image(systemName: player.currentTrack?.isAudiobook == true ? "gobackward.15" : "backward.fill")
                        .font(.system(size: 26))
                        .foregroundStyle(.white)
                }
                .accessibilityLabel(player.currentTrack?.isAudiobook == true ? "后退 15 秒" : "上一首")

                Button {
                    player.togglePlayPause()
                } label: {
                    ZStack {
                        Circle()
                            .fill(Color.white)
                            .frame(width: 68, height: 68)
                            .shadow(color: Color.black.opacity(0.28), radius: 14, x: 0, y: 6)
                        if player.playState == .loading || player.isBuffering {
                            ProgressView().tint(.black)
                        } else {
                            Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 26, weight: .bold))
                                .foregroundStyle(.black)
                                .offset(x: player.isPlaying ? 0 : 2)
                        }
                    }
                }
                .accessibilityLabel(player.isPlaying || player.playState == .loading ? "暂停" : "播放")

                Button {
                    if player.currentTrack?.isAudiobook == true {
                        player.skipBy(seconds: 30)
                    } else {
                        player.nextTrack()
                    }
                } label: {
                    Image(systemName: player.currentTrack?.isAudiobook == true ? "goforward.30" : "forward.fill")
                        .font(.system(size: 26))
                        .foregroundStyle(.white)
                }
                .accessibilityLabel(player.currentTrack?.isAudiobook == true ? "快进 30 秒" : "下一首")
            }
            .frame(maxWidth: .infinity)
            .overlay(alignment: .trailing) {
                Button {
                    player.cyclePlaybackMode()
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: player.playbackMode.symbolName)
                            .font(.system(size: 18, weight: .semibold))
                        Text(player.playbackMode.label)
                            .font(.caption2)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                    .foregroundStyle(BrandTheme.accent)
                    .frame(width: 64, height: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("播放模式")
                .accessibilityValue(player.playbackMode.label)
                .accessibilityIdentifier("playbackMode")
                .padding(.trailing, 12)
            }
            .padding(.vertical, 4)

            // Bottom Utility Bar: Speed / Sleep Timer / Queue
            HStack(spacing: 16) {
                Menu {
                    ForEach([Float(0.75), 1.0, 1.25, 1.5, 1.75, 2.0], id: \.self) { rate in
                        Button(String(format: "%.2gx", rate)) {
                            player.setPlaybackRate(rate)
                        }
                    }
                } label: {
                    Label(String(format: "%.2gx", player.playbackRate), systemImage: "gauge.with.dots.needle.50percent")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.85))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(Capsule().fill(Color.white.opacity(0.12)))
                }

                Menu {
                    Button("关闭定时") { player.setSleepTimer(minutes: 0) }
                    ForEach([15, 30, 45, 60, 90], id: \.self) { min in
                        Button("\(min) 分钟后暂停") { player.setSleepTimer(minutes: min) }
                    }
                } label: {
                    Label(
                        player.sleepTimerRemainingSec > 0
                            ? DurationFormatter.formatSeconds(player.sleepTimerRemainingSec)
                            : "定时关闭",
                        systemImage: "moon.zzz.fill"
                    )
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(player.sleepTimerRemainingSec > 0 ? BrandTheme.accent : .white.opacity(0.85))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(Capsule().fill(Color.white.opacity(0.12)))
                }

                Spacer()

                Button {
                    showQueueSheet = true
                } label: {
                    Label("队列 (\(player.queue.count))", systemImage: "list.bullet")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.85))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(Capsule().fill(Color.white.opacity(0.12)))
                }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 16)
        }
    }

    private var playerHeader: some View {
        HStack(spacing: 8) {
            Button(action: onBack) {
                Label("返回", systemImage: "chevron.left")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 44)
                    .background(Color.white.opacity(0.14), in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("nowPlayingBack")
            .keyboardShortcut(.cancelAction)
            .layoutPriority(1)

            Spacer(minLength: 0)
            HStack(spacing: 4) {
                modeChip(title: "黑胶", tag: 0)
                modeChip(title: "封面", tag: 1)
                modeChip(title: "歌词", tag: 2)
            }
            .padding(3)
            .background(Capsule().fill(Color.white.opacity(0.14)))
            Spacer(minLength: 0)
            AirPlayRoutePickerView(tintColor: .white)
                .frame(width: 44, height: 44)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .background(.black.opacity(0.8))
    }

    private func modeChip(title: String, tag: Int) -> some View {
        Button {
            withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                displayMode = tag
                if tag == 0 || tag == 1 {
                    PreferencesStore.shared.setBool(tag == 0, forKey: PreferencesStore.Key.preferVinylMode)
                }
            }
        } label: {
            Text(title)
                .font(.system(size: 12.5, weight: displayMode == tag ? .bold : .medium))
                .foregroundStyle(displayMode == tag ? .black : .white.opacity(0.8))
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(Capsule().fill(displayMode == tag ? Color.white : Color.clear))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Realistic Vinyl Turntable Stage

    private var vinylTurntableStage: some View {
        ZStack(alignment: .topTrailing) {
            ZStack {
                // Outer Vinyl Disc with micro-grooves
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [Color(white: 0.16), Color(white: 0.06), Color(white: 0.12), Color.black],
                            center: .center,
                            startRadius: 30,
                            endRadius: 140
                        )
                    )
                    .frame(width: 274, height: 274)
                    .overlay(Circle().stroke(Color.white.opacity(0.14), lineWidth: 1.5))
                    .overlay(Circle().stroke(Color.white.opacity(0.06), lineWidth: 1).padding(22))
                    .overlay(Circle().stroke(Color.white.opacity(0.05), lineWidth: 1).padding(42))
                    .shadow(color: Color.black.opacity(0.55), radius: 24, x: 0, y: 12)

                // Center Album Label
                AsyncArtworkView(urlString: player.currentTrack?.thumb ?? "", cornerRadius: 82)
                    .frame(width: 164, height: 164)
                    .clipShape(Circle())
                    .overlay(Circle().stroke(Color.black.opacity(0.75), lineWidth: 3))

                // Spindle Hole
                Circle()
                    .fill(Color.black)
                    .frame(width: 16, height: 16)
                    .overlay(Circle().stroke(Color.white.opacity(0.4), lineWidth: 1))
            }
            .modifier(VinylRotation(isPlaying: player.isPlaying && !player.isBuffering))
            .padding(.top, 28)

            // Articulated Tonearm
            ZStack(alignment: .top) {
                Circle()
                    .fill(Color(white: 0.82))
                    .frame(width: 26, height: 26)
                    .shadow(radius: 4)
                Capsule()
                    .fill(LinearGradient(colors: [Color(white: 0.9), Color(white: 0.55)], startPoint: .leading, endPoint: .trailing))
                    .frame(width: 6, height: 112)
                    .offset(y: 12)
                RoundedRectangle(cornerRadius: 3)
                    .fill(Color(white: 0.25))
                    .frame(width: 14, height: 22)
                    .offset(y: 112)
            }
            .rotationEffect(.degrees(player.isPlaying ? 24 : 4), anchor: .top)
            .animation(.spring(response: 0.55, dampingFraction: 0.78), value: player.isPlaying)
            .offset(x: -16, y: 8)
        }
        .onTapGesture {
            withAnimation { displayMode = 2 }
        }
    }

    private var coverArtStage: some View {
        AsyncArtworkView(urlString: player.currentTrack?.thumb ?? "", cornerRadius: 24)
            .frame(width: 284, height: 284)
            .shadow(color: Color.black.opacity(0.45), radius: 26, x: 0, y: 14)
            .scaleEffect(player.isPlaying ? 1.0 : 0.92)
            .animation(.spring(response: 0.4, dampingFraction: 0.8), value: player.isPlaying)
            .onTapGesture {
                withAnimation { displayMode = 2 }
            }
    }

    private var synchronizedLyricsStage: some View {
        VStack(spacing: 8) {
            if lyrics.lines.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "quote.bubble")
                        .font(.system(size: 36))
                        .foregroundStyle(.white.opacity(0.45))
                    Text("纯音乐或暂无同步歌词")
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.68))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView(showsIndicators: false) {
                        LazyVStack(spacing: 16) {
                            Spacer().frame(height: 60)
                            ForEach(Array(lyrics.lines.enumerated()), id: \.element.id) { idx, line in
                                let active = idx == lyrics.activeIndex
                                VStack(spacing: 4) {
                                    Text(line.text)
                                        .font(.system(size: active ? 20 : 16, weight: active ? .bold : .medium))
                                        .foregroundStyle(active ? Color.white : Color.white.opacity(0.45))
                                        .multilineTextAlignment(.center)
                                    if !line.translation.isEmpty {
                                        Text(line.translation)
                                            .font(.system(size: active ? 14 : 12.5))
                                            .foregroundStyle(active ? Color.white.opacity(0.82) : Color.white.opacity(0.32))
                                            .multilineTextAlignment(.center)
                                    }
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.horizontal, 24)
                                .id(idx)
                                .onTapGesture {
                                    player.seek(toMs: line.timeMs)
                                }
                            }
                            Spacer().frame(height: 80)
                        }
                    }
                    .onChange(of: lyrics.activeIndex) { _, newIdx in
                        if newIdx >= 0 {
                            withAnimation(.easeInOut(duration: 0.35)) {
                                proxy.scrollTo(newIdx, anchor: .center)
                            }
                        }
                    }
                }

                // Lyric offset fine-tuning pills
                HStack(spacing: 12) {
                    Button("-0.5s") { lyrics.adjustOffset(deltaMs: -500) }
                    Text("偏移 \(String(format: "%+.1fs", Double(lyrics.offsetMs) / 1000.0))")
                        .font(.caption.monospaced())
                        .foregroundStyle(.white.opacity(0.7))
                        .onTapGesture { lyrics.resetOffset() }
                    Button("+0.5s") { lyrics.adjustOffset(deltaMs: 500) }
                }
                .font(.caption.bold())
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 5)
                .background(Capsule().fill(Color.white.opacity(0.12)))
            }
        }
    }
}

private struct VinylRotation: ViewModifier {
    let isPlaying: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var restingAngle: Double = 0
    @State private var startedAt: Date?

    private var isRotating: Bool { isPlaying && !reduceMotion && scenePhase == .active }

    func body(content: Content) -> some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !isRotating)) { context in
            content.rotationEffect(.degrees(angle(at: context.date)))
        }
        .onChange(of: isRotating, initial: true) { _, rotating in
            let now = Date()
            if rotating {
                startedAt = now
            } else {
                restingAngle = angle(at: now)
                startedAt = nil
            }
        }
    }

    private func angle(at date: Date) -> Double {
        guard let startedAt else { return restingAngle }
        let elapsed = max(0, date.timeIntervalSince(startedAt))
        return (restingAngle + elapsed * 19.5).truncatingRemainder(dividingBy: 360)
    }
}
