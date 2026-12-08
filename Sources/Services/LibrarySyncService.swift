import CloudKit
import CryptoKit
import Foundation

@MainActor
final class LibrarySyncService {
    enum Backend {
        case webDAV(url: URL, username: String, password: String)
        case cloudKit

        var stateKey: String {
            switch self {
            case let .webDAV(url, username, _):
                let digest = SHA256.hash(data: Data("\(url.absoluteString)|\(username)".utf8))
                return "sync-webdav-" + digest.map { String(format: "%02x", $0) }.joined()
            case .cloudKit:
                return "sync-cloudkit-v1"
            }
        }
    }

    static let shared = LibrarySyncService()
    private let store = PreferencesStore.shared
    private var running = false

    private init() {}

    func synchronize(using backend: Backend) async throws {
        guard !running else { throw SyncError.busy }
        running = true
        defer { running = false }
        AudioPlayerEngine.shared.persistAudiobookProgress()

        let snapshot: MusicSyncSnapshot
        let initial: MusicSyncSnapshot
        let stateKey: String
        switch backend {
        case let .webDAV(url, user, password):
            stateKey = backend.stateKey
            let dav = try WebDAVSnapshot(url: url, user: user, password: password)
            let remote = try await dav.read()
            initial = capture()
            snapshot = try merged(initial, incoming: remote.data, stateKey: stateKey)
            try await dav.write(try encoded(snapshot), etag: remote.etag)
        case .cloudKit:
            let container = CKContainer(identifier: "iCloud.com.iamorange.yuzhouyinyue")
            guard try await container.accountStatus() == .available else { throw SyncError.iCloudUnavailable }
            let owner = try await container.userRecordID()
            let digest = SHA256.hash(data: Data(owner.recordName.utf8))
            stateKey = backend.stateKey + "-" + digest.map { String(format: "%02x", $0) }.joined()
            let database = container.privateCloudDatabase
            let id = CKRecord.ID(recordName: "music-library-v1")
            let record: CKRecord
            let cloudData: Data?
            do {
                let existing = try await database.record(for: id)
                guard let asset = existing["snapshot"] as? CKAsset, let url = asset.fileURL else {
                    throw SyncError.invalidSnapshot
                }
                cloudData = try Data(contentsOf: url)
                record = existing
            } catch let error as CKError where error.code == .unknownItem {
                cloudData = nil
                record = CKRecord(recordType: "MusicLibrarySnapshot", recordID: id)
            }
            initial = capture()
            snapshot = try merged(initial, incoming: cloudData, stateKey: stateKey)
            let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".json")
            defer { try? FileManager.default.removeItem(at: file) }
            try encoded(snapshot).write(to: file)
            record["snapshot"] = CKAsset(fileURL: file)
            _ = try await database.save(record)
        }
        apply(capture().merging(remote: snapshot, base: initial))
        store.saveCodable(snapshot, forKey: stateKey)
    }

    private func merged(_ local: MusicSyncSnapshot, incoming data: Data?, stateKey: String) throws -> MusicSyncSnapshot {
        guard let data else { return local }
        guard data.count <= 8_000_000,
              let remote = try? JSONDecoder().decode(MusicSyncSnapshot.self, from: data),
              remote.version == local.version else { throw SyncError.invalidSnapshot }
        let base = store.loadCodable(MusicSyncSnapshot?.self, forKey: stateKey, defaultValue: nil)
        return local.merging(remote: remote, base: base)
    }

    private func encoded(_ snapshot: MusicSyncSnapshot) throws -> Data {
        let data = try JSONEncoder().encode(snapshot)
        guard data.count <= 8_000_000 else { throw SyncError.invalidSnapshot }
        return data
    }

    private func capture() -> MusicSyncSnapshot {
        let player = AudioPlayerEngine.shared
        return MusicSyncSnapshot(
            preferences: .init(sourcePriority: LxSourceService.shared.sourcePriority,
                               filterLive: store.bool(forKey: PreferencesStore.Key.filterLive, defaultValue: true),
                               filterCover: store.bool(forKey: PreferencesStore.Key.filterCover),
                               filterKeywords: store.loadCustomFilterKeywords(),
                               playbackRate: Double(player.playbackRate)),
            favorites: player.favoriteTracks.compactMap(safeTrack),
            playlists: player.localPlaylists.map { list in
                var copy = list
                copy.tracks = list.tracks.compactMap(safeTrack)
                copy.sourceUrl = canonicalSource(list.sourceUrl)
                return copy
            },
            bookshelf: BilibiliService.shared.bookshelf,
            bookProgress: BilibiliService.shared.progressList
        )
    }

    private func safeTrack(_ track: PlexTrack) -> PlexTrack? {
        guard track.sourceType != .local, track.localUri == nil, !track.isAudiobook else { return nil }
        var copy = track
        if !track.isLxTrack {
            copy.thumb = ""
            copy.partKey = track.partKey.components(separatedBy: "?").first ?? ""
        }
        copy.absStreamUrl = nil
        copy.absSessionId = nil
        return copy
    }

    private func apply(_ snapshot: MusicSyncSnapshot) {
        let preferences = snapshot.preferences
        store.setBool(preferences.filterLive, forKey: PreferencesStore.Key.filterLive)
        store.setBool(preferences.filterCover, forKey: PreferencesStore.Key.filterCover)
        store.saveCustomFilterKeywords(preferences.filterKeywords)
        LxSourceService.shared.sourcePriority = preferences.sourcePriority
        AudioPlayerEngine.shared.setPlaybackRate(Float(preferences.playbackRate))
        AudioPlayerEngine.shared.applySyncedLibrary(favorites: snapshot.favorites.compactMap(safeTrack), playlists: snapshot.playlists.map { list in
            var safe = list
            safe.tracks = list.tracks.compactMap(safeTrack)
            safe.sourceUrl = canonicalSource(list.sourceUrl)
            return safe
        })
        BilibiliService.shared.applySyncedBooks(bookshelf: snapshot.bookshelf, progress: snapshot.bookProgress)
    }

    private func canonicalSource(_ source: String?) -> String? {
        guard let (provider, id) = OnlinePlaylistProvider.source(for: source) else { return nil }
        return provider.link(for: id)
    }

    private enum SyncError: LocalizedError {
        case busy, invalidSnapshot, iCloudUnavailable

        var errorDescription: String? {
            switch self {
            case .busy: return "同步正在进行"
            case .invalidSnapshot: return "同步文件过大或格式不兼容"
            case .iCloudUnavailable: return "iCloud 不可用，请检查登录状态和应用签名"
            }
        }
    }
}

