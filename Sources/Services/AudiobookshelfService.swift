import Foundation

/// Self-hosted Audiobookshelf (ABS · 汤圆听书协议兼容) Client for iOS.
/// Supports Password / API Token auth, multi-library switching, personalized shelves,
/// library browsing & search, expanded book details, direct play sessions, and cloud progress sync.
@MainActor
final class AudiobookshelfService: ObservableObject {
    static let shared = AudiobookshelfService()

    @Published private(set) var config: AbsServerConfig
    @Published private(set) var libraries: [AbsLibrary] = []

    private let session: URLSession

    private init() {
        self.config = PreferencesStore.shared.loadCodable(
            AbsServerConfig.self,
            forKey: PreferencesStore.Key.absConfig,
            defaultValue: AbsServerConfig()
        )
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 12
        self.session = URLSession(configuration: cfg)
    }

    var isConfigured: Bool {
        config.isConfigured
    }

    func getStreamHeaders() -> [String: String] {
        var headers: [String: String] = ["User-Agent": "YuzhouYinyueIOS/1.0 (Audiobookshelf Compatible)"]
        if !config.token.isEmpty {
            headers["Authorization"] = "Bearer \(config.token)"
        }
        return headers
    }

    static func normalizeUrl(_ raw: String) -> String {
        PlexApiService.normalizeServerUrl(raw)
    }

    // MARK: - Auth

    func loginWithPassword(serverUrl: String, username: String, password: String) async -> (Bool, String) {
        let base = Self.normalizeUrl(serverUrl)
        guard !base.isEmpty, let url = URL(string: "\(base)/login") else {
            return (false, "服务器地址格式无效")
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let payload = ["username": username.trimmingCharacters(in: .whitespacesAndNewlines), "password": password]
        req.httpBody = try? JSONSerialization.data(withJSONObject: payload)

        do {
            let (data, resp) = try await session.data(for: req)
            guard let http = resp as? HTTPURLResponse else { return (false, "无响应") }
            guard (200..<300).contains(http.statusCode),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let user = json["user"] as? [String: Any],
                  let token = user["token"] as? String, !token.isEmpty else {
                return (false, "登录失败 (HTTP \(http.statusCode))，请检查地址与账号密码")
            }
            let serverSettings = json["serverSettings"] as? [String: Any]
            var next = AbsServerConfig(
                serverUrl: base,
                token: token,
                username: user["username"] as? String ?? username,
                userId: user["id"] as? String ?? "",
                serverVersion: serverSettings?["version"] as? String ?? "",
                selectedLibraryId: config.selectedLibraryId,
                selectedLibraryName: config.selectedLibraryName,
                authMode: "password"
            )
            config = next
            let libs = await fetchLibraries()
            if let first = libs.first, next.selectedLibraryId.isEmpty {
                next.selectedLibraryId = first.id
                next.selectedLibraryName = first.name
            }
            config = next
            PreferencesStore.shared.saveCodable(next, forKey: PreferencesStore.Key.absConfig)
            return (true, "连接成功，已发现 \(libs.count) 个有声书库")
        } catch {
            return (false, "无法连接服务器：\(error.localizedDescription)")
        }
    }

    func loginWithToken(serverUrl: String, token: String) async -> (Bool, String) {
        let base = Self.normalizeUrl(serverUrl)
        let cleanToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !base.isEmpty, !cleanToken.isEmpty else {
            return (false, "请填写服务器地址和 API Token")
        }
        var next = AbsServerConfig(
            serverUrl: base,
            token: cleanToken,
            username: "API Token",
            userId: "",
            serverVersion: "",
            selectedLibraryId: "",
            selectedLibraryName: "",
            authMode: "apikey"
        )
        config = next
        let libs = await fetchLibraries()
        if libs.isEmpty {
            config = AbsServerConfig()
            return (false, "Token 校验失败或未找到有声书库")
        }
        next.selectedLibraryId = libs[0].id
        next.selectedLibraryName = libs[0].name
        config = next
        PreferencesStore.shared.saveCodable(next, forKey: PreferencesStore.Key.absConfig)
        return (true, "Token 连接成功，发现 \(libs.count) 个书库")
    }

    func selectLibrary(_ lib: AbsLibrary) {
        var next = config
        next.selectedLibraryId = lib.id
        next.selectedLibraryName = lib.name
        config = next
        PreferencesStore.shared.saveCodable(next, forKey: PreferencesStore.Key.absConfig)
    }

    func logout() {
        config = AbsServerConfig()
        libraries = []
        PreferencesStore.shared.removeCodable(forKey: PreferencesStore.Key.absConfig)
    }

    // MARK: - API Calls

    private func authorizedRequest(path: String, method: String = "GET", body: [String: Any]? = nil) async -> (Int, Data) {
        guard isConfigured, let url = URL(string: "\(config.serverUrl)\(path)") else { return (0, Data()) }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue("Bearer \(config.token)", forHTTPHeaderField: "Authorization")
        if let body = body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        }
        do {
            let (data, resp) = try await session.data(for: req)
            return ((resp as? HTTPURLResponse)?.statusCode ?? 0, data)
        } catch {
            return (0, Data())
        }
    }

