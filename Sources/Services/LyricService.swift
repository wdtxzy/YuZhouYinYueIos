import Foundation

/// Synchronized Bilingual LRC Lyrics Engine.
/// Priority: Plex sidecar stream -> NetEase Cloud (with translation) -> LRCLIB open API.
@MainActor
final class LyricService: ObservableObject {
    static let shared = LyricService()

    @Published private(set) var lines: [LyricLine] = []
    @Published private(set) var activeIndex: Int = -1
    @Published var offsetMs: Int = 0

    private var currentTrackKey: String = ""
    private let session: URLSession

    private init() {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 8
        self.session = URLSession(configuration: cfg)
    }

    func adjustOffset(deltaMs: Int) {
        offsetMs = max(-10_000, min(10_000, offsetMs + deltaMs))
    }

    func resetOffset() {
        offsetMs = 0
    }

    func loadLyrics(for track: PlexTrack) async {
        currentTrackKey = track.ratingKey
        lines = []
        activeIndex = -1
        offsetMs = 0

        if track.isAudiobook {
            return
        }

        var lrcText = ""
        var tlyricText = ""

        if !track.isLxTrack && track.sourceType != .local {
            lrcText = await PlexApiService.shared.fetchEmbeddedLyric(ratingKey: track.ratingKey)
        }

        if lrcText.isEmpty && track.lxSourceKey == "wy", let songId = track.lxSongMid, !songId.isEmpty {
            let res = await fetchNetEaseById(songId)
            lrcText = res.lrc
            tlyricText = res.tlyric
        }

        if lrcText.isEmpty {
            let res = await fetchNetEaseBySearch(title: track.title, artist: track.artistName)
            lrcText = res.lrc
            tlyricText = res.tlyric
        }

        if lrcText.isEmpty {
            lrcText = await fetchLrcLib(title: track.title, artist: track.artistName)
        }

        guard currentTrackKey == track.ratingKey else { return }
        var parsed = parseLrc(lrcText)
        if !tlyricText.isEmpty && !parsed.isEmpty {
            parsed = mergeTranslation(primary: parsed, translationRaw: tlyricText)
        }
        lines = parsed
    }

    func updatePlaybackTime(ms: Int) {
        guard !lines.isEmpty else { return }
        let target = ms + offsetMs
        var low = 0
        var high = lines.count - 1
        var ans = -1
        while low <= high {
            let mid = (low + high) >> 1
            if lines[mid].timeMs <= target + 120 {
                ans = mid
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        if ans != activeIndex {
            activeIndex = ans
        }
    }

    // MARK: - Providers

    private func fetchNetEaseById(_ songId: String) async -> (lrc: String, tlyric: String) {
        guard let url = URL(string: "https://music.163.com/api/song/lyric?id=\(songId)&lv=1&tv=1") else {
            return ("", "")
        }
        var req = URLRequest(url: url)
        req.setValue("https://music.163.com/", forHTTPHeaderField: "Referer")
        do {
            let (data, _) = try await session.data(for: req)
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { return ("", "") }
            let lrc = (json["lrc"] as? [String: Any])?["lyric"] as? String ?? ""
            let tlyric = (json["tlyric"] as? [String: Any])?["lyric"] as? String ?? ""
            return (lrc, tlyric)
        } catch {
            return ("", "")
        }
    }

    private func fetchNetEaseBySearch(title: String, artist: String) async -> (lrc: String, tlyric: String) {
        let q = "\(title) \(artist)".trimmingCharacters(in: .whitespacesAndNewlines)
        guard let encoded = q.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "https://music.163.com/api/search/get/web?s=\(encoded)&type=1&offset=0&limit=3") else {
            return ("", "")
        }
        var req = URLRequest(url: url)
        req.setValue("https://music.163.com/", forHTTPHeaderField: "Referer")
        do {
            let (data, _) = try await session.data(for: req)
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let res = json["result"] as? [String: Any],
                  let songs = res["songs"] as? [[String: Any]],
                  let firstId = songs.first?["id"] as? Int else {
                return ("", "")
            }
            return await fetchNetEaseById("\(firstId)")
        } catch {
            return ("", "")
        }
    }

    private func fetchLrcLib(title: String, artist: String) async -> String {
        guard let t = title.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let a = artist.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "https://lrclib.net/api/get?track_name=\(t)&artist_name=\(a)") else {
            return ""
        }
        do {
            let (data, resp) = try await session.data(from: url)
            guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { return "" }
            return (json["syncedLyrics"] as? String) ?? (json["plainLyrics"] as? String) ?? ""
        } catch {
            return ""
        }
    }

    // MARK: - LRC Parser

    private func parseLrc(_ raw: String) -> [LyricLine] {
        guard !raw.isEmpty else { return [] }
        let regex = try? NSRegularExpression(pattern: #"\[(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?\]"#)
        var parsed: [LyricLine] = []
        let rawLines = raw.components(separatedBy: .newlines)

        for line in rawLines {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, let regex = regex else { continue }
            let nsRange = NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)
            let matches = regex.matches(in: trimmed, range: nsRange)
            guard !matches.isEmpty else { continue }
            let lastMatchEnd = matches.last!.range.location + matches.last!.range.length
            guard let textStart = Range(NSRange(location: lastMatchEnd, length: nsRange.length - lastMatchEnd), in: trimmed) else {
                continue
            }
            let lyricText = String(trimmed[textStart]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !lyricText.isEmpty else { continue }

            for m in matches {
                guard let minRange = Range(m.range(at: 1), in: trimmed),
                      let secRange = Range(m.range(at: 2), in: trimmed),
                      let min = Int(trimmed[minRange]),
                      let sec = Int(trimmed[secRange]) else { continue }
                var fracMs = 0
                if m.range(at: 3).location != NSNotFound, let fracRange = Range(m.range(at: 3), in: trimmed) {
                    let fracStr = String(trimmed[fracRange])
                    if fracStr.count == 1 { fracMs = (Int(fracStr) ?? 0) * 100 }
                    else if fracStr.count == 2 { fracMs = (Int(fracStr) ?? 0) * 10 }
                    else { fracMs = Int(fracStr.prefix(3)) ?? 0 }
                }
                let timeMs = (min * 60 + sec) * 1000 + fracMs
                parsed.append(LyricLine(timeMs: timeMs, text: lyricText, translation: ""))
            }
        }
        return parsed.sorted { $0.timeMs < $1.timeMs }
    }

    private func mergeTranslation(primary: [LyricLine], translationRaw: String) -> [LyricLine] {
        let transLines = parseLrc(translationRaw)
        guard !transLines.isEmpty else { return primary }
        return primary.map { line in
            if let match = transLines.first(where: { abs($0.timeMs - line.timeMs) <= 600 }) {
                return LyricLine(timeMs: line.timeMs, text: line.text, translation: match.text)
            }
            return line
        }
    }
}
