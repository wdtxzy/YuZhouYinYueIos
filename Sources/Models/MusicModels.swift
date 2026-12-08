import Foundation

// MARK: - Playback & Policy Enums

enum PlaybackMode {
    case listLoop
    case singleLoop
    case shuffle

    func next(canShuffle: Bool) -> PlaybackMode {
        switch self {
        case .listLoop: return .singleLoop
        case .singleLoop: return canShuffle ? .shuffle : .listLoop
        case .shuffle: return .listLoop
        }
    }

    var symbolName: String {
        switch self {
        case .listLoop: return "repeat"
        case .singleLoop: return "repeat.1"
        case .shuffle: return "shuffle"
        }
    }

    var label: String {
        switch self {
        case .listLoop: return "列表循环"
        case .singleLoop: return "单曲循环"
        case .shuffle: return "随机播放"
        }
    }
}

struct ShufflePlaybackOrder {
    private(set) var indices: [Int] = []

    mutating func reset(count: Int, startingAt index: Int) {
        indices = [index] + (0..<count).filter { $0 != index }.shuffled()
    }

    mutating func next(after current: Int) -> Int? {
        guard let position = indices.firstIndex(of: current) else { return nil }
        if position + 1 < indices.count { return indices[position + 1] }
        indices.shuffle()
        if indices.first == current, let nextPosition = indices.indices.dropFirst().randomElement() {
            indices.swapAt(0, nextPosition)
        }
        return indices.first
    }

    func previous(before current: Int) -> Int? {
        guard let position = indices.firstIndex(of: current) else { return nil }
        return position > 0 ? indices[position - 1] : indices.last
    }

    mutating func prioritize(_ selected: Int, after current: Int) {
        guard let position = indices.firstIndex(of: current),
              let selectedPosition = indices.firstIndex(of: selected), selectedPosition > position else { return }
        indices.remove(at: selectedPosition)
        indices.insert(selected, at: position + 1)
    }

    mutating func insertNext(at index: Int, after current: Int) {
        guard let position = indices.firstIndex(of: current) else { return }
        indices = indices.map { $0 >= index ? $0 + 1 : $0 }
        indices.insert(index, at: position + 1)
    }
}

enum PlayState: String, Codable {
    case idle
    case loading
    case playing
    case paused
    case stopped
    case error
}

enum TrackSourceType: String, Codable, Hashable {
    case plex
    case lx
    case local
    case bili
    case abs
}

enum SourcePriorityPolicy: String, Codable, CaseIterable {
    case plexFirstLxFallback = "plex_first_lx_fallback"
    case plexOnly = "plex_only"
    case lxOnly = "lx_only"

    var label: String {
        switch self {
        case .plexFirstLxFallback: return "优先 Plex 无损，未命中回退在线音源"
        case .plexOnly: return "仅使用 Plex 自建曲库"
        case .lxOnly: return "仅使用在线音源"
        }
    }
}

// MARK: - Plex Models

struct PlexServerConnection: Codable, Hashable, Identifiable {
    var id: String { uri }
    var uri: String
    var local: Bool
    var relay: Bool
}

struct PlexServerConfig: Codable, Hashable {
    var serverUrl: String = ""
    var token: String = ""
    var clientId: String = "yuzhouyinyue-ios-default"
    var selectedSectionKey: String = ""
    var selectedSectionTitle: String = ""
    var username: String = ""
    var serverName: String = ""
    var avatarUrl: String = ""
    var authToken: String = ""
    var serverClientId: String = ""
    var connections: [PlexServerConnection] = []