    func fetchLibraries() async -> [AbsLibrary] {
        let (code, data) = await authorizedRequest(path: "/api/libraries")
        guard code == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = json["libraries"] as? [[String: Any]] else { return [] }
        let libs: [AbsLibrary] = list.enumerated().compactMap { idx, l in
            guard let id = l["id"] as? String, !id.isEmpty else { return nil }
            return AbsLibrary(
                id: id,
                name: l["name"] as? String ?? "有声书库",
                mediaType: l["mediaType"] as? String ?? "book",
                icon: l["icon"] as? String ?? "audiobookshelf",
                displayOrder: l["displayOrder"] as? Int ?? idx
            )
        }
        libraries = libs
        return libs
    }

    func fetchLibraryItems(libraryId: String? = nil, limit: Int = 60) async -> [AbsBookItem] {
        let libId = (libraryId?.isEmpty == false ? libraryId! : config.selectedLibraryId)
        guard !libId.isEmpty else { return [] }
        let (code, data) = await authorizedRequest(path: "/api/libraries/\(libId)/items?limit=\(limit)&sort=addedAt&desc=1")
        guard code == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = json["results"] as? [[String: Any]] else { return [] }
        return results.compactMap { parseBookItem($0, defaultLibraryId: libId) }
    }

    func searchLibrary(query: String) async -> [AbsBookItem] {
        let libId = config.selectedLibraryId
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !libId.isEmpty, !q.isEmpty,
              let encoded = q.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) else { return [] }
        let (code, data) = await authorizedRequest(path: "/api/libraries/\(libId)/search?q=\(encoded)")
        guard code == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let bookHits = json["book"] as? [[String: Any]] else { return [] }
        return bookHits.compactMap { hit in
            guard let itemObj = hit["libraryItem"] as? [String: Any] else { return nil }
            return parseBookItem(itemObj, defaultLibraryId: libId)
        }
    }

    func fetchBookDetail(itemId: String) async -> AbsBookDetail? {
        let (code, data) = await authorizedRequest(path: "/api/items/\(itemId)?expanded=1&include=progress")
        guard code == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let item = parseBookItem(json, defaultLibraryId: config.selectedLibraryId) else { return nil }
        let media = json["media"] as? [String: Any]
        let rawChapters = media?["chapters"] as? [[String: Any]] ?? []
        let chapters: [AbsChapter] = rawChapters.enumerated().map { idx, c in
            AbsChapter(
                id: c["id"] as? Int ?? idx,
                start: c["start"] as? Double ?? 0,
                end: c["end"] as? Double ?? 0,
                title: c["title"] as? String ?? "第 \(idx + 1) 章"
            )
        }
        let rawTracks = media?["tracks"] as? [[String: Any]] ?? []
        let tracks: [AbsAudioTrack] = rawTracks.enumerated().map { idx, t in
            let meta = t["metadata"] as? [String: Any]
            return AbsAudioTrack(
                index: t["index"] as? Int ?? (idx + 1),
                startOffset: t["startOffset"] as? Double ?? 0,
                duration: t["duration"] as? Double ?? 0,
                title: t["title"] as? String ?? meta?["filename"] as? String ?? "音轨 \(idx + 1)",
                contentUrl: t["contentUrl"] as? String ?? "",
                mimeType: t["mimeType"] as? String ?? "audio/mpeg",
                codec: (t["codec"] as? String ?? "M4A").uppercased(),
                bitRate: t["bitRate"] as? Int ?? 128_000,
                ino: t["ino"] as? String ?? ""
            )
        }
        return AbsBookDetail(item: item, chapters: chapters, audioTracks: tracks, progress: item.progress)
    }

    func openPlaySession(itemId: String) async -> (sessionId: String, tracks: [AbsAudioTrack])? {
        let payload: [String: Any] = [
            "deviceInfo": [
                "deviceId": "yuzhouyinyue-ios",
                "clientName": "YuzhouYinyue iOS",
                "clientVersion": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.0",
                "manufacturer": "Apple",
                "model": "iPhone"
            ],
            "forceDirectPlay": true,
            "forceTranscode": false,
            "supportedMimeTypes": ["audio/flac", "audio/mp4", "audio/mpeg", "audio/aac", "audio/x-m4b"],
            "mediaPlayer": "AVFoundation"
        ]
        let (code, data) = await authorizedRequest(path: "/api/items/\(itemId)/play", method: "POST", body: payload)
        guard code == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let sessionId = json["id"] as? String ?? ""
        let rawTracks = json["audioTracks"] as? [[String: Any]] ?? []
        let tracks: [AbsAudioTrack] = rawTracks.enumerated().map { idx, t in
            AbsAudioTrack(
                index: t["index"] as? Int ?? (idx + 1),
                startOffset: t["startOffset"] as? Double ?? 0,
                duration: t["duration"] as? Double ?? 0,
                title: t["title"] as? String ?? "音轨 \(idx + 1)",
                contentUrl: t["contentUrl"] as? String ?? "",
                mimeType: t["mimeType"] as? String ?? "audio/mp4",
                codec: (t["codec"] as? String ?? "M4A").uppercased(),
                bitRate: t["bitRate"] as? Int ?? 128_000,
                ino: t["ino"] as? String ?? ""
            )
        }
        return (sessionId, tracks)
    }

    func resolveStream(for track: PlexTrack) async -> AbsStreamResult? {
        guard isConfigured else { return nil }
        if let direct = track.absStreamUrl, !direct.isEmpty {
            let full = direct.hasPrefix("http") ? direct : "\(config.serverUrl)\(direct)"
            return AbsStreamResult(url: full, headers: getStreamHeaders(), codec: track.codec, bitrate: track.bitrate, sessionId: track.absSessionId ?? "")
        }
        guard let itemId = track.absItemId, !itemId.isEmpty else { return nil }
        if let session = await openPlaySession(itemId: itemId),
           let target = session.tracks.first(where: { $0.index == track.trackIndex }),
           !target.contentUrl.isEmpty {
            let full = target.contentUrl.hasPrefix("http") ? target.contentUrl : "\(config.serverUrl)\(target.contentUrl)"
            return AbsStreamResult(
                url: full,
                headers: getStreamHeaders(),
                codec: target.codec,
                bitrate: max(64, target.bitRate / 1000),
                sessionId: session.sessionId
            )
        }
        return nil
    }

    func syncProgress(itemId: String, currentTimeSec: Double, durationSec: Double) async {
        guard isConfigured, !itemId.isEmpty, durationSec > 0 else { return }
        let progress = min(1.0, max(0.0, currentTimeSec / durationSec))
        let payload: [String: Any] = [
            "duration": durationSec,
            "progress": progress,
            "currentTime": currentTimeSec,
            "isFinished": progress >= 0.99
        ]
        _ = await authorizedRequest(path: "/api/me/progress/\(itemId)", method: "PATCH", body: payload)
    }

    func toPlexTracks(detail: AbsBookDetail, session: (sessionId: String, tracks: [AbsAudioTrack])?) -> [PlexTrack] {
        let sessionTracks = session?.tracks ?? []
        let audioTracks = sessionTracks.isEmpty ? detail.audioTracks : sessionTracks
        let ordered = audioTracks.sorted {
            $0.startOffset == $1.startOffset ? $0.index < $1.index : $0.startOffset < $1.startOffset
        }
        return ordered.map { t in
            PlexTrack(
                ratingKey: "abs_\(detail.item.id)_\(t.index)",
                title: audioTracks.count <= 1 ? detail.item.title : t.title,
                artistName: detail.item.authorName.isEmpty ? "自建听书" : detail.item.authorName,
                albumName: detail.item.title,
                albumRatingKey: "abs_book_\(detail.item.id)",
                durationMs: Int(t.duration * 1000),
                trackIndex: t.index,
                thumb: detail.item.coverUrl,
                partKey: "",
                codec: t.codec,
                bitrate: max(64, t.bitRate / 1000),
                sourceType: .abs,
                absItemId: detail.item.id,
                absSessionId: session?.sessionId,
                absTrackStartOffsetSec: t.startOffset,
                absBookDurationSec: detail.item.duration,
                absStreamUrl: t.contentUrl
            )
        }
    }

    private func parseBookItem(_ obj: [String: Any], defaultLibraryId: String) -> AbsBookItem? {
        guard let id = obj["id"] as? String, !id.isEmpty else { return nil }
        let media = obj["media"] as? [String: Any]
        let meta = media?["metadata"] as? [String: Any]
        let coverUrl = "\(config.serverUrl)/api/items/\(id)/cover?token=\(config.token)"
        var progress: AbsMediaProgress? = nil
        if let p = obj["userMediaProgress"] as? [String: Any] {
            progress = AbsMediaProgress(
                libraryItemId: id,
                episodeId: p["episodeId"] as? String ?? "",
                duration: p["duration"] as? Double ?? 0,
                progress: p["progress"] as? Double ?? 0,
                currentTime: p["currentTime"] as? Double ?? 0,
                isFinished: p["isFinished"] as? Bool ?? false,
                lastUpdate: p["lastUpdate"] as? Int64 ?? 0
            )
        }
        return AbsBookItem(
            id: id,
            libraryId: obj["libraryId"] as? String ?? defaultLibraryId,
            mediaType: obj["mediaType"] as? String ?? "book",
            title: meta?["title"] as? String ?? "未命名有声书",
            subtitle: meta?["subtitle"] as? String ?? "",
            authorName: meta?["authorName"] as? String ?? "",
            narratorName: meta?["narratorName"] as? String ?? "",
            seriesName: meta?["seriesName"] as? String ?? "",
            description: meta?["description"] as? String ?? "",
            publishedYear: meta?["publishedYear"] as? String ?? "",
            duration: media?["duration"] as? Double ?? 0,
            numChapters: media?["numChapters"] as? Int ?? 0,
            numTracks: media?["numTracks"] as? Int ?? 0,
            coverUrl: coverUrl,
            addedAt: obj["addedAt"] as? Int64 ?? 0,
            progress: progress
        )
    }
}
