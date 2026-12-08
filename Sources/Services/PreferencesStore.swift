import Foundation

/// Centralized persistence layer for YuzhouYinyue iOS.
/// Stores lightweight flags in UserDefaults and larger JSON collections in Application Support.
final class PreferencesStore {
    static let shared = PreferencesStore()

    private let defaults = UserDefaults.standard
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()
    private let fileManager = FileManager.default
    private let ioQueue = DispatchQueue(label: "com.iamorange.yuzhouyinyue.prefs", qos: .userInitiated)

    private var storageDirectory: URL {
        let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        let dir = base.appendingPathComponent("YuzhouYinyueStore", isDirectory: true)
        if !fileManager.fileExists(atPath: dir.path) {
            try? fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    private init() {}

    // MARK: - Keys

    enum Key {
        static let plexConfig = "opamp_plex_server_config"
        static let plexSetupSkipped = "opamp_plex_setup_skipped"
        static let sourcePriority = "opamp_source_priority_policy"
        static let filterLive = "opamp_filter_live_feat"
        static let filterCover = "opamp_filter_cover"
        static let filterCustomKeywords = "opamp_filter_custom_keywords"
        static let favoriteTracks = "opamp_favorite_tracks"
        static let localPlaylists = "opamp_local_playlists"
        static let playHistory = "opamp_play_history"
        static let lxScripts = "opamp_lx_source_scripts"
        static let biliProfile = "opamp_bili_user_profile"
        static let biliBookshelf = "opamp_bili_bookshelf"
        static let biliProgress = "opamp_bili_book_progress"
        static let biliContinuousPlay = "opamp_bili_continuous_play"
        static let audiobookProvider = "opamp_audiobook_provider"
        static let absConfig = "opamp_abs_server_config_v1"
        static let musicOpsConfig = "opamp_musicops_config"
        static let preferVinylMode = "opamp_prefer_vinyl_mode"
        static let playbackRate = "opamp_playback_rate"
        static let preloadPlexTrackBeforePlayback = "opamp_preload_plex_track_before_playback"
    }

    // MARK: - Primitive Helpers

    func bool(forKey key: String, defaultValue: Bool = false) -> Bool {
        if defaults.object(forKey: key) == nil {
            return defaultValue
        }
        return defaults.bool(forKey: key)
    }

    func setBool(_ value: Bool, forKey key: String) {
        defaults.set(value, forKey: key)
    }

    func string(forKey key: String, defaultValue: String = "") -> String {
        defaults.string(forKey: key) ?? defaultValue
    }

    func setString(_ value: String, forKey key: String) {
        defaults.set(value, forKey: key)
    }

    func double(forKey key: String, defaultValue: Double = 1.0) -> Double {
        if defaults.object(forKey: key) == nil {
            return defaultValue
        }
        return defaults.double(forKey: key)
    }

    func setDouble(_ value: Double, forKey key: String) {
        defaults.set(value, forKey: key)
    }

    // MARK: - Codable File Store

    func loadCodable<T: Decodable>(_ type: T.Type, forKey key: String, defaultValue: T) -> T {
        let fileURL = storageDirectory.appendingPathComponent("\(key).json")
        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? decoder.decode(T.self, from: data) {
            return decoded
        }
        if let data = defaults.data(forKey: key),
           let decoded = try? decoder.decode(T.self, from: data) {
            return decoded
        }
        return defaultValue
    }

    func saveCodable<T: Encodable>(_ value: T, forKey key: String) {
        guard let data = try? encoder.encode(value) else { return }
        let fileURL = storageDirectory.appendingPathComponent("\(key).json")
        ioQueue.async {
            try? data.write(to: fileURL, options: [.atomic])
        }
    }

    func removeCodable(forKey key: String) {
        let fileURL = storageDirectory.appendingPathComponent("\(key).json")
        defaults.removeObject(forKey: key)
        ioQueue.async {
            try? self.fileManager.removeItem(at: fileURL)
        }
    }

    // MARK: - Convenience Accessors

    func loadPlexConfig() -> PlexServerConfig {
        loadCodable(PlexServerConfig.self, forKey: Key.plexConfig, defaultValue: PlexServerConfig())
    }

    func savePlexConfig(_ config: PlexServerConfig) {
        saveCodable(config, forKey: Key.plexConfig)
    }

    func clearPlexConfig() {
        removeCodable(forKey: Key.plexConfig)
    }

    func loadCustomFilterKeywords() -> [String] {
        loadCodable([String].self, forKey: Key.filterCustomKeywords, defaultValue: [])
    }

    func saveCustomFilterKeywords(_ keywords: [String]) {
        saveCodable(keywords, forKey: Key.filterCustomKeywords)
    }
}
