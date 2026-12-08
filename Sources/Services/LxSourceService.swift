import Foundation
import JavaScriptCore

struct MusicChart: Identifiable {
    enum Category: String, CaseIterable {
        case hot = "热歌榜"
        case pop = "流行榜"
        case rising = "飙升榜"
        case new = "新歌榜"
    }

    enum Provider: String {
        case netEase, qqMusic, kugou, kuwo
    }

    let provider: Provider
    let remoteID: Int
    let category: Category
    let title: String
    var id: String { "\(provider.rawValue):\(remoteID)" }

    static let catalog: [Self] = [
        .init(provider: .netEase, remoteID: 3778678, category: .hot, title: "网易云热歌榜"),
        .init(provider: .qqMusic, remoteID: 26, category: .hot, title: "QQ 音乐热歌榜"),
        .init(provider: .kugou, remoteID: 8888, category: .hot, title: "酷狗 TOP500"),
        .init(provider: .kuwo, remoteID: 16, category: .hot, title: "酷我热歌榜"),
        .init(provider: .qqMusic, remoteID: 4, category: .pop, title: "QQ 音乐流行指数榜"),
        .init(provider: .kuwo, remoteID: 187, category: .pop, title: "酷我流行趋势榜"),
        .init(provider: .netEase, remoteID: 19723756, category: .rising, title: "网易云飙升榜"),
        .init(provider: .qqMusic, remoteID: 62, category: .rising, title: "QQ 音乐飙升榜"),
        .init(provider: .kuwo, remoteID: 93, category: .rising, title: "酷我飙升榜"),
        .init(provider: .netEase, remoteID: 3779629, category: .new, title: "网易云新歌榜"),
        .init(provider: .qqMusic, remoteID: 27, category: .new, title: "QQ 音乐新歌榜"),
        .init(provider: .kuwo, remoteID: 17, category: .new, title: "酷我新歌榜")
    ]
}

struct MusicChartPage {
    let tracks: [PlexTrack]
    let nextPage: Int?
}

/// Online Music Search + Native iOS JavaScriptCore LX Music Script Engine.
/// Executes imported LX custom source `.js` scripts using Apple's native JavaScriptCore
/// with `globalThis.lx.request(...)` bridged directly to `URLSession`.
@MainActor
final class LxSourceService: ObservableObject {
    static let shared = LxSourceService()

    @Published private(set) var scripts: [LxSourceScript]
    @Published var sourcePriority: SourcePriorityPolicy {
        didSet {
            PreferencesStore.shared.setString(sourcePriority.rawValue, forKey: PreferencesStore.Key.sourcePriority)
        }
    }

    private let session: URLSession
    private let shareSession = URLSession(configuration: .ephemeral)
    private let jsQueue = DispatchQueue(label: "com.iamorange.yuzhouyinyue.lxjs", qos: .userInitiated)

    static let searchProviders: [MusicSearchProvider] = [
        MusicSearchProvider(id: "wy", title: "网易云音乐", colorHexStart: "FF416C", colorHexEnd: "FF4B2B"),
        MusicSearchProvider(id: "tx", title: "QQ 音乐", colorHexStart: "11998E", colorHexEnd: "38EF7D"),
        MusicSearchProvider(id: "kg", title: "酷狗音乐", colorHexStart: "2F80ED", colorHexEnd: "56CCF2"),
        MusicSearchProvider(id: "kw", title: "酷我音乐", colorHexStart: "F7971E", colorHexEnd: "FFD200")
    ]

    init(configuration: URLSessionConfiguration = .default) {
        let store = PreferencesStore.shared
        self.scripts = store.loadCodable([LxSourceScript].self, forKey: PreferencesStore.Key.lxScripts, defaultValue: [])
        let savedPolicy = store.string(forKey: PreferencesStore.Key.sourcePriority, defaultValue: SourcePriorityPolicy.plexFirstLxFallback.rawValue)
        self.sourcePriority = SourcePriorityPolicy(rawValue: savedPolicy) ?? .plexFirstLxFallback

        configuration.timeoutIntervalForRequest = 10
        self.session = URLSession(configuration: configuration)
    }

    // MARK: - Script Management

