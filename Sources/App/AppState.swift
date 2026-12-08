import Foundation
import SwiftUI

enum MainTab: Int, CaseIterable, Identifiable {
    case home = 0
    case listenNow = 1
    case audiobook = 2
    case echo = 3
    case mine = 4

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .home: return "首页"
        case .listenNow: return "现在就听"
        case .audiobook: return "听书"
        case .echo: return "回响"
        case .mine: return "我的"
        }
    }

    var icon: String {
        switch self {
        case .home: return "house.fill"
        case .listenNow: return "waveform.circle.fill"
        case .audiobook: return "books.vertical.fill"
        case .echo: return "sparkles"
        case .mine: return "person.crop.circle.fill"
        }
    }
}

@MainActor
final class AppState: ObservableObject {
    static let shared = AppState()

    @Published var selectedTab: MainTab = .home
    @Published var plexConfig: PlexServerConfig
    @Published var plexSetupSkipped: Bool {
        didSet {
            PreferencesStore.shared.setBool(plexSetupSkipped, forKey: PreferencesStore.Key.plexSetupSkipped)
        }
    }
    @Published var albums: [PlexAlbum] = []
    @Published var recommendedTracks: [PlexTrack] = []
    @Published private(set) var playlists: [PlexPlaylist] = []
    @Published private(set) var isLoadingPlaylists = false
    @Published private(set) var playlistLoadError: String?
    @Published var isLoadingLibrary: Bool = false
    @Published var libraryError: String = ""

    // Global presentation triggers
    @Published var showNowPlaying: Bool = false
    @Published var showSearch: Bool = false
    var initialSearchSource = "all"
    @Published var showServerSetup: Bool = false
    private var libraryLoadID = UUID()
    private var playlistLoadID = UUID()

    private init() {
        self.plexConfig = PlexApiService.shared.getConfig()
        self.plexSetupSkipped = PreferencesStore.shared.bool(forKey: PreferencesStore.Key.plexSetupSkipped, defaultValue: false)
    }

    var isPlexConfigured: Bool {
        plexConfig.isConfigured
    }

    var shouldShowOnboarding: Bool {
        !isPlexConfigured && !plexSetupSkipped
    }

    func refreshPlexConfigState() {
        let config = PlexApiService.shared.getConfig()
        let serverOrAccountChanged = config.token != plexConfig.token || config.serverUrl != plexConfig.serverUrl ||
            config.serverClientId != plexConfig.serverClientId
        if serverOrAccountChanged {
            playlists = []
            playlistLoadError = nil
            playlistLoadID = UUID()
            isLoadingPlaylists = false
        }
        if serverOrAccountChanged || config.selectedSectionKey != plexConfig.selectedSectionKey {
            albums = []
            recommendedTracks = []
            libraryError = ""
            libraryLoadID = UUID()
            isLoadingLibrary = false
        }
        plexConfig = config
    }

    func openSearch(source: String = "all") {
        initialSearchSource = source
        showSearch = true
    }

    func bootstrapOnLaunch() async {
        async let plexLibrary: Void = loadPlexLibrary()
        await LocalLibraryService.shared.scanLibrary()
        await plexLibrary
    }

    func loadPlexLibrary() async {
        async let playlistLoad: Void = loadPlexPlaylists()
        await loadPlexMusicLibrary()
        await playlistLoad
    }

    func loadPlexPlaylists() async {
        guard isPlexConfigured, !isLoadingPlaylists else { return }
        let id = UUID()
        playlistLoadID = id
        isLoadingPlaylists = true
        playlistLoadError = nil
        defer {
            if playlistLoadID == id { isLoadingPlaylists = false }
        }

        do {
            let fetched = try await PlexApiService.shared.fetchPlaylists()
            guard playlistLoadID == id, !Task.isCancelled else { return }
            playlists = fetched
        } catch {
            guard playlistLoadID == id, !Task.isCancelled else { return }
            playlistLoadError = error.localizedDescription
        }
    }

    private func loadPlexMusicLibrary() async {
        guard PlexApiService.shared.isConfigured else { return }
        let id = UUID()
        libraryLoadID = id
        isLoadingLibrary = true
        libraryError = ""
        defer {
            if libraryLoadID == id { isLoadingLibrary = false }
        }

        var sectionError: String?
        do {
            var cfg = PlexApiService.shared.getConfig()
            if cfg.selectedSectionKey.isEmpty {
                let secs = try await PlexApiService.shared.fetchMusicSections()
                guard libraryLoadID == id, !Task.isCancelled else { return }
                if let first = secs.first {
                    cfg.selectedSectionKey = first.key
                    cfg.selectedSectionTitle = first.title
                    PlexApiService.shared.setConfig(cfg)
                    plexConfig = cfg
                }
            }
        } catch {
            sectionError = error.localizedDescription
        }
        guard libraryLoadID == id, !Task.isCancelled else { return }
        async let albumsTask = PlexApiService.shared.fetchAlbums(limit: 60)
        async let recTask = PlexApiService.shared.fetchRecommendedTracks(limit: 30)
        let results = (try? await albumsTask, try? await recTask)
        guard libraryLoadID == id, !Task.isCancelled else { return }
        if let fetched = results.0 { albums = fetched }
        if let fetched = results.1 { recommendedTracks = fetched }
        if results.0 == nil || results.1 == nil {
            libraryError = sectionError ?? "部分 Plex 曲库内容加载失败，请下拉重试"
        }
    }
}
