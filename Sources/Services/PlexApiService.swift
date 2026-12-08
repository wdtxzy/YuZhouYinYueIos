import Foundation

/// Plex Media Server REST API Client for iOS.
/// Supports account + 2FA login, cloud server discovery, concurrent LAN/IPv6/Relay probing,
/// automatic connection self-healing, lossless direct stream URLs, and library browsing/search.
final class PlexApiService {
    static let shared = PlexApiService()

    private var config: PlexServerConfig
    private var lastFailedHealAt: Date = .distantPast
    private let session: URLSession

    private init() {
        self.config = PreferencesStore.shared.loadPlexConfig()
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 12
        cfg.timeoutIntervalForResource = 20
        self.session = URLSession(configuration: cfg)
    }

    // MARK: - Configuration

    static func normalizeServerUrl(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: #"/+$"#, with: "", options: .regularExpression)
        guard !trimmed.isEmpty else { return "" }
        if trimmed.lowercased().hasPrefix("http://") || trimmed.lowercased().hasPrefix("https://") {
            return trimmed
        }
        return "http://\(trimmed)"
    }

    func getConfig() -> PlexServerConfig {
        config
    }

    var isConfigured: Bool {
        config.isConfigured
    }

    func setConfig(_ next: PlexServerConfig, persist: Bool = true) {
        var normalized = next
        normalized.serverUrl = Self.normalizeServerUrl(next.serverUrl)
        normalized.token = next.token.trimmingCharacters(in: .whitespacesAndNewlines)
        normalized.authToken = next.authToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? normalized.token
            : next.authToken.trimmingCharacters(in: .whitespacesAndNewlines)
        if normalized.clientId.isEmpty {
            normalized.clientId = "yuzhouyinyue-ios-default"
        }
        self.config = normalized
        if persist {
            PreferencesStore.shared.savePlexConfig(normalized)
        }
    }

    func clearConfig() {
        self.config = PlexServerConfig()
        PreferencesStore.shared.clearPlexConfig()
    }

    func describeConnectionMode(uri: String? = nil) -> String {
        let target = (uri ?? config.serverUrl).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else { return "未配置" }
        if let matched = config.connections.first(where: { $0.uri == target }) {
            if matched.relay { return "Plex Relay 远程中继" }
            if matched.local { return "局域网直连" }
            if target.contains("[") { return "IPv6 远程直连" }
            return "公网远程直连"
        }
        if target.contains("192.168.") || target.contains("://10.") || target.contains("://172.") {
            return "局域网地址"
        }
        if target.contains(":8443") {
            return "Plex Relay 远程中继"
        }
        return "远程连接"
    }

    // MARK: - Auth & Discovery

    private func defaultHeaders(token: String? = nil) -> [String: String] {
        var headers: [String: String] = [
            "Accept": "application/json",
            "X-Plex-Client-Identifier": config.clientId.isEmpty ? "yuzhouyinyue-ios-default" : config.clientId,
            "X-Plex-Product": "YuzhouYinyue iOS",
            "X-Plex-Version": Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1.0",
            "X-Plex-Platform": "iOS",
            "X-Plex-Device": "iPhone"
        ]
        if let tok = token, !tok.isEmpty {
            headers["X-Plex-Token"] = tok
        } else if !config.token.isEmpty {
            headers["X-Plex-Token"] = config.token
        }
        return headers
    }

