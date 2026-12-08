import SwiftUI

@main
struct YuzhouYinyueApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @State private var fileOpenTask: Task<Void, Never>?
    @StateObject private var appState = AppState.shared
    @StateObject private var player = AudioPlayerEngine.shared
    @StateObject private var lyrics = LyricService.shared
    @StateObject private var biliService = BilibiliService.shared
    @StateObject private var absService = AudiobookshelfService.shared
    @StateObject private var lxService = LxSourceService.shared
    @StateObject private var localLibrary = LocalLibraryService.shared
    @StateObject private var echoService = EchoStatsService.shared
    @StateObject private var musicOps = MusicOpsService.shared

    var body: some Scene {
        WindowGroup {
            RootContainerView()
                .environmentObject(appState)
                .environmentObject(player)
                .environmentObject(lyrics)
                .environmentObject(biliService)
                .environmentObject(absService)
                .environmentObject(lxService)
                .environmentObject(localLibrary)
                .environmentObject(echoService)
                .environmentObject(musicOps)
                .tint(BrandTheme.accent)
                .task {
                    await appState.bootstrapOnLaunch()
                }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .background { player.persistAudiobookProgress() }
                }
                .onOpenURL { url in
                    if url.scheme == PlaybackWidgetData.route.scheme, url.host == PlaybackWidgetData.route.host {
                        if player.currentTrack == nil, let track = PlaybackWidgetPublisher.lastPlayableTrack() {
                            player.playSingle(track)
                        }
                        appState.showNowPlaying = player.currentTrack != nil
                        return
                    }
                    guard url.isFileURL else { return }
                    fileOpenTask?.cancel()
                    fileOpenTask = Task {
                        let result = await localLibrary.importFiles(urls: [url])
                        if !Task.isCancelled, let imported = result.tracks.first {
                            player.playSingle(imported)
                        }
                    }
                }
        }
    }
}

private struct RootContainerView: View {
    @EnvironmentObject private var appState: AppState

    var body: some View {
        Group {
            if appState.shouldShowOnboarding {
                OnboardingWelcomeView()
            } else {
                MainTabView()
            }
        }
        .sheet(isPresented: $appState.showServerSetup) {
            NavigationStack {
                ServerSetupView()
            }
        }
    }
}

private struct OnboardingWelcomeView: View {
    @EnvironmentObject private var appState: AppState

    var body: some View {
        ZStack {
            AmbientBackdropView()

            VStack(spacing: 24) {
                Spacer()

                ZStack {
                    RoundedRectangle(cornerRadius: 26, style: .continuous)
                        .fill(Color.white)
                        .frame(width: 92, height: 92)
                        .shadow(color: Color.black.opacity(0.12), radius: 18, x: 0, y: 8)
                    Image(systemName: "record.circle.fill")
                        .font(.system(size: 52))
                        .foregroundStyle(BrandTheme.accent)
                }

                VStack(spacing: 8) {
                    Text("宇宙音乐")
                        .font(.system(size: 32, weight: .bold, design: .rounded))
                    Text("连接你的 Plex 无损曲库、B 站与自建听书及在线音源，在 iPhone 与 iPad 上畅享高解析聆听体验")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 36)
                }

                VStack(spacing: 12) {
                    Button {
                        appState.showServerSetup = true
                    } label: {
                        Text("使用 Plex 账号登录")
                            .frame(maxWidth: 240)
                    }
                    .buttonStyle(LiquidGlassCapsuleButtonStyle(accent: true))

                    Button {
                        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                            appState.plexSetupSkipped = true
                        }
                    } label: {
                        Text("跳过，直接进入首页")
                            .frame(maxWidth: 240)
                    }
                    .buttonStyle(LiquidGlassCapsuleButtonStyle(accent: false))

                    Text("跳过后仍可使用在线搜索、听书与本地无损音乐，随时可在「我的」绑定 Plex")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 36)
                        .padding(.top, 4)
                }

                Spacer()
            }
            .padding()
        }
    }
}
