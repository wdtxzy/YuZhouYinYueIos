import SwiftUI

struct ListenNowTabView: View {
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var player: AudioPlayerEngine
    @EnvironmentObject private var localLibrary: LocalLibraryService

    var body: some View {
        ZStack {
            AmbientBackdropView(darkCanvas: true)

            if let track = player.currentTrack, !track.thumb.isEmpty {
                AsyncArtworkView(urlString: track.thumb, cornerRadius: 0)
                    .opacity(0.24)
                    .blur(radius: 64)
                    .ignoresSafeArea()
            }

            VStack(spacing: 24) {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("现在就听")
                            .font(.system(size: 28, weight: .bold))
                            .foregroundStyle(.white)
                        Text("私人漫游电台 · 沉浸无损声场")
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.68))
                    }
                    Spacer()
                    Button {
                        startInstantRoam()
                    } label: {
                        Label("换一批", systemImage: "shuffle")
                    }
                    .buttonStyle(LiquidGlassCapsuleButtonStyle(accent: false, dark: true))
                }
                .padding(.horizontal, 20)
                .padding(.top, 14)

                Spacer()

                // Floating Cover Aura
                ZStack {
                    Circle()
                        .fill(BrandTheme.accent.opacity(0.25))
                        .frame(width: 260, height: 260)
                        .blur(radius: 40)

                    AsyncArtworkView(
                        urlString: player.currentTrack?.thumb ?? appState.recommendedTracks.first?.thumb ?? "",
                        cornerRadius: 28,
                        placeholderSymbol: "waveform"
                    )
                    .frame(width: 248, height: 248)
                    .shadow(color: Color.black.opacity(0.45), radius: 26, x: 0, y: 14)
                    .onTapGesture {
                        if player.currentTrack != nil {
                            appState.showNowPlaying = true
                        } else {
                            startInstantRoam()
                        }
                    }
                }

                VStack(spacing: 6) {
                    Text(player.currentTrack?.title ?? "开启私人音乐漫游")
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(player.currentTrack?.artistName ?? "点击播放，随机畅听你的曲库与喜爱单曲")
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.72))
                        .lineLimit(1)
                }
                .padding(.horizontal, 24)

                // Large Transport Bar
                HStack(spacing: 34) {
                    Button {
                        player.previousTrack()
                    } label: {
                        Image(systemName: "backward.fill")
                            .font(.system(size: 26))
                            .foregroundStyle(.white)
                    }

                    Button {
                        if player.currentTrack == nil {
                            startInstantRoam()
                        } else {
                            player.togglePlayPause()
                        }
                    } label: {
                        ZStack {
                            Circle()
                                .fill(BrandTheme.accent)
                                .frame(width: 72, height: 72)
                                .shadow(color: BrandTheme.accent.opacity(0.45), radius: 18, x: 0, y: 8)
                            Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 28, weight: .bold))
                                .foregroundStyle(.white)
                                .offset(x: player.isPlaying ? 0 : 2)
                        }
                    }

                    Button {
                        if player.queue.isEmpty {
                            startInstantRoam()
                        } else {
                            player.nextTrack()
                        }
                    } label: {
                        Image(systemName: "forward.fill")
                            .font(.system(size: 26))
                            .foregroundStyle(.white)
                    }
                }

                Spacer()
                Spacer().frame(height: 82)
            }
        }
    }

    private func startInstantRoam() {
        let pool = !appState.recommendedTracks.isEmpty
            ? appState.recommendedTracks
            : (!player.favoriteTracks.isEmpty ? player.favoriteTracks : localLibrary.tracks)
        guard !pool.isEmpty else {
            appState.openSearch()
            return
        }
        player.play(tracks: pool.shuffled(), startIndex: 0)
    }
}