    func importScriptFromUrl(_ urlString: String) async throws -> LxSourceScript {
        guard let url = URL(string: urlString.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            throw NSError(domain: "LxSource", code: -1, userInfo: [NSLocalizedDescriptionKey: "音源脚本链接格式无效"])
        }
        let (data, resp) = try await session.data(from: url)
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let code = String(data: data, encoding: .utf8), !code.isEmpty else {
            throw NSError(domain: "LxSource", code: -2, userInfo: [NSLocalizedDescriptionKey: "下载音源脚本失败"])
        }
        return saveScript(code: code, scriptUrl: urlString)
    }

    @discardableResult
    func saveScript(code: String, scriptUrl: String = "") -> LxSourceScript {
        let name = extractHeaderTag("@name", from: code) ?? "自定义 LX 音源"
        let version = extractHeaderTag("@version", from: code) ?? "1.0.0"
        let author = extractHeaderTag("@author", from: code) ?? "未知作者"
        let desc = extractHeaderTag("@description", from: code) ?? "LX Music 兼容自定义音源"
        var supported: [String] = []
        for plat in ["wy", "tx", "kg", "kw", "mg"] {
            if code.contains("'\(plat)'") || code.contains("\"\(plat)\"") || code.contains("\(plat):") {
                supported.append(plat)
            }
        }
        if supported.isEmpty { supported = ["wy", "tx", "kg", "kw"] }

        let script = LxSourceScript(
            id: UUID().uuidString,
            name: name,
            version: version,
            author: author,
            description: desc,
            scriptUrl: scriptUrl,
            scriptCode: code,
            enabled: true,
            supportedSources: supported
        )
        scripts.removeAll(where: { $0.name == script.name && !scriptUrl.isEmpty && $0.scriptUrl == scriptUrl })
        scripts.insert(script, at: 0)
        PreferencesStore.shared.saveCodable(scripts, forKey: PreferencesStore.Key.lxScripts)
        return script
    }

    func toggleScript(id: String) {
        guard let idx = scripts.firstIndex(where: { $0.id == id }) else { return }
        scripts[idx].enabled.toggle()
        PreferencesStore.shared.saveCodable(scripts, forKey: PreferencesStore.Key.lxScripts)
    }

    func removeScript(id: String) {
        scripts.removeAll(where: { $0.id == id })
        PreferencesStore.shared.saveCodable(scripts, forKey: PreferencesStore.Key.lxScripts)
    }

    private func extractHeaderTag(_ tag: String, from code: String) -> String? {
        let key = tag.hasPrefix("@") ? String(tag.dropFirst()) : tag
        let pattern = "@\(NSRegularExpression.escapedPattern(for: key))\\s+(.+)"
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: code, range: NSRange(code.startIndex..<code.endIndex, in: code)),
              let range = Range(match.range(at: 1), in: code) else { return nil }
        return String(code[range]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Multi-Platform Metadata Search

    func search(query: String, platform: String = "all", deduplicate: Bool = true) async -> PlexSearchResult {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return PlexSearchResult(tracks: [], albums: []) }

        switch platform {
        case "wy":
            let tracks = await searchNetEase(query: q)
            return PlexSearchResult(tracks: TrackVersionFilter.filterTracks(tracks, query: q), albums: [])
        case "tx":
            let tracks = await searchQQ(query: q)
            return PlexSearchResult(tracks: TrackVersionFilter.filterTracks(tracks, query: q), albums: [])
        case "kg":
            let tracks = await searchKugou(query: q)
            return PlexSearchResult(tracks: TrackVersionFilter.filterTracks(tracks, query: q), albums: [])
        case "kw":
            let tracks = await searchKuwo(query: q)
            return PlexSearchResult(tracks: TrackVersionFilter.filterTracks(tracks, query: q), albums: [])
        default:
            async let wy = searchNetEase(query: q)
            async let tx = searchQQ(query: q)
            async let kg = searchKugou(query: q)
            async let kw = searchKuwo(query: q)
            let merged = TrackVersionFilter.filterTracks(await (wy + tx + kg + kw), query: q)
            guard deduplicate else { return PlexSearchResult(tracks: merged, albums: []) }
            var deduped: [PlexTrack] = []
            var seen = Set<String>()
            for t in merged {
                let key = "\(t.title.lowercased())_\(t.artistName.lowercased())"
                if !seen.contains(key) {
                    seen.insert(key)
                    deduped.append(t)
                }
            }
            return PlexSearchResult(tracks: deduped, albums: [])
        }
    }

