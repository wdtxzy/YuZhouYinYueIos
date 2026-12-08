import Foundation
import Combine
import CryptoKit

struct OfflineTrack: Codable, Identifiable {
    var id: String { track.id }
    let track: PlexTrack
    let filename: String
    let byteCount: Int64
}

@MainActor
final class OfflineMusicService: ObservableObject {
    static let shared = OfflineMusicService()
    @Published private(set) var downloads: [OfflineTrack] = []
    @Published private(set) var activeIDs: Set<String> = []

    private let files = FileManager.default
    private lazy var playbackSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 90
        return URLSession(configuration: config)
    }()

    private var directory: URL {
        files.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "OfflineMusic", directoryHint: .isDirectory)
    }

    private var manifest: URL { directory.appending(path: "index.json") }

    private var playbackCacheDirectory: URL {
        files.temporaryDirectory.appending(path: "YuzhouPlexPlayback", directoryHint: .isDirectory)
    }

    private init() {
        try? files.removeItem(at: playbackCacheDirectory)
        guard let data = try? Data(contentsOf: manifest),
              let saved = try? JSONDecoder().decode([OfflineTrack].self, from: data) else { return }
        downloads = saved.filter { files.fileExists(atPath: directory.appending(path: $0.filename).path) }
    }

    func fileURL(for track: PlexTrack) -> URL? {
        let id = track.sourceType == .local ? track.id : downloadID(for: track)
        guard let entry = downloads.first(where: { $0.id == id }) else { return nil }
        let url = directory.appending(path: entry.filename)
        return files.fileExists(atPath: url.path) ? url : nil
    }

    func cacheForPlayback(from remoteURL: URL) async throws -> URL {
        let (temporary, response) = try await playbackSession.download(from: remoteURL)
        defer { try? files.removeItem(at: temporary) }
        try Task.checkCancellation()
        _ = try validatedAudioSize(at: temporary, response: response)
        try files.createDirectory(at: playbackCacheDirectory, withIntermediateDirectories: true)
        let target = playbackCacheDirectory.appending(path: UUID().uuidString)
            .appendingPathExtension(remoteURL.pathExtension)
        try files.moveItem(at: temporary, to: target)
        return target
    }

    func download(_ track: PlexTrack) async throws {
        let identifier = downloadID(for: track)
        guard !isDownloaded(track), !activeIDs.contains(track.id) else { return }
        guard !track.isAudiobook, !track.isLxTrack,
              let remoteURL = PlexApiService.shared.buildStreamUrl(for: track) else {
            throw OfflineError.unavailable
        }
        activeIDs.insert(track.id)
        defer { activeIDs.remove(track.id) }

        var folder = directory
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        var resource = URLResourceValues()
        resource.isExcludedFromBackup = true
        try folder.setResourceValues(resource)

        let expectedServer = PlexApiService.shared.getConfig().serverUrl
        let (temporary, response) = try await URLSession.shared.download(from: remoteURL)
        defer { try? files.removeItem(at: temporary) }
        guard expectedServer == PlexApiService.shared.getConfig().serverUrl else {
            throw OfflineError.invalidResponse
        }
        let size = try validatedAudioSize(at: temporary, response: response)
        let filename = UUID().uuidString + "." + (remoteURL.pathExtension.isEmpty ? "audio" : remoteURL.pathExtension)
        let target = folder.appending(path: filename)
        try files.moveItem(at: temporary, to: target)
        do {
            var offlineTrack = track
            offlineTrack.ratingKey = identifier
            offlineTrack.sourceType = .local
            offlineTrack.localUri = nil
            offlineTrack.thumb = ""
            offlineTrack.partKey = ""
            offlineTrack.artistRatingKey = nil
            try save([OfflineTrack(track: offlineTrack, filename: filename, byteCount: Int64(size))] +
                     downloads.filter { $0.id != offlineTrack.id })
        } catch {
            try? files.removeItem(at: target)
            throw error
        }
    }

    func isDownloaded(_ track: PlexTrack) -> Bool {
        downloads.contains { $0.id == downloadID(for: track) && files.fileExists(atPath: directory.appending(path: $0.filename).path) }
    }

    private func downloadID(for track: PlexTrack) -> String {
        let config = PlexApiService.shared.getConfig()
        let server = config.serverClientId.isEmpty ? config.serverUrl : config.serverClientId
        let digest = SHA256.hash(data: Data("\(server)/\(track.id)".utf8))
        return "offline_" + digest.map { String(format: "%02x", $0) }.joined()
    }

    func remove(_ entry: OfflineTrack) throws {
        let path = directory.appending(path: entry.filename)
        if files.fileExists(atPath: path.path) {
            try files.removeItem(at: path)
        }
        let remaining = downloads.filter { $0.id != entry.id }
        downloads = remaining
        try save(remaining)
    }

    private func save(_ values: [OfflineTrack]) throws {
        try JSONEncoder().encode(values).write(to: manifest, options: [.atomic])
        downloads = values
    }

    private func validatedAudioSize(at url: URL, response: URLResponse) throws -> Int {
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 0 else {
            throw OfflineError.invalidResponse
        }
        if let mime = response.mimeType,
           mime.hasPrefix("text/") || mime.contains("json") || mime.contains("xml") || mime.contains("mpegurl") {
            throw OfflineError.invalidResponse
        }
        return size
    }

    private enum OfflineError: LocalizedError {
        case unavailable, invalidResponse

        var errorDescription: String? {
            switch self {
            case .unavailable: return "当前曲目没有可下载的 Plex 音轨"
            case .invalidResponse: return "服务器未返回有效的音频文件"
            }
        }
    }
}