    func signInWithCredentials(login: String, password: String, verificationCode: String = "") async throws -> PlexAuthUser {
        guard let url = URL(string: "https://plex.tv/api/v2/users/signin") else {
            throw PlexError.invalidURL
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        for (k, v) in defaultHeaders(token: nil) {
            request.setValue(v, forHTTPHeaderField: k)
        }
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")

        var parts = [
            "login=\(urlEncode(login.trimmingCharacters(in: .whitespacesAndNewlines)))",
            "password=\(urlEncode(password))"
        ]
        let clean2FA = verificationCode.trimmingCharacters(in: .whitespacesAndNewlines)
        if !clean2FA.isEmpty {
            parts.append("verificationCode=\(urlEncode(clean2FA))")
        }
        request.httpBody = parts.joined(separator: "&").data(using: .utf8)

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw PlexError.network("无法连接 plex.tv")
        }
        if http.statusCode == 401 {
            throw PlexError.auth("账号、密码或两步验证码错误")
        }
        guard (200..<300).contains(http.statusCode) else {
            throw PlexError.http(http.statusCode, "登录失败 (HTTP \(http.statusCode))")
        }

        let obj = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        let nested = obj["user"] as? [String: Any]
        let authToken = (obj["authToken"] as? String) ?? (nested?["authToken"] as? String) ?? ""
        guard !authToken.isEmpty else {
            throw PlexError.auth("未获取到有效 Plex Token")
        }
        let username = (obj["username"] as? String) ?? (nested?["username"] as? String) ?? login.trimmingCharacters(in: .whitespacesAndNewlines)
        let email = (obj["email"] as? String) ?? (nested?["email"] as? String) ?? ""
        let thumb = (obj["thumb"] as? String) ?? (nested?["thumb"] as? String) ?? ""
        return PlexAuthUser(authToken: authToken, username: username, email: email, thumb: thumb)
    }

