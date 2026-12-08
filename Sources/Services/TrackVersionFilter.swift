import Foundation

/// Centralized Track Version Filter Engine (1:1 port from HarmonyOS TrackVersionFilter):
/// - LIVE filtering (strictly LIVE / 现场 / 演唱会 / Unplugged — Feat collaborations are preserved)
/// - Cover filtering (Cover / 翻唱 / 翻自 — avoids false positives like Discover/Recover)
/// - Custom blocked keywords (case-insensitive substring match on title & album)
/// - Automatic query exemption when the user explicitly searches for LIVE, Cover, or a custom keyword
enum TrackVersionFilter {
    private static let liveBoundaryRegex = try? NSRegularExpression(
        pattern: #"(\(|（|\[|【|\s|-|_|/)(live|现场|演唱会|unplugged|音乐会)"#,
        options: [.caseInsensitive]
    )
    private static let liveWordRegex = try? NSRegularExpression(
        pattern: #"live版|现场版|\blive\b"#,
        options: [.caseInsensitive]
    )
    private static let coverBoundaryRegex = try? NSRegularExpression(
        pattern: #"(\(|（|\[|【|\s|-|_|/)(cover|翻唱)"#,
        options: [.caseInsensitive]
    )
    private static let coverWordRegex = try? NSRegularExpression(
        pattern: #"cover版|翻唱版|\bcover\b|原唱[:：]|（翻自|\(翻自|翻自"#,
        options: [.caseInsensitive]
    )

    static func splitKeywordInput(_ rawInput: String) -> [String] {
        let separators = CharacterSet(charactersIn: ",，、;；\r\n")
        let parts = rawInput.components(separatedBy: separators)
        var result: [String] = []
        var seen = Set<String>()
        for part in parts {
            let clean = part.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = clean.lowercased()
            if !clean.isEmpty && !seen.contains(key) {
                seen.insert(key)
                result.append(clean)
            }
        }
        return result
    }

    static func isLiveText(_ text: String) -> Bool {
        guard !text.isEmpty else { return false }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        if liveBoundaryRegex?.firstMatch(in: text, options: [], range: range) != nil {
            return true
        }
        if liveWordRegex?.firstMatch(in: text, options: [], range: range) != nil {
            return true
        }
        return false
    }

    static func isCoverText(_ text: String) -> Bool {
        guard !text.isEmpty else { return false }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        if coverBoundaryRegex?.firstMatch(in: text, options: [], range: range) != nil {
            return true
        }
        if coverWordRegex?.firstMatch(in: text, options: [], range: range) != nil {
            return true
        }
        return false
    }

    static func queryWantsLive(_ query: String) -> Bool {
        let lower = query.lowercased()
        return lower.contains("live") ||
            lower.contains("现场") ||
            lower.contains("演唱会") ||
            lower.contains("unplugged") ||
            lower.contains("音乐会")
    }

    static func queryWantsCover(_ query: String) -> Bool {
        let lower = query.lowercased()
        return lower.contains("cover") ||
            lower.contains("翻唱") ||
            lower.contains("翻自")
    }

    static func shouldFilterTrack(
        _ track: PlexTrack,
        filterLive: Bool,
        filterCover: Bool,
        customKeywords: [String],
        query: String = ""
    ) -> Bool {
        if filterLive && !queryWantsLive(query) {
            if isLiveText(track.title) || isLiveText(track.albumName) {
                return true
            }
        }
        if filterCover && !queryWantsCover(query) {
            if isCoverText(track.title) || isCoverText(track.albumName) {
                return true
            }
        }
        if !customKeywords.isEmpty {
            let qLower = query.lowercased()
            let titleLower = track.title.lowercased()
            let albumLower = track.albumName.lowercased()
            for kw in customKeywords {
                let kwLower = kw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if kwLower.isEmpty { continue }
                if !qLower.isEmpty && qLower.contains(kwLower) { continue }
                if titleLower.contains(kwLower) || albumLower.contains(kwLower) {
                    return true
                }
            }
        }
        return false
    }

    static func filterTracks(_ tracks: [PlexTrack], query: String = "") -> [PlexTrack] {
        let store = PreferencesStore.shared
        let filterLive = store.bool(forKey: PreferencesStore.Key.filterLive, defaultValue: true)
        let filterCover = store.bool(forKey: PreferencesStore.Key.filterCover, defaultValue: false)
        let customKeywords = store.loadCustomFilterKeywords()
        if !filterLive && !filterCover && customKeywords.isEmpty {
            return tracks
        }
        return tracks.filter {
            !shouldFilterTrack(
                $0,
                filterLive: filterLive,
                filterCover: filterCover,
                customKeywords: customKeywords,
                query: query
            )
        }
    }
}
