import Foundation

struct MusicSyncSnapshot: Codable, Equatable {
    struct Preferences: Codable, Equatable {
        var sourcePriority: SourcePriorityPolicy
        var filterLive: Bool
        var filterCover: Bool
        var filterKeywords: [String]
        var playbackRate: Double
    }

    var version = 1
    var preferences: Preferences
    var favorites: [PlexTrack]
    var playlists: [LocalPlaylist]
    var bookshelf: [BiliVideoItem]
    var bookProgress: [BiliBookProgress]

    func merging(remote: Self, base: Self?) -> Self {
        let mergedPreferences: Preferences
        if let base {
            mergedPreferences = Preferences(
                sourcePriority: preferences.sourcePriority == base.preferences.sourcePriority ? remote.preferences.sourcePriority : preferences.sourcePriority,
                filterLive: preferences.filterLive == base.preferences.filterLive ? remote.preferences.filterLive : preferences.filterLive,
                filterCover: preferences.filterCover == base.preferences.filterCover ? remote.preferences.filterCover : preferences.filterCover,
                filterKeywords: preferences.filterKeywords == base.preferences.filterKeywords ? remote.preferences.filterKeywords : preferences.filterKeywords,
                playbackRate: preferences.playbackRate == base.preferences.playbackRate ? remote.preferences.playbackRate : preferences.playbackRate
            )
        } else {
            mergedPreferences = remote.preferences
        }
        let progress = (bookProgress + remote.bookProgress).sorted { $0.updatedAt > $1.updatedAt }
        var progressIDs = Set<String>()
        return Self(
            preferences: mergedPreferences,
            favorites: merge(favorites, remote.favorites, base?.favorites),
            playlists: merge(playlists, remote.playlists, base?.playlists),
            bookshelf: merge(bookshelf, remote.bookshelf, base?.bookshelf),
            bookProgress: Array(progress.filter { progressIDs.insert($0.id).inserted }.prefix(60))
        )
    }

    private func merge<Item: Identifiable & Equatable>(_ local: [Item], _ remote: [Item], _ base: [Item]?) -> [Item] {
        let localByID = Dictionary(local.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let remoteByID = Dictionary(remote.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let baseByID = Dictionary((base ?? []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var visited = Set<Item.ID>()
        return (local + remote).compactMap { item in
            guard visited.insert(item.id).inserted else { return nil }
            let current = localByID[item.id]
            let incoming = remoteByID[item.id]
            guard base != nil else { return current ?? incoming }
            return current == baseByID[item.id] ? incoming : current
        }
    }
}