    var isConfigured: Bool {
        !serverUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

struct PlexAuthUser: Codable, Hashable {
    var authToken: String
    var username: String
    var email: String
    var thumb: String
}

struct PlexDiscoveredServer: Codable, Hashable, Identifiable {
    var id: String { clientIdentifier }
    var name: String
    var clientIdentifier: String
    var accessToken: String
    var connections: [PlexServerConnection]
    var preferredUri: String
}

struct PlexLibrarySection: Codable, Hashable, Identifiable {
    var id: String { key }
    var key: String
    var title: String
    var type: String
}

struct PlexAlbum: Codable, Hashable, Identifiable {
    var id: String { ratingKey }
    var ratingKey: String
    var title: String
    var artistName: String
    var year: Int
    var thumb: String
    var leafCount: Int
    var sourcePlatform: String?
    var artistRatingKey: String?
}

struct PlexArtist: Hashable, Identifiable {
    var id: String { ratingKey }
    var ratingKey: String
    var name: String
    var thumb: String
    var summary: String
}

struct PlexArtistDetail {
    var artist: PlexArtist
    var topTracks: [PlexTrack]
    var albums: [PlexAlbum]
}

struct PlexTrack: Codable, Hashable, Identifiable {
    var id: String { ratingKey }
    var ratingKey: String
    var title: String
    var artistName: String
    var albumName: String
    var albumRatingKey: String
    var durationMs: Int
    var trackIndex: Int
    var thumb: String
    var partKey: String
    var codec: String
    var bitrate: Int
    var sourceType: TrackSourceType?
    var preferPlexMatch: Bool?
    var lxSourceKey: String?
    var lxSongMid: String?
    var lxSongId: String?
    var lxAlbumId: String?
    var lxStrMediaMid: String?
    var lxQualityHashes: [String: String]?
    var localUri: String?
    var biliBvid: String?
    var biliCid: Int?
    var biliAid: Int?
    var biliPageIndex: Int?
    var biliTotalPages: Int?
    var absItemId: String?
    var absEpisodeId: String?
    var absSessionId: String?
    var absTrackStartOffsetSec: Double?
    var absBookDurationSec: Double?
    var absStreamUrl: String?
    var musicOpsJobId: String?
    var musicOpsSubmittedAt: Int64?
    var artistRatingKey: String?

    var isLxTrack: Bool {
        if sourceType == .local || sourceType == .bili || sourceType == .abs {
            return false
        }
        if sourceType == .plex && !partKey.isEmpty {
            return false
        }
        if sourceType == .lx {
            return true
        }
        if let key = lxSourceKey, !key.isEmpty {
            return true
        }
        if let mid = lxSongMid, !mid.isEmpty {
            return true
        }
        if ratingKey.hasPrefix("lx_") || ratingKey.hasPrefix("apple_") || ratingKey.hasPrefix("imp_") {
            return true
        }
        let upper = codec.uppercased()
        return upper.hasPrefix("LX") || upper == "TOP100"
    }

    var isAudiobook: Bool {
        sourceType == .bili || sourceType == .abs
    }

    func matchingRecording(in candidates: [PlexTrack]) -> PlexTrack? {
        matchingRecordings(in: candidates).first
    }

    func matchingRecordings(in candidates: [PlexTrack]) -> [PlexTrack] {
        let titleKey = Self.recordingKey(title)
        let artistKey = Self.recordingKey(artistName)
        guard !titleKey.isEmpty, !artistKey.isEmpty, artistKey != "未知歌手" else { return [] }
        let albumKey = Self.recordingKey(albumName)
        let matches = candidates.filter { candidate in
            Self.recordingKey(candidate.title) == titleKey &&
            Self.recordingKey(candidate.artistName) == artistKey &&
            (durationMs <= 0 || candidate.durationMs <= 0 || abs(durationMs - candidate.durationMs) <= 8_000)
        }
        guard !albumKey.isEmpty else { return matches }
        return matches.filter { Self.recordingKey($0.albumName) == albumKey } +
            matches.filter { Self.recordingKey($0.albumName) != albumKey }
    }

    private static func recordingKey(_ value: String) -> String {
        let folded = value.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        return folded.split { $0.isWhitespace }.joined(separator: " ")
    }

    var qualityBadgeText: String {
        let c = codec.uppercased()
        if c == "FLAC" || c == "ALAC" || c == "WAV" || c == "DSD" || c == "AIFF" || bitrate >= 800 {
            return bitrate >= 1400 ? "HR" : "SQ"
        }
        if bitrate >= 300 || c == "MP3" || c == "AAC" || c == "M4A" {
            return bitrate >= 300 ? "HQ" : c.isEmpty ? "HD" : c
        }
        return c.isEmpty ? "HQ" : c
    }

    var isLossless: Bool {
        let c = codec.lowercased()
        return ["flac", "alac", "wav", "dsd", "aiff", "ape"].contains(c) || bitrate >= 800
    }
}

struct PlexPlaylist: Codable, Hashable, Identifiable {
    var id: String { ratingKey }
    var ratingKey: String
    var title: String
    var leafCount: Int
    var durationMs: Int
    var thumb: String
    var isSmart: Bool? = nil
}

struct PlexSearchResult: Codable, Hashable {
    var tracks: [PlexTrack]
    var albums: [PlexAlbum]
}

struct LocalPlaylist: Codable, Hashable, Identifiable {
    var id: String
    var title: String
    var tracks: [PlexTrack]
    var createdAt: Int64
    var sourceUrl: String?
    var sourcePlatform: String?
}

// MARK: - Lyrics Models

struct LyricLine: Codable, Hashable, Identifiable {
    var id: Int { timeMs }
    var timeMs: Int
    var text: String
    var translation: String
}

// MARK: - Echo Listening Analytics Models

struct PlayEventRecord: Codable, Hashable, Identifiable {
    var id: String { playbackID?.uuidString ?? "\(timestamp)_\(ratingKey)" }
    var timestamp: Int64
    var ratingKey: String
    var title: String
    var artistName: String
    var albumName: String
    var albumRatingKey: String
    var thumb: String
    var durationMs: Int
    var completed: Bool
    var playbackID: UUID?
    var track: PlexTrack?
}

struct EchoTrackStat: Hashable, Identifiable {
    var id: String { track.ratingKey }
    var track: PlexTrack
    var playCount: Int
    var totalMinutes: Int
}

struct EchoArtistStat: Hashable, Identifiable {
    var id: String { artistName }
    var artistName: String
    var thumb: String
    var playCount: Int
    var totalMinutes: Int
    var songCount: Int
}

struct EchoAlbumStat: Hashable, Identifiable {
    var id: String { albumRatingKey.isEmpty ? albumName : albumRatingKey }
    var albumName: String
    var albumRatingKey: String
    var artistName: String
    var thumb: String
    var playCount: Int
}

struct EchoStats: Hashable {
    var year: Int
    var month: Int // 0 = full year, 1...12 = month
    var totalMinutes: Int
    var totalPlays: Int
    var uniqueSongs: Int
    var uniqueArtists: Int
    var topTracks: [EchoTrackStat]
    var topArtists: [EchoArtistStat]
    var topAlbums: [EchoAlbumStat]
    var hourlyCounts: [Int]
    var activeDays: Int
    var peakHour: Int
    var completionRate: Int
}

// MARK: - LX Source & Online Music Models

struct LxSourceScript: Codable, Hashable, Identifiable {
    var id: String
    var name: String
    var version: String
    var author: String
    var description: String
    var scriptUrl: String
    var scriptCode: String
    var enabled: Bool
    var supportedSources: [String]
}

struct MusicSearchProvider: Identifiable {
    var id: String
    var title: String
    var colorHexStart: String
    var colorHexEnd: String
}

// MARK: - Bilibili Audiobook Models

struct BiliUserProfile: Codable, Hashable {
    var mid: Int = 0
    var uname: String = "游客模式"
    var face: String = ""
    var vipType: Int = 0
    var vipLabel: String = ""
    var level: Int = 0
    var isLogin: Bool = false
    var cookie: String = ""
    var loginMethod: String = "guest"

    static let guest = BiliUserProfile()
}

struct BiliQrSession: Hashable {
    var url: String
    var qrcodeKey: String
}

struct BiliQrPollResult: Hashable {
    var code: Int
    var message: String
    var cookie: String
}

struct BiliVideoItem: Codable, Hashable, Identifiable {
    var id: String { bvid }
    var bvid: String
    var aid: Int
    var cid: Int
    var title: String
    var author: String
    var mid: Int
    var pic: String
    var durationSec: Int
    var playCount: Int
    var desc: String
    var partCount: Int
    var categoryTag: String
}

struct BiliChapterItem: Codable, Hashable, Identifiable {
    var id: String { "\(bvid)_\(cid)_\(page)" }
    var cid: Int
    var page: Int
    var partTitle: String
    var durationSec: Int
    var bvid: String
    var cover: String?
}

struct BiliVideoDetail: Hashable {
    var video: BiliVideoItem
    var chapters: [BiliChapterItem]
    var seasonTitle: String?
    var currentChapterIndex: Int?
}

struct BiliFavFolder: Codable, Hashable, Identifiable {
    var id: Int
    var title: String
    var mediaCount: Int
    var cover: String
}

struct BiliBookProgress: Codable, Hashable, Identifiable {
    var id: String { bvid }
    var bvid: String
    var cid: Int
    var page: Int
    var totalPages: Int
    var partTitle: String
    var bookTitle: String
    var author: String
    var cover: String
    var positionMs: Int
    var durationMs: Int
    var updatedAt: Int64
}

struct BiliAudioStreamResult: Hashable {
    var url: String
    var headers: [String: String]
    var codec: String
    var bitrate: Int
}

struct BiliAudiobookCategory: Identifiable, Hashable {
    var id: String
    var label: String
    var query: String
    var order: String
    var subtitle: String

    static let all: [BiliAudiobookCategory] = [
        BiliAudiobookCategory(id: "featured", label: "精选听书", query: "有声书 全集 完整版", order: "totalrank", subtitle: "长篇有声小说与高分合集"),
        BiliAudiobookCategory(id: "pingshu", label: "评书相声", query: "评书 全集 音频", order: "click", subtitle: "单田芳 · 郭德纲 · 经典评书"),
        BiliAudiobookCategory(id: "podcast", label: "播客电台", query: "播客 深度对谈 长音频", order: "totalrank", subtitle: "思想漫谈 · 治愈电台"),
        BiliAudiobookCategory(id: "history", label: "人文历史", query: "历史 讲书 有声全集", order: "click", subtitle: "上下五千年 · 名家精讲"),
        BiliAudiobookCategory(id: "scifi", label: "科幻悬疑", query: "科幻 悬疑 广播剧 有声小说", order: "totalrank", subtitle: "三体 · 悬疑推理 · 精品广播剧"),
        BiliAudiobookCategory(id: "sleep", label: "助眠读物", query: "睡前 听书 助眠 故事", order: "stow", subtitle: "温柔朗读 · 伴眠白噪故事")
    ]
}

// MARK: - Self-Hosted Audiobookshelf (汤圆听书兼容) Models

struct AbsServerConfig: Codable, Hashable {
    var serverUrl: String = ""
    var token: String = ""
    var username: String = ""
    var userId: String = ""
    var serverVersion: String = ""
    var selectedLibraryId: String = ""
    var selectedLibraryName: String = ""
    var authMode: String = "password"

    var isConfigured: Bool {
        !serverUrl.isEmpty && !token.isEmpty
    }
}

struct AbsLibrary: Codable, Hashable, Identifiable {
    var id: String
    var name: String
    var mediaType: String
    var icon: String
    var displayOrder: Int
}

struct AbsChapter: Codable, Hashable, Identifiable {
    var id: Int
    var start: Double
    var end: Double
    var title: String
}

struct AbsAudioTrack: Codable, Hashable, Identifiable {
    var id: Int { index }
    var index: Int
    var startOffset: Double
    var duration: Double
    var title: String
    var contentUrl: String
    var mimeType: String
    var codec: String
    var bitRate: Int
    var ino: String
}

struct AbsMediaProgress: Codable, Hashable {
    var libraryItemId: String
    var episodeId: String
    var duration: Double
    var progress: Double
    var currentTime: Double
    var isFinished: Bool
    var lastUpdate: Int64
}

struct AbsBookItem: Codable, Hashable, Identifiable {
    var id: String
    var libraryId: String
    var mediaType: String
    var title: String
    var subtitle: String
    var authorName: String
    var narratorName: String
    var seriesName: String
    var description: String
    var publishedYear: String
    var duration: Double
    var numChapters: Int
    var numTracks: Int
    var coverUrl: String
    var addedAt: Int64
    var progress: AbsMediaProgress?
}

struct AbsBookDetail: Hashable {
    var item: AbsBookItem
    var chapters: [AbsChapter]
    var audioTracks: [AbsAudioTrack]
    var progress: AbsMediaProgress?

    var resumeTime: Double {
        guard let progress, !progress.isFinished, progress.currentTime.isFinite else { return 0 }
        return max(0, progress.currentTime)
    }

    func playbackPosition(at bookTime: Double, in tracks: [PlexTrack]) -> (index: Int, positionMs: Int) {
        guard bookTime.isFinite, bookTime >= 0 else { return (0, 0) }
        let index = tracks.lastIndex { ($0.absTrackStartOffsetSec ?? 0) <= bookTime } ?? 0
        guard tracks.indices.contains(index) else { return (0, 0) }
        let track = tracks[index]
        let offset = track.absTrackStartOffsetSec ?? 0
        let milliseconds = max(0, bookTime - offset) * 1000
        if track.durationMs > 0 && milliseconds >= Double(track.durationMs - 1) {
            return (index, track.durationMs - 1)
        }
        guard let positionMs = Int(exactly: milliseconds.rounded(.down)) else { return (index, 0) }
        return (index, positionMs)
    }
}

struct AbsStreamResult: Hashable {
    var url: String
    var headers: [String: String]
    var codec: String
    var bitrate: Int
    var sessionId: String
}

// MARK: - MusicOps Config & Status

struct MusicOpsConfig: Codable, Hashable {
    var enabled: Bool = false
    var serverUrl: String = ""
    var username: String = ""
    var password: String = ""
    var autoSubmitUnmatched: Bool = false
    var autoSubscribePlaylistUrl: Bool = false
    var subscriptionIntervalHours: Int = 6
    var openListUrl: String = ""
}

struct MusicOpsStatusSummary: Hashable {
    var ok: Bool
    var activeCount: Int
    var queuedCount: Int
    var reviewCount: Int
    var failedCount: Int
    var finishedCount: Int
    var totalCount: Int
    var pipelinePaused: Bool
    var message: String
}

// MARK: - Formatting Helpers

enum DurationFormatter {
    static func formatMs(_ ms: Int) -> String {
        guard ms > 0 else { return "0:00" }
        let totalSeconds = ms / 1000
        let hours = totalSeconds / 3600
        let minutes = (totalSeconds % 3600) / 60
        let seconds = totalSeconds % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%d:%02d", minutes, seconds)
    }

    static func formatSeconds(_ seconds: Int) -> String {
        formatMs(seconds * 1000)
    }
}