private struct WebDAVSnapshot {
    let url: URL
    let authorization: String?
    private let session = URLSession(configuration: .ephemeral)

    init(url: URL, user: String, password: String) throws {
        guard url.scheme?.lowercased() == "https", url.host != nil, url.user == nil,
              url.password == nil, url.query == nil, url.fragment == nil,
              url.pathExtension.lowercased() == "json", !user.contains(":") else { throw WebDAVError.invalidURL }
        self.url = url
        authorization = user.isEmpty ? nil : "Basic " + Data("\(user):\(password)".utf8).base64EncodedString()
    }

    func read() async throws -> (data: Data?, etag: String?) {
        let (data, response) = try await session.data(for: request(method: "GET"), delegate: NoWebDAVRedirect.shared)
        guard let http = response as? HTTPURLResponse else { throw WebDAVError.http(0) }
        if http.statusCode == 404 { return (nil, nil) }
        guard http.statusCode == 200 else { throw WebDAVError.http(http.statusCode) }
        guard let etag = http.value(forHTTPHeaderField: "ETag"), etag.hasPrefix("\""), etag.hasSuffix("\"") else {
            throw WebDAVError.missingETag
        }
        return (data, etag)
    }

    func write(_ data: Data, etag: String?) async throws {
        var req = request(method: "PUT")
        req.httpBody = data
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let etag {
            req.setValue(etag, forHTTPHeaderField: "If-Match")
        } else {
            req.setValue("*", forHTTPHeaderField: "If-None-Match")
        }
        let (_, response) = try await session.data(for: req, delegate: NoWebDAVRedirect.shared)
        guard let http = response as? HTTPURLResponse, [200, 201, 204].contains(http.statusCode) else {
            throw WebDAVError.http((response as? HTTPURLResponse)?.statusCode ?? 0)
        }
    }

    private func request(method: String) -> URLRequest {
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        req.httpMethod = method
        req.setValue(authorization, forHTTPHeaderField: "Authorization")
        return req
    }

    private enum WebDAVError: LocalizedError {
        case invalidURL, missingETag, http(Int)

        var errorDescription: String? {
            switch self {
            case .invalidURL: return "请输入完整的 HTTPS WebDAV JSON 文件地址"
            case .missingETag: return "服务器未提供可用的 ETag，无法安全更新现有同步文件"
            case .http(412): return "另一台设备刚更新同步文件，请重试"
            case .http(let status): return "WebDAV 请求失败（HTTP \(status)）"
            }
        }
    }
}

private final class NoWebDAVRedirect: NSObject, URLSessionTaskDelegate {
    static let shared = NoWebDAVRedirect()

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