    private func searchNetEase(query: String) async -> [PlexTrack] {
        guard let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "https://music.163.com/api/search/get/web?s=\(encoded)&type=1&offset=0&limit=25") else {
            return []
        }
        var req = URLRequest(url: url)
        req.setValue("https://music.163.com/", forHTTPHeaderField: "Referer")
        req.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        do {
            let (data, _) = try await session.data(for: req)
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let res = json["result"] as? [String: Any],
                  let songs = res["songs"] as? [[String: Any]] else { return [] }
            return songs.compactMap(mapNetEaseTrack)
        } catch {
            return []
        }
    }

    private func mapNetEaseTrack(_ s: [String: Any]) -> PlexTrack? {
        guard let id = s["id"] as? Int, let name = s["name"] as? String else { return nil }
        let artists = (s["artists"] as? [[String: Any]] ?? s["ar"] as? [[String: Any]] ?? [])
            .compactMap { $0["name"] as? String }.joined(separator: " / ")
        let album = s["album"] as? [String: Any] ?? s["al"] as? [String: Any]
        let albumName = album?["name"] as? String ?? ""
        let picUrl = (album?["picUrl"] as? String ?? "").replacingOccurrences(of: "http://", with: "https://")
        return PlexTrack(
            ratingKey: "lx_wy_\(id)",
            title: name,
            artistName: artists.isEmpty ? "未知歌手" : artists,
            albumName: albumName,
            albumRatingKey: "lx_wy_alb_\(album?["id"] as? Int ?? 0)",
            durationMs: s["duration"] as? Int ?? s["dt"] as? Int ?? 0,
            trackIndex: 0,
            thumb: picUrl,
            partKey: "",
            codec: "LX",
            bitrate: 320,
            sourceType: .lx,
            lxSourceKey: "wy",
            lxSongMid: "\(id)",
            lxSongId: "\(id)"
        )
    }

    private func searchQQ(query: String) async -> [PlexTrack] {
        guard let url = URL(string: "https://u.y.qq.com/cgi-bin/musicu.fcg") else { return [] }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("https://y.qq.com/", forHTTPHeaderField: "Referer")
        let body: [String: Any] = [
            "comm": ["ct": 11, "cv": "1003006", "v": "1003006", "os_ver": "17", "phonetype": "iPhone"],
            "req": [
                "module": "music.search.SearchCgiService",
                "method": "DoSearchForQQMusicDesktop",
                "param": ["query": query, "page_num": 1, "num_per_page": 25, "search_type": 0]
            ]
        ]
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        do {
            let (data, _) = try await session.data(for: req)
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let reqObj = json["req"] as? [String: Any],
                  let d = reqObj["data"] as? [String: Any],
                  let bodyObj = d["body"] as? [String: Any],
                  let songObj = bodyObj["song"] as? [String: Any],
                  let list = songObj["list"] as? [[String: Any]] else { return [] }
            return list.compactMap(mapQQTrack)
        } catch {
            return []
        }
    }

    private func mapQQTrack(_ s: [String: Any]) -> PlexTrack? {
        guard let mid = s["mid"] as? String, !mid.isEmpty, let name = s["name"] as? String else { return nil }
        let singers = (s["singer"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }.joined(separator: " / ")
        let album = s["album"] as? [String: Any]
        let albumMid = album?["mid"] as? String ?? ""
        let cover = albumMid.isEmpty ? "" : "https://y.gtimg.cn/music/photo_new/T002R300x300M000\(albumMid).jpg"
        let file = s["file"] as? [String: Any]
        return PlexTrack(
            ratingKey: "lx_tx_\(mid)",
            title: name,
            artistName: singers.isEmpty ? "未知歌手" : singers,
            albumName: album?["name"] as? String ?? "",
            albumRatingKey: albumMid.isEmpty ? "" : "lx_tx_alb_\(albumMid)",
            durationMs: (s["interval"] as? Int ?? 0) * 1000,
            trackIndex: 0,
            thumb: cover,
            partKey: "",
            codec: "LX",
            bitrate: 320,
            sourceType: .lx,
            lxSourceKey: "tx",
            lxSongMid: mid,
            lxSongId: "\(s["id"] as? Int ?? 0)",
            lxAlbumId: albumMid,
            lxStrMediaMid: file?["media_mid"] as? String ?? mid
        )
    }

    private func searchKugou(query: String) async -> [PlexTrack] {
        guard let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "https://songsearch.kugou.com/song_search_v2?keyword=\(encoded)&page=1&pagesize=20") else {
            return []
        }
        do {
            let (data, _) = try await session.data(from: url)
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let d = json["data"] as? [String: Any],
                  let lists = d["lists"] as? [[String: Any]] else { return [] }
            return lists.compactMap { s in
                guard let hash = s["FileHash"] as? String, !hash.isEmpty else { return nil }
                let name = (s["SongName"] as? String ?? "").replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
                let singer = (s["SingerName"] as? String ?? "未知歌手").replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
                return PlexTrack(
                    ratingKey: "lx_kg_\(hash)",
                    title: name,
                    artistName: singer,
                    albumName: s["AlbumName"] as? String ?? "",
                    albumRatingKey: s["AlbumID"] as? String ?? "",
                    durationMs: (s["Duration"] as? Int ?? 0) * 1000,
                    trackIndex: 0,
                    thumb: "",
                    partKey: "",
                    codec: "LX",
                    bitrate: 320,
                    sourceType: .lx,
                    lxSourceKey: "kg",
                    lxSongMid: hash,
                    lxSongId: hash,
                    lxAlbumId: s["AlbumID"] as? String ?? ""
                )
            }
        } catch {
            return []
        }
    }

    private func searchKuwo(query: String) async -> [PlexTrack] {
        guard let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "https://search.kuwo.cn/r.s?all=\(encoded)&ft=music&rformat=json&encoding=utf8&rn=20&pn=0") else {
            return []
        }
        do {
            let (data, _) = try await session.data(from: url)
            let rawText = (String(data: data, encoding: .utf8) ?? "").replacingOccurrences(of: "'", with: "\"")
            guard let fixedData = rawText.data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: fixedData) as? [String: Any],
                  let list = json["abslist"] as? [[String: Any]] else { return [] }
            return list.compactMap { s in
                let rid = (s["MUSICRID"] as? String ?? "").replacingOccurrences(of: "MUSIC_", with: "")
                guard !rid.isEmpty else { return nil }
                return PlexTrack(
                    ratingKey: "lx_kw_\(rid)",
                    title: s["SONGNAME"] as? String ?? "",
                    artistName: s["ARTIST"] as? String ?? "未知歌手",
                    albumName: s["ALBUM"] as? String ?? "",
                    albumRatingKey: "",
                    durationMs: (Int(s["DURATION"] as? String ?? "0") ?? 0) * 1000,
                    trackIndex: 0,
                    thumb: "",
                    partKey: "",
                    codec: "LX",
                    bitrate: 320,
                    sourceType: .lx,
                    lxSourceKey: "kw",
                    lxSongMid: rid,
                    lxSongId: rid
                )
            }
        } catch {
            return []
        }
    }

    // MARK: - Public Charts and Playlists

    func resolvePublicPlaylist(from input: String, preferred: OnlinePlaylistProvider) async throws -> OnlinePlaylistSource {
        try await OnlinePlaylistProvider.resolveShareText(input, preferred: preferred) { url in
            var request = URLRequest(url: url, timeoutInterval: 8)
            request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
            let (_, response) = try await self.shareSession.data(for: request, delegate: PlaylistRedirectResponse.shared)
            guard let http = response as? HTTPURLResponse, (300..<400).contains(http.statusCode),
                  let location = http.value(forHTTPHeaderField: "Location") else { return nil }
            return URL(string: location, relativeTo: url)?.absoluteURL
        }
    }

    func fetchChart(_ chart: MusicChart, page: Int = 1) async throws -> MusicChartPage {
        let tracks: [PlexTrack]
        let hasMore: Bool
        switch chart.provider {
        case .netEase:
            tracks = try await fetchNetEasePlaylist(id: String(chart.remoteID)).tracks
            hasMore = false
        case .qqMusic:
            let input = ["req": ["module": "musicToplist.ToplistInfoServer", "method": "GetDetail",
                                 "param": ["topid": chart.remoteID, "offset": (page - 1) * 50, "num": 50]] as [String: Any]]
            var address = URLComponents(string: "https://u.y.qq.com/cgi-bin/musicu.fcg")!
            let json = try JSONSerialization.data(withJSONObject: input)
            address.queryItems = [URLQueryItem(name: "data", value: String(decoding: json, as: UTF8.self))]
            let response = try await getMusicJSON(address.url!, referer: "https://y.qq.com/")
            let req = response["req"] as? [String: Any]
            let data = req?["data"] as? [String: Any]
            let details = data?["data"] as? [String: Any]
            hasMore = page * 50 < (details?["totalNum"] as? Int ?? 0)
            tracks = (data?["songInfoList"] as? [[String: Any]] ?? []).compactMap(mapQQTrack)
        case .kugou:
            let url = URL(string: "https://m.kugou.com/rank/info/?rankid=\(chart.remoteID)&page=\(page)&json=true")!
            let response = try await getMusicJSON(url, referer: "https://www.kugou.com/")
            let songs = response["songs"] as? [String: Any]
            hasMore = page * (songs?["pagesize"] as? Int ?? 30) < (songs?["total"] as? Int ?? 0)
            tracks = (songs?["list"] as? [[String: Any]] ?? []).compactMap { song in
                guard let hash = song["hash"] as? String, !hash.isEmpty,
                      let title = song["songname"] as? String else { return nil }
                let authors = (song["authors"] as? [[String: Any]] ?? [])
                    .compactMap { $0["author_name"] as? String }.joined(separator: " / ")
                let albumID = song["album_id"] as? String ?? ""
                return PlexTrack(ratingKey: "lx_kg_\(hash)", title: title, artistName: authors,
                                 albumName: song["album_name"] as? String ?? "", albumRatingKey: albumID,
                                 durationMs: (song["duration"] as? Int ?? 0) * 1000, trackIndex: 0,
                                 thumb: "", partKey: "", codec: "LX", bitrate: 320,
                                 sourceType: .lx, lxSourceKey: "kg", lxSongMid: hash, lxSongId: hash, lxAlbumId: albumID)
            }
        case .kuwo:
            let url = URL(string: "https://wapi.kuwo.cn/api/www/bang/bang/musicList?bangId=\(chart.remoteID)&pn=\(page)&rn=20")!
            let response = try await getMusicJSON(url, referer: "https://www.kuwo.cn/")
            let data = response["data"] as? [String: Any]
            let total = data?["num"] as? Int ?? Int(data?["num"] as? String ?? "") ?? 0
            hasMore = page * 20 < total
            tracks = (data?["musicList"] as? [[String: Any]] ?? []).compactMap { song in
                guard let id = song["rid"] as? Int, let title = song["name"] as? String else { return nil }
                let key = String(id)
                return PlexTrack(ratingKey: "lx_kw_\(key)", title: title, artistName: song["artist"] as? String ?? "",
                                 albumName: song["album"] as? String ?? "", albumRatingKey: "",
                                 durationMs: (song["duration"] as? Int ?? 0) * 1000, trackIndex: 0,
                                 thumb: song["pic"] as? String ?? "", partKey: "", codec: "LX", bitrate: 320,
                                 sourceType: .lx, lxSourceKey: "kw", lxSongMid: key, lxSongId: key)
            }
        }
        if page == 1 && tracks.isEmpty { throw CatalogError.empty }
        return MusicChartPage(tracks: tracks, nextPage: hasMore && !tracks.isEmpty ? page + 1 : nil)
    }

    func fetchChartPlaylist(_ chart: MusicChart) async throws -> [PlexTrack] {
        var tracks: [PlexTrack] = []
        var ids = Set<String>()
        var page: Int? = 1
        while let index = page {
            try Task.checkCancellation()
            let result = try await fetchChart(chart, page: index)
            guard !result.tracks.isEmpty else { throw CatalogError.incomplete }
            let additions = result.tracks.filter { ids.insert($0.id).inserted }
            guard !additions.isEmpty else { throw CatalogError.incomplete }
            tracks += additions
            page = result.nextPage
        }
        return tracks
    }

    func fetchNetEasePlaylist(id: String) async throws -> (title: String, tracks: [PlexTrack]) {
        guard let playlistID = Int(id), playlistID > 0, id.utf8.allSatisfy({ (48...57).contains($0) }),
              let url = URL(string: "https://music.163.com/api/v3/playlist/detail?id=\(playlistID)&n=200") else {
            throw CatalogError.invalidPlaylist
        }
        let response = try await getMusicJSON(url, referer: "https://music.163.com/")
        guard response["code"] as? Int == 200, let playlist = response["playlist"] as? [String: Any],
              playlist["id"] as? Int == playlistID, let title = playlist["name"] as? String else { throw CatalogError.empty }
        guard let total = playlist["trackCount"] as? Int, total >= 0,
              let items = playlist["trackIds"] as? [[String: Any]], items.count == total else { throw CatalogError.incomplete }
        let order = items.compactMap { $0["id"] as? Int }.map(String.init)
        guard order.count == total else { throw CatalogError.incomplete }
        let initial = (playlist["tracks"] as? [[String: Any]] ?? []).compactMap(mapNetEaseTrack)
        var tracksByID: [String: PlexTrack] = [:]
        for track in initial {
            if let id = track.lxSongId { tracksByID[id] = track }
        }
        let needed = Array(Set(order.filter { tracksByID[$0] == nil })).sorted()
        for start in stride(from: 0, to: needed.count, by: 50) {
            try Task.checkCancellation()
            let batch = needed[start..<min(start + 50, needed.count)]
            var address = URLComponents(string: "https://music.163.com/api/song/detail/")!
            address.queryItems = [URLQueryItem(name: "ids", value: "[\(batch.joined(separator: ","))]")]
            let details = try await getMusicJSON(address.url!, referer: "https://music.163.com/")
            guard details["code"] as? Int == 200, let songs = details["songs"] as? [[String: Any]] else { throw CatalogError.incomplete }
            for track in songs.compactMap(mapNetEaseTrack) {
                if let id = track.lxSongId { tracksByID[id] = track }
            }
        }
        let tracks = order.compactMap { tracksByID[$0] }
        guard tracks.count == total else { throw CatalogError.incomplete }
        return (title, tracks)
    }

    func fetchQQPlaylist(id: String) async throws -> (title: String, tracks: [PlexTrack]) {
        guard let playlistID = Int(id), playlistID > 0 else { throw CatalogError.invalidPlaylist }
        var title = "QQ 音乐歌单"
        var tracks: [PlexTrack] = []
        var seenPages = Set<[String]>()
        var expectedTotal: Int?
        repeat {
            try Task.checkCancellation()
            let offset = tracks.count
            let params: [String: Any] = ["disstid": playlistID, "dirid": 0, "tag": true,
                                         "song_begin": offset, "song_num": 100, "userinfo": true,
                                         "orderlist": true, "onlysonglist": false]
            let input = ["req": ["module": "music.srfDissInfo.DissInfo", "method": "CgiGetDiss", "param": params]]
            var address = URLComponents(string: "https://u.y.qq.com/cgi-bin/musicu.fcg")!
            let json = try JSONSerialization.data(withJSONObject: input)
            address.queryItems = [URLQueryItem(name: "data", value: String(decoding: json, as: UTF8.self))]
            let response = try await getMusicJSON(address.url!, referer: "https://y.qq.com/")
            guard let request = response["req"] as? [String: Any], request["code"] as? Int == 0,
                  let data = request["data"] as? [String: Any], data["code"] as? Int == 0,
                  let info = data["dirinfo"] as? [String: Any], info["id"] as? Int == playlistID,
                  let name = info["title"] as? String else { throw CatalogError.empty }
            guard let total = data["total_song_num"] as? Int, total >= 0,
                  expectedTotal == nil || expectedTotal == total,
                  let songs = data["songlist"] as? [[String: Any]] else { throw CatalogError.incomplete }
            expectedTotal = total
            title = name
            let page = songs.compactMap(mapQQTrack)
            guard page.count == songs.count, page.count <= total - offset,
                  (offset == total || !page.isEmpty),
                  (page.isEmpty || seenPages.insert(page.map(\.id)).inserted) else { throw CatalogError.incomplete }
            tracks += page
            if data["hasmore"] as? Int == 0, tracks.count < total { throw CatalogError.incomplete }
        } while tracks.count < (expectedTotal ?? 0)
        return (title, tracks)
    }

    private func getMusicJSON(_ url: URL, referer: String) async throws -> [String: Any] {
        var request = URLRequest(url: url)
        request.setValue(referer, forHTTPHeaderField: "Referer")
        request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw CatalogError.empty }
        return json
    }

    private enum CatalogError: LocalizedError {
        case empty, invalidPlaylist, incomplete

        var errorDescription: String? {
            switch self {
            case .empty: return "平台未返回可用曲目，请检查歌单权限或稍后重试"
            case .invalidPlaylist: return "歌单 ID 格式无效"
            case .incomplete: return "平台返回的歌单曲目不完整，请稍后重试。已保存的歌单会保留原数据。"
            }
        }
    }

    // MARK: - Native JavaScriptCore LX Script URL Resolution

    func resolveStreamUrl(for track: PlexTrack) async -> (url: String, codec: String, bitrate: Int)? {
        let enabledScripts = scripts.filter { $0.enabled }
        guard !enabledScripts.isEmpty else { return nil }
        let sourceKey = track.lxSourceKey ?? "wy"
        let qualities = ["flac", "320k", "128k"]

        for script in enabledScripts {
            if !script.supportedSources.isEmpty && !script.supportedSources.contains(sourceKey) {
                continue
            }
            for q in qualities {
                guard !Task.isCancelled else { return nil }
                if let resolved = await executeLxScript(script: script, sourceKey: sourceKey, track: track, quality: q),
                   resolved.hasPrefix("http") {
                    let codec = q == "flac" ? "FLAC" : "MP3"
                    let bitrate = q == "flac" ? 960 : (q == "320k" ? 320 : 128)
                    return (resolved, codec, bitrate)
                }
            }
        }
        return nil
    }

    private func executeLxScript(script: LxSourceScript, sourceKey: String, track: PlexTrack, quality: String) async -> String? {
        let scriptCode = script.scriptCode
        let songMid = track.lxSongMid ?? track.lxSongId ?? track.ratingKey
        let songTitle = track.title
        let songArtist = track.artistName
        let albumName = track.albumName
        let strMediaMid = track.lxStrMediaMid ?? songMid
        let albumId = track.lxAlbumId ?? ""
        let urlSession = self.session
        let queue = self.jsQueue

        return await withCheckedContinuation { continuation in
            queue.async {
                var resumed = false
                let finish: (String?) -> Void = { val in
                    if !resumed {
                        resumed = true
                        continuation.resume(returning: val)
                    }
                }

                guard let ctx = JSContext() else {
                    finish(nil)
                    return
                }

                let nativeHttp: @convention(block) (String, JSValue, JSValue) -> Void = { urlStr, optsVal, cbVal in
                    guard let url = URL(string: urlStr) else {
                        cbVal.call(withArguments: ["Invalid URL", NSNull(), NSNull()])
                        return
                    }
                    var req = URLRequest(url: url)
                    req.timeoutInterval = 8
                    let opts = optsVal.toDictionary() ?? [:]
                    req.httpMethod = (opts["method"] as? String)?.uppercased() ?? "GET"
                    if let headers = opts["headers"] as? [String: Any] {
                        for (k, v) in headers {
                            req.setValue("\(v)", forHTTPHeaderField: k)
                        }
                    }
                    if let bodyStr = opts["body"] as? String {
                        req.httpBody = bodyStr.data(using: .utf8)
                    } else if let bodyObj = opts["body"], JSONSerialization.isValidJSONObject(bodyObj) {
                        req.httpBody = try? JSONSerialization.data(withJSONObject: bodyObj)
                    }

                    let task = urlSession.dataTask(with: req) { data, resp, err in
                        queue.async {
                            if let err = err {
                                cbVal.call(withArguments: [err.localizedDescription, NSNull(), NSNull()])
                                return
                            }
                            let httpResp = resp as? HTTPURLResponse
                            let status = httpResp?.statusCode ?? 200
                            let bodyText = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
                            let parsedBody: Any = (data.flatMap { try? JSONSerialization.jsonObject(with: $0) }) ?? bodyText
                            let respObj: [String: Any] = [
                                "statusCode": status,
                                "headers": httpResp?.allHeaderFields ?? [:],
                                "body": parsedBody
                            ]
                            cbVal.call(withArguments: [NSNull(), respObj, parsedBody])
                        }
                    }
                    task.resume()
                }

                let onResolved: @convention(block) (JSValue) -> Void = { val in
                    let str = val.isString ? (val.toString() ?? "") : ""
                    finish(str.hasPrefix("http") ? str : nil)
                }

                let onFailed: @convention(block) () -> Void = {
                    finish(nil)
                }

                ctx.setObject(nativeHttp, forKeyedSubscript: "__nativeLxHttp" as NSString)
                ctx.setObject(onResolved, forKeyedSubscript: "__lxResolveDone" as NSString)
                ctx.setObject(onFailed, forKeyedSubscript: "__lxResolveFail" as NSString)

                let bootstrap = """
                var globalThis = this;
                var window = this;
                var __lxHandler = null;
                var lx = {
                  EVENT_NAMES: { request: 'request', inited: 'inited', updateAlert: 'updateAlert' },
                  version: '2.0.0',
                  env: 'mobile',
                  request: function(url, options, callback) {
                    if (typeof options === 'function') { callback = options; options = {}; }
                    __nativeLxHttp(String(url), options || {}, callback || function(){});
                  },
                  on: function(eventName, handler) {
                    if (eventName === 'request') { __lxHandler = handler; }
                  },
                  send: function(eventName, data) { return Promise.resolve(); },
                  utils: {
                    buffer: {
                      from: function(s) { return String(s || ''); },
                      bufToString: function(b) { return String(b || ''); }
                    }
                  }
                };
                globalThis.lx = lx;
                """
                ctx.evaluateScript(bootstrap)
                ctx.evaluateScript(scriptCode)

                let musicInfo: [String: Any] = [
                    "songmid": songMid,
                    "id": songMid,
                    "hash": songMid,
                    "strMediaMid": strMediaMid,
                    "albumId": albumId,
                    "name": songTitle,
                    "singer": songArtist,
                    "albumName": albumName
                ]
                let musicJsonData = (try? JSONSerialization.data(withJSONObject: musicInfo)) ?? Data("{}".utf8)
                let musicJson = String(data: musicJsonData, encoding: .utf8) ?? "{}"

                let invoke = """
                (function() {
                  if (typeof __lxHandler !== 'function') { __lxResolveFail(); return; }
                  try {
                    var p = __lxHandler({
                      source: '\(sourceKey)',
                      action: 'musicUrl',
                      info: { type: '\(quality)', musicInfo: \(musicJson) }
                    });
                    Promise.resolve(p).then(function(url) {
                      __lxResolveDone(typeof url === 'string' ? url : '');
                    }).catch(function() { __lxResolveFail(); });
                  } catch (e) { __lxResolveFail(); }
                })();
                """
                ctx.evaluateScript(invoke)

                queue.asyncAfter(deadline: .now() + 8.0) {
                    finish(nil)
                }
            }
        }
    }
}

extension OnlinePlaylistProvider {
    @MainActor
    func fetch(id: String) async throws -> (title: String, tracks: [PlexTrack]) {
        switch self {
        case .netEase: return try await LxSourceService.shared.fetchNetEasePlaylist(id: id)
        case .qqMusic: return try await LxSourceService.shared.fetchQQPlaylist(id: id)
        }
    }
}

private final class PlaylistRedirectResponse: NSObject, URLSessionTaskDelegate {
    static let shared = PlaylistRedirectResponse()

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
