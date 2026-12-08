import SwiftUI

struct MainTabView: View {
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var player: AudioPlayerEngine

    var body: some View {
        ZStack(alignment: .bottom) {
            TabView(selection: $appState.selectedTab) {
                HomeTabView()
                    .tabItem { Label(MainTab.home.title, systemImage: MainTab.home.icon) }
                    .tag(MainTab.home)

                ListenNowTabView()
                    .tabItem { Label(MainTab.listenNow.title, systemImage: MainTab.listenNow.icon) }
                    .tag(MainTab.listenNow)

                AudiobookTabView()
                    .tabItem { Label(MainTab.audiobook.title, systemImage: MainTab.audiobook.icon) }
                    .tag(MainTab.audiobook)

                EchoTabView()
                    .tabItem { Label(MainTab.echo.title, systemImage: MainTab.echo.icon) }
                    .tag(MainTab.echo)

                MineTabView()
                    .tabItem { Label(MainTab.mine.title, systemImage: MainTab.mine.icon) }
                    .tag(MainTab.mine)
            }

            if let track = player.currentTrack {
                FloatingMiniPlayerBar(track: track)
                    .padding(.horizontal, 14)
                    .padding(.bottom, 56)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .fullScreenCover(isPresented: $appState.showNowPlaying) {
            NowPlayingView { appState.showNowPlaying = false }
        }
        .sheet(isPresented: $appState.showSearch) {
            NavigationStack {
                SearchView(initialSource: appState.initialSearchSource)
            }
        }
    }
}

private struct FloatingMiniPlayerBar: View {
    let track: PlexTrack
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var player: AudioPlayerEngine

    var body: some View {
        HStack(spacing: 10) {
            Button {
                appState.showNowPlaying = true
            } label: {
                HStack(spacing: 10) {
                    AsyncArtworkView(urlString: track.thumb, cornerRadius: 10)
                        .frame(width: 42, height: 42)
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.25), lineWidth: 0.5)
                        )

                    VStack(alignment: .leading, spacing: 2) {
                        Text(track.title)
                            .font(.system(size: 14, weight: .semibold))
                            .lineLimit(1)
                        Text(track.artistName)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("打开播放页，\(track.title)")
            .accessibilityIdentifier("openNowPlaying")

            HStack(spacing: 6) {
                Button {
                    player.previousTrack()
                } label: {
                    Image(systemName: "backward.fill")
                        .font(.system(size: 14))
                        .frame(width: 30, height: 30)
                }
                .buttonStyle(.plain)

                Button {
                    player.togglePlayPause()
                } label: {
                    ZStack {
                        Circle()
                            .fill(BrandTheme.accent)
                            .frame(width: 36, height: 36)
                        if player.playState == .loading {
                            ProgressView()
                                .tint(.white)
                                .scaleEffect(0.75)
                        } else {
                            Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(.white)
                                .offset(x: player.isPlaying ? 0 : 1)
                        }
                    }
                }
                .buttonStyle(.plain)

                Button {
                    player.nextTrack()
                } label: {
                    Image(systemName: "forward.fill")
                        .font(.system(size: 14))
                        .frame(width: 30, height: 30)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            Capsule(style: .continuous)
                .fill(.ultraThinMaterial)
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(Color.white.opacity(0.28), lineWidth: 0.7)
        )
        .shadow(color: Color.black.opacity(0.14), radius: 14, x: 0, y: 6)
    }
}