    func fetchDiscoveredServers(authToken: String) async -> [PlexDiscoveredServer] {
        let cleanAuth = authToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanAuth.isEmpty,
              let url = URL(string: "https://plex.tv/api/v2/resources?includeHttps=1&includeRelay=1&includeIPv6=1&X-Plex-Token=\(urlEncode(cleanAuth))") else {
            return []
        }
        var request = URLRequest(url: url)
        for (k, v) in defaultHeaders(token: cleanAuth) {
            request.setValue(v, forHTTPHeaderField: k)
        }
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  let resources = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
                return []
            }
            var servers: [PlexDiscoveredServer] = []
            for (idx, res) in resources.enumerated() {
                let provides = res["provides"] as? String ?? ""
                guard provides.contains("server") else { continue }
                let rawConns = res["connections"] as? [[String: Any]] ?? []
                var connections: [PlexServerConnection] = []
                var seen = Set<String>()

                for c in rawConns {
                    let isLocal = (c["local"] as? Bool) ?? false
                    let isRelay = (c["relay"] as? Bool) ?? false
                    if isLocal, let addr = c["address"] as? String, !addr.isEmpty, !addr.contains(":") {
                        let port = (c["port"] as? Int) ?? 32400
                        let lanHttp = "http://\(addr):\(port)"
                        if !seen.contains(lanHttp) {
                            seen.insert(lanHttp)
                            connections.append(PlexServerConnection(uri: lanHttp, local: true, relay: false))
                        }
                    }
                    if let rawUri = c["uri"] as? String {
                        let cleanUri = Self.normalizeServerUrl(rawUri)
                        if !cleanUri.isEmpty && !seen.contains(cleanUri) {
                            seen.insert(cleanUri)
                            connections.append(PlexServerConnection(uri: cleanUri, local: isLocal, relay: isRelay))
                        }
                    }
                }
                guard !connections.isEmpty else { continue }
                let preferred = connections.first(where: { !$0.local && !$0.relay })?.uri
                    ?? connections.first(where: { $0.local && !$0.relay })?.uri
                    ?? connections[0].uri
                servers.append(PlexDiscoveredServer(
                    name: res["name"] as? String ?? "Plex Media Server",
                    clientIdentifier: res["clientIdentifier"] as? String ?? "\(idx)",
                    accessToken: res["accessToken"] as? String ?? cleanAuth,
                    connections: connections,
                    preferredUri: preferred
                ))
            }
            return servers
        } catch {
            return []
        }
    }

    func probeBestConnection(connections: [PlexServerConnection], token: String) async -> String {
        guard !connections.isEmpty, !token.isEmpty else { return "" }
        let direct = connections.filter { !$0.relay && !$0.uri.isEmpty }
        let relays = connections.filter { $0.relay && !$0.uri.isEmpty }

        if let winner = await raceConnections(direct, token: token, timeoutSec: 3.8) {
            return winner
        }
        if let relayWinner = await raceConnections(relays, token: token, timeoutSec: 6.5) {
            return relayWinner
        }
        return ""
    }

    private func raceConnections(_ candidates: [PlexServerConnection], token: String, timeoutSec: TimeInterval) async -> String? {
        guard !candidates.isEmpty else { return nil }
        return await withTaskGroup(of: String?.self) { group in
            for c in candidates {
                group.addTask {
                    await self.probeSingleUri(c.uri, token: token, timeoutSec: timeoutSec)
                }
            }
            for await result in group {
                if let valid = result, !valid.isEmpty {
                    group.cancelAll()
                    return valid
                }
            }
            return nil
        }
    }

    private func probeSingleUri(_ baseUri: String, token: String, timeoutSec: TimeInterval) async -> String? {
        let clean = Self.normalizeServerUrl(baseUri)
        guard !clean.isEmpty, let url = URL(string: appendTokenQuery("\(clean)/library/sections", token: token)) else {
            return nil
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = timeoutSec
        for (k, v) in defaultHeaders(token: token) {
            request.setValue(v, forHTTPHeaderField: k)
        }
        do {
            let (_, response) = try await session.data(for: request)
            if let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) {
                return clean
            }
        } catch {
            return nil
        }
        return nil
    }

    func reconnectAndHeal(forceCloudRefresh: Bool = false) async -> String {
        if !forceCloudRefresh && !config.connections.isEmpty && !config.token.isEmpty {
            let cachedWinner = await probeBestConnection(connections: config.connections, token: config.token)
            if !cachedWinner.isEmpty {
                var next = config
                next.serverUrl = cachedWinner
                setConfig(next)
                lastFailedHealAt = .distantPast
                return cachedWinner
            }
        }
        let cloudToken = config.authToken.isEmpty ? config.token : config.authToken
        guard !cloudToken.isEmpty else {
            lastFailedHealAt = Date()
            return ""
        }
        let servers = await fetchDiscoveredServers(authToken: cloudToken)
        guard !servers.isEmpty else {
            lastFailedHealAt = Date()
            return ""
        }
        let matched = servers.first(where: { !config.serverClientId.isEmpty && $0.clientIdentifier == config.serverClientId })
            ?? servers.first(where: { !config.serverName.isEmpty && $0.name == config.serverName })
            ?? servers[0]
        let srvToken = matched.accessToken.isEmpty ? cloudToken : matched.accessToken
        let bestUri = await probeBestConnection(connections: matched.connections, token: srvToken)
        if !bestUri.isEmpty {
            var next = config
            next.serverUrl = bestUri
            next.token = srvToken
            next.authToken = cloudToken
            next.serverClientId = matched.clientIdentifier
            if next.serverName.isEmpty { next.serverName = matched.name }
            next.connections = matched.connections
            setConfig(next)
            lastFailedHealAt = .distantPast
            return bestUri
        }
        lastFailedHealAt = Date()
        return ""
    }

    // MARK: - Core JSON Request

    private func requestJson(path: String, allowAutoHeal: Bool = true, method: String = "GET", server: PlexServerConfig? = nil) async throws -> [String: Any] {
        let target = server ?? config
        let canAutoHeal = allowAutoHeal && server == nil && method == "GET"
        guard target.isConfigured else {
            throw PlexError.notConfigured
        }
        let base = Self.normalizeServerUrl(target.serverUrl)
        let fullUrlStr = appendTokenQuery("\(base)\(path)", token: target.token)
        guard let url = URL(string: fullUrlStr) else {
            throw PlexError.invalidURL
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 12
        for (k, v) in defaultHeaders(token: target.token) {
            request.setValue(v, forHTTPHeaderField: k)
        }
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw PlexError.network("无效响应")
            }
            if http.statusCode == 401 {
                if canAutoHeal && !config.authToken.isEmpty {
                    let healed = await reconnectAndHeal(forceCloudRefresh: true)
                    if !healed.isEmpty {
                        return try await requestJson(path: path, allowAutoHeal: false)
                    }
                }
                throw PlexError.auth("Plex 登录凭证已过期 (HTTP 401)，请重新登录")
            }
            guard (200..<300).contains(http.statusCode) else {
                throw PlexError.http(http.statusCode, "Plex 服务器返回异常 (HTTP \(http.statusCode))")
            }
            return (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        } catch {
            if !Task.isCancelled && canAutoHeal && Date().timeIntervalSince(lastFailedHealAt) > 12 {
                let healed = await reconnectAndHeal(forceCloudRefresh: false)
                if !healed.isEmpty {
                    return try await requestJson(path: path, allowAutoHeal: false)
                }
            }
            throw error
        }
    }

    // MARK: - Library Queries

    func fetchMusicSections() async throws -> [PlexLibrarySection] {
        let json = try await requestJson(path: "/library/sections")
        let container = json["MediaContainer"] as? [String: Any]
        let dirs = container?["Directory"] as? [[String: Any]] ?? []
        return dirs.compactMap { d in
            guard (d["type"] as? String) == "artist",
                  let key = d["key"] as? String,
                  let title = d["title"] as? String else { return nil }
            return PlexLibrarySection(key: key, title: title, type: "artist")
        }
    }

    func fetchAlbums(sectionKey: String? = nil, limit: Int = 60) async throws -> [PlexAlbum] {
        let sec = (sectionKey?.isEmpty == false ? sectionKey! : config.selectedSectionKey)
        guard !sec.isEmpty else { return [] }
        let json = try await requestJson(
            path: "/library/sections/\(sec)/all?type=9&sort=addedAt:desc&X-Plex-Container-Start=0&X-Plex-Container-Size=\(limit)"
        )
        let container = json["MediaContainer"] as? [String: Any]
        let items = container?["Metadata"] as? [[String: Any]] ?? []
        return items.map { mapAlbum($0) }
    }

    func fetchRecommendedTracks(sectionKey: String? = nil, limit: Int = 30) async throws -> [PlexTrack] {
        let sec = (sectionKey?.isEmpty == false ? sectionKey! : config.selectedSectionKey)
        guard !sec.isEmpty else { return [] }
        let json = try await requestJson(
            path: "/library/sections/\(sec)/all?type=10&sort=random&X-Plex-Container-Start=0&X-Plex-Container-Size=\(limit)"
        )
        let container = json["MediaContainer"] as? [String: Any]
        let items = container?["Metadata"] as? [[String: Any]] ?? []
        return TrackVersionFilter.filterTracks(items.map { mapTrack($0) })
    }

    func fetchAlbumTracks(albumRatingKey: String) async throws -> [PlexTrack] {
        let json = try await requestJson(path: "/library/metadata/\(albumRatingKey)/children")
        let container = json["MediaContainer"] as? [String: Any]
        let items = container?["Metadata"] as? [[String: Any]] ?? []
        return TrackVersionFilter.filterTracks(items.map { mapTrack($0) })
    }

    func fetchArtistDetail(ratingKey: String) async throws -> PlexArtistDetail {
        guard !ratingKey.isEmpty else { throw PlexError.invalidURL }
        let path = "/library/metadata/\(urlEncode(ratingKey))"
        async let metadata = fetchMetadata(path: path)
        async let albums = fetchMetadata(path: "\(path)/children")
        async let tracks = fetchMetadata(path: "\(path)/allLeaves")
        guard let info = try await metadata.first else { throw PlexError.network("歌手资料为空") }
        let artist = PlexArtist(ratingKey: ratingKey, name: info["title"] as? String ?? "未知歌手",
                                thumb: buildThumbUrl(info["thumb"] as? String ?? ""), summary: info["summary"] as? String ?? "")
        let top = try await tracks.sorted { first, second in
            (first["ratingCount"] as? Int ?? first["viewCount"] as? Int ?? 0) >
                (second["ratingCount"] as? Int ?? second["viewCount"] as? Int ?? 0)
        }.map(mapTrack)
        return PlexArtistDetail(artist: artist, topTracks: Array(TrackVersionFilter.filterTracks(top).prefix(30)),
                                albums: try await albums.map(mapAlbum))
    }

    private func fetchMetadata(path: String) async throws -> [[String: Any]] {
        let json = try await requestJson(path: path)
        return (json["MediaContainer"] as? [String: Any])?["Metadata"] as? [[String: Any]] ?? []
    }

    func findArtist(named name: String) async throws -> String? {
        let json = try await requestJson(path: "/hubs/search?query=\(urlEncode(name))&limit=20")
        let hubs = (json["MediaContainer"] as? [String: Any])?["Hub"] as? [[String: Any]] ?? []
        return hubs.filter { $0["type"] as? String == "artist" }
            .flatMap { $0["Metadata"] as? [[String: Any]] ?? [] }
            .first { ($0["title"] as? String)?.localizedCaseInsensitiveCompare(name) == .orderedSame }?["ratingKey"] as? String
    }

    func fetchPlaylists() async throws -> [PlexPlaylist] {
        try await fetchPlaylists(server: nil)
    }

    private func fetchPlaylists(server: PlexServerConfig?) async throws -> [PlexPlaylist] {
        let json = try await requestJson(path: "/playlists?playlistType=audio", server: server)
        guard let container = json["MediaContainer"] as? [String: Any] else {
            throw PlexError.network("Plex 返回了无效的歌单列表，请重试。")
        }
        guard let items = container["Metadata"] as? [[String: Any]] else {
            if container["Metadata"] == nil, container["size"] as? Int == 0 { return [] }
            throw PlexError.network("Plex 歌单列表格式异常，请重试。")
        }
        let playlists = items.compactMap { m -> PlexPlaylist? in
            guard let key = ratingKey(in: m), !key.isEmpty else { return nil }
            let thumbPath = (m["thumb"] as? String) ?? (m["composite"] as? String) ?? ""
            let smart = (m["smart"] as? Bool) ?? (m["smart"] as? String).flatMap {
                ["1": true, "0": false, "true": true, "false": false][$0.lowercased()]
            }
            return PlexPlaylist(
                ratingKey: key,
                title: m["title"] as? String ?? "未命名歌单",
                leafCount: m["leafCount"] as? Int ?? 0,
                durationMs: m["duration"] as? Int ?? 0,
                thumb: buildThumbUrl(thumbPath),
                isSmart: smart
            )
        }
        guard items.isEmpty || !playlists.isEmpty else {
            throw PlexError.network("Plex 歌单缺少有效编号，请重试。")
        }
        return playlists
    }

    func fetchPlaylistTracks(playlistRatingKey: String) async throws -> [PlexTrack] {
        guard !playlistRatingKey.isEmpty else { throw PlexError.invalidURL }
        let page = try await fetchPlaylistItems(path: "/playlists/\(urlEncode(playlistRatingKey))/items")
        return TrackVersionFilter.filterTracks(page.items.map(mapTrack))
    }

    private func fetchPlaylistItems(path: String, server: PlexServerConfig? = nil) async throws -> (items: [[String: Any]], totalSize: Int?, offset: Int?) {
        let json: [String: Any]
        do {
            // Fail this screen promptly so a slow playlist read does not wait for server discovery and probing.
            json = try await requestJson(path: path, allowAutoHeal: false, server: server)
        } catch let error as URLError where error.code == .timedOut {
            throw PlexError.network("Plex 加载歌单超时，请重试。")
        }
        try Task.checkCancellation()
        guard let container = json["MediaContainer"] as? [String: Any] else {
            throw PlexError.network("Plex 返回了无效的歌单数据，请重试。")
        }
        let totalSize = container["totalSize"] as? Int
        let offset = container["offset"] as? Int
        if let items = container["Metadata"] as? [[String: Any]] {
            return (items, totalSize, offset)
        }
        if container["size"] as? Int == 0 { return ([], totalSize, offset) }
        throw PlexError.network("Plex 返回的歌单曲目格式异常，请重试。")
    }

    func addToFavoritesPlaylist(_ track: PlexTrack, server: PlexServerConfig) async throws {
        let playlists = try await fetchPlaylists(server: server)
        let matches = playlists.filter { $0.title == "喜欢" && $0.isSmart == false }
        guard let playlist = matches.first else {
            throw PlexError.network("当前 Plex 账号下没有找到手动音乐歌单「喜欢」。")
        }
        guard matches.count == 1 else {
            throw PlexError.network("Plex 中有多张手动歌单叫「喜欢」，请保留一个同名歌单后重试。")
        }

        let metadataPath = "/library/metadata/\(urlEncode(track.id))"
        let json = try await requestJson(path: metadataPath, server: server)
        let metadata = (json["MediaContainer"] as? [String: Any])?["Metadata"] as? [[String: Any]] ?? []
        guard let item = metadata.first, ratingKey(in: item) == track.id,
              item["type"] as? String == "track",
              (item["Media"] as? [[String: Any]] ?? []).contains(where: { media in
                  (media["Part"] as? [[String: Any]] ?? []).contains { $0["key"] as? String == track.partKey }
              }) else {
            throw PlexError.network("这首歌与当前 Plex 曲库中的曲目不匹配。")
        }

        let path = "/playlists/\(urlEncode(playlist.id))/items"
        if try await playlistContainsTrack(track.id, path: path, server: server) { return }

        let identity = try await requestJson(path: "/identity", server: server)
        guard let serverID = (identity["MediaContainer"] as? [String: Any])?["machineIdentifier"] as? String,
              !serverID.isEmpty else {
            throw PlexError.network("未能识别 Plex 服务器，请重试。")
        }
        guard config.token == server.token, config.serverUrl == server.serverUrl else {
            throw PlexError.network("Plex 连接已更改，请重试。")
        }
        let uri = "server://\(serverID)/com.plexapp.plugins.library\(metadataPath)"
        _ = try await requestJson(path: "\(path)?uri=\(urlEncode(uri))", method: "PUT", server: server)
    }

    private func playlistContainsTrack(_ key: String, path: String, server: PlexServerConfig) async throws -> Bool {
        var offset = 0
        var totalSize: Int?
        while true {
            let pagePath = offset == 0 ? path : "\(path)?X-Plex-Container-Start=\(offset)&X-Plex-Container-Size=200"
            let page = try await fetchPlaylistItems(path: pagePath, server: server)
            if let actualOffset = page.offset, actualOffset != offset {
                throw PlexError.network("Plex 返回的歌单分页位置异常，请重试。")
            }
            if page.items.contains(where: { ratingKey(in: $0) == key }) { return true }
            totalSize = page.totalSize ?? totalSize
            guard let totalSize, offset + page.items.count < totalSize else { return false }
            guard !page.items.isEmpty else {
                throw PlexError.network("Plex 歌单曲目列表不完整，请重试。")
            }
            offset += page.items.count
        }
    }

    private func ratingKey(in item: [String: Any]) -> String? {
        (item["ratingKey"] as? String) ?? (item["ratingKey"] as? Int).map { String($0) }
    }

    func searchAll(query: String) async throws -> PlexSearchResult {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, isConfigured else {
            return PlexSearchResult(tracks: [], albums: [])
        }
        let json = try await requestJson(path: "/hubs/search?query=\(urlEncode(trimmed))&limit=30")
        let container = json["MediaContainer"] as? [String: Any]
        let hubs = container?["Hub"] as? [[String: Any]] ?? []
        var tracks: [PlexTrack] = []
        var albums: [PlexAlbum] = []
        var seenTracks = Set<String>()
        var seenAlbums = Set<String>()

        for hub in hubs {
            let type = hub["type"] as? String ?? ""
            let meta = hub["Metadata"] as? [[String: Any]] ?? []
            if type == "track" {
                for m in meta {
                    let mapped = mapTrack(m)
                    if !mapped.ratingKey.isEmpty && !seenTracks.contains(mapped.ratingKey) {
                        seenTracks.insert(mapped.ratingKey)
                        tracks.append(mapped)
                    }
                }
            } else if type == "album" {
                for m in meta {
                    let mapped = mapAlbum(m)
                    if !mapped.ratingKey.isEmpty && !seenAlbums.contains(mapped.ratingKey) {
                        seenAlbums.insert(mapped.ratingKey)
                        albums.append(mapped)
                    }
                }
            }
        }
        return PlexSearchResult(
            tracks: TrackVersionFilter.filterTracks(tracks, query: trimmed),
            albums: albums
        )
    }

    // MARK: - URLs & Mapping

    func buildThumbUrl(_ path: String) -> String {
        guard !path.isEmpty else { return "" }
        if path.hasPrefix("http://") || path.hasPrefix("https://") {
            return path
        }
        let base = Self.normalizeServerUrl(config.serverUrl)
        guard !base.isEmpty else { return "" }
        return appendTokenQuery("\(base)\(path)", token: config.token)
    }

    func buildStreamUrl(for track: PlexTrack) -> URL? {
        guard !track.partKey.isEmpty, isConfigured else { return nil }
        let base = Self.normalizeServerUrl(config.serverUrl)
        let full = appendTokenQuery("\(base)\(track.partKey)", token: config.token)
        return URL(string: full)
    }

    func fetchEmbeddedLyric(ratingKey: String) async -> String {
        guard isConfigured, !ratingKey.isEmpty else { return "" }
        do {
            let json = try await requestJson(path: "/library/metadata/\(ratingKey)")
            let container = json["MediaContainer"] as? [String: Any]
            let meta = (container?["Metadata"] as? [[String: Any]])?.first
            let media = (meta?["Media"] as? [[String: Any]])?.first
            let part = (media?["Part"] as? [[String: Any]])?.first
            let streams = part?["Stream"] as? [[String: Any]] ?? []
            if let lyricStream = streams.first(where: { ($0["streamType"] as? Int) == 4 }),
               let key = lyricStream["key"] as? String, !key.isEmpty {
                let base = Self.normalizeServerUrl(config.serverUrl)
                let urlStr = appendTokenQuery("\(base)\(key)", token: config.token)
                if let url = URL(string: urlStr) {
                    let (data, _) = try await session.data(from: url)
                    return String(data: data, encoding: .utf8) ?? ""
                }
            }
        } catch {
            return ""
        }
        return ""
    }

    func reportTimeline(track: PlexTrack, state: String, timeMs: Int, durationMs: Int) {
        guard isConfigured, track.sourceType == .plex || !track.partKey.isEmpty else { return }
        let path = "/:/timeline?ratingKey=\(track.ratingKey)&key=/library/metadata/\(track.ratingKey)&state=\(state)&time=\(timeMs)&duration=\(durationMs)"
        let base = Self.normalizeServerUrl(config.serverUrl)
        guard let url = URL(string: appendTokenQuery("\(base)\(path)", token: config.token)) else { return }
        var req = URLRequest(url: url)
        for (k, v) in defaultHeaders() {
            req.setValue(v, forHTTPHeaderField: k)
        }
        session.dataTask(with: req).resume()
    }

    private func mapAlbum(_ m: [String: Any]) -> PlexAlbum {
        PlexAlbum(
            ratingKey: m["ratingKey"] as? String ?? "",
            title: m["title"] as? String ?? "Unknown Album",
            artistName: m["parentTitle"] as? String ?? "Unknown Artist",
            year: m["year"] as? Int ?? 0,
            thumb: buildThumbUrl(m["thumb"] as? String ?? ""),
            leafCount: m["leafCount"] as? Int ?? 0,
            artistRatingKey: m["parentRatingKey"] as? String
        )
    }

    private func mapTrack(_ m: [String: Any]) -> PlexTrack {
        let media = (m["Media"] as? [[String: Any]])?.first
        let part = (media?["Part"] as? [[String: Any]])?.first
        let thumbPath = (m["thumb"] as? String)
            ?? (m["parentThumb"] as? String)
            ?? (m["grandparentThumb"] as? String)
            ?? ""
        return PlexTrack(
            ratingKey: ratingKey(in: m) ?? UUID().uuidString,
            title: m["title"] as? String ?? "Unknown Track",
            artistName: m["grandparentTitle"] as? String ?? m["parentTitle"] as? String ?? "Unknown Artist",
            albumName: m["parentTitle"] as? String ?? "",
            albumRatingKey: m["parentRatingKey"] as? String ?? "",
            durationMs: m["duration"] as? Int ?? 0,
            trackIndex: m["index"] as? Int ?? 0,
            thumb: buildThumbUrl(thumbPath),
            partKey: part?["key"] as? String ?? "",
            codec: (media?["audioCodec"] as? String ?? "").uppercased(),
            bitrate: media?["bitrate"] as? Int ?? 0,
            sourceType: .plex,
            artistRatingKey: m["grandparentRatingKey"] as? String
        )
    }

    private func appendTokenQuery(_ url: String, token: String) -> String {
        guard !token.isEmpty, !url.contains("X-Plex-Token=") else { return url }
        let sep = url.contains("?") ? "&" : "?"
        return "\(url)\(sep)X-Plex-Token=\(urlEncode(token))"
    }

    private func urlEncode(_ str: String) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?/#")
        return str.addingPercentEncoding(withAllowedCharacters: allowed) ?? str
    }
}

enum PlexError: LocalizedError {
    case notConfigured
    case invalidURL
    case auth(String)
    case http(Int, String)
    case network(String)

    var errorDescription: String? {
        switch self {
        case .notConfigured: return "尚未配置 Plex 服务器"
        case .invalidURL: return "服务器地址格式无效"
        case .auth(let msg), .http(_, let msg), .network(let msg): return msg
        }
    }
}
