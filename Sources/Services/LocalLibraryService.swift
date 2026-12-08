import AVFoundation
import Foundation

/// Native iOS Local Lossless Audio Library Service.
/// Scans `Documents/LocalMusic/` (shared via iOS Files App) and supports importing FLAC/ALAC/M4A/MP3/WAV files.
@MainActor
final class LocalLibraryService: ObservableObject {
    static let shared = LocalLibraryService()

    @Published private(set) var tracks: [PlexTrack] = []
    @Published private(set) var isScanning: Bool = false

    private let fileManager = FileManager.default
    nonisolated private static let supportedExtensions: Set<String> = ["flac", "alac", "m4a", "mp3", "wav", "aiff", "aac", "ogg", "m4b"]
    private var scanRevision = 0

    struct ImportResult {
        var tracks: [PlexTrack]
        var failureCount: Int
        var firstFailure: String?
    }

    var libraryDirectory: URL {
        let docs = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first ?? fileManager.temporaryDirectory
        let dir = docs.appendingPathComponent("LocalMusic", isDirectory: true)
        if !fileManager.fileExists(atPath: dir.path) {
            try? fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    private init() {}

    func scanLibrary() async {
        scanRevision += 1
        let revision = scanRevision
        isScanning = true
        defer {
            if scanRevision == revision { isScanning = false }
        }

        let dir = libraryDirectory
        let urls = (try? fileManager.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        )) ?? []

        let audioFiles = urls.filter { url in
            Self.supportedExtensions.contains(url.pathExtension.lowercased()) &&
                (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
        }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }

        var scanned: [PlexTrack] = []
        for (idx, fileURL) in audioFiles.enumerated() {
            let track = await extractMetadata(from: fileURL, index: idx + 1)
            guard scanRevision == revision, !Task.isCancelled else { return }
            scanned.append(track)
        }
        tracks = scanned.filter { track in
            guard let uri = track.localUri, let url = URL(string: uri) else { return false }
            return fileManager.fileExists(atPath: url.path)
        }
    }

    func importFiles(urls: [URL]) async -> ImportResult {
        let directory = libraryDirectory
        let copies = await Task.detached(priority: .userInitiated) {
            var imported: [URL] = []
            var failures: [String] = []
            for url in urls {
                do {
                    imported.append(try Self.copyIntoLibrary(url, directory: directory))
                } catch {
                    failures.append("\(url.lastPathComponent) · \(error.localizedDescription)")
                }
            }
            return (files: imported, failures: failures)
        }.value
        guard !copies.files.isEmpty else {
            return ImportResult(tracks: [], failureCount: copies.failures.count, firstFailure: copies.failures.first)
        }

        await scanLibrary()
        let byFilename = Dictionary(uniqueKeysWithValues: tracks.map { ($0.ratingKey, $0) })
        var imported: [PlexTrack] = []
        for url in copies.files {
            if let track = byFilename["local_\(url.lastPathComponent)"] {
                imported.append(track)
            } else {
                imported.append(await extractMetadata(from: url, index: 0))
            }
        }
        return ImportResult(tracks: imported, failureCount: copies.failures.count, firstFailure: copies.failures.first)
    }

    nonisolated static func copyIntoLibrary(_ url: URL, directory: URL) throws -> URL {
        let ext = url.pathExtension
        guard url.isFileURL, supportedExtensions.contains(ext.lowercased()) else {
            throw CocoaError(.fileReadUnsupportedScheme, userInfo: [NSLocalizedDescriptionKey: "不支持的音频格式"])
        }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let source = url.standardizedFileURL
        let root = directory.standardizedFileURL.resolvingSymlinksInPath()
        let manager = FileManager.default
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
        let attributes = try source.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard attributes.isRegularFile == true, attributes.isSymbolicLink != true else {
            throw CocoaError(.fileReadUnknown, userInfo: [NSLocalizedDescriptionKey: "请选择音频文件"])
        }
        if source.resolvingSymlinksInPath().deletingLastPathComponent().path == root.path {
            return source
        }

        let staged = root.appendingPathComponent(".import-\(UUID().uuidString)")
        defer { try? manager.removeItem(at: staged) }
        try manager.copyItem(at: source, to: staged)

        let name = source.deletingPathExtension().lastPathComponent
        var number = 1
        while true {
            let basename = number == 1 ? name : "\(name) (\(number))"
            let destination = root.appendingPathComponent(basename).appendingPathExtension(ext)
            do {
                try manager.moveItem(at: staged, to: destination)
                return destination
            } catch let error as CocoaError where error.code == .fileWriteFileExists {
                number += 1
            }
        }
    }

    func deleteTrack(_ track: PlexTrack) {
        if let uri = track.localUri, let url = URL(string: uri) {
            do { try fileManager.removeItem(at: url) }
            catch where fileManager.fileExists(atPath: url.path) { return }
            catch { }
        }
        tracks.removeAll(where: { $0.ratingKey == track.ratingKey })
    }

    private func extractMetadata(from url: URL, index: Int) async -> PlexTrack {
        let asset = AVURLAsset(url: url)
        let fallbackTitle = url.deletingPathExtension().lastPathComponent
        var title = fallbackTitle
        var artist = "本地音乐"
        var album = "本地曲库"
        var durationMs = 0

        if let duration = try? await asset.load(.duration) {
            let sec = CMTimeGetSeconds(duration)
            if sec.isFinite && sec > 0 {
                durationMs = Int(sec * 1000)
            }
        }
        if let metadata = try? await asset.load(.commonMetadata) {
            for item in metadata {
                guard let key = item.commonKey else { continue }
                if key == .commonKeyTitle, let val = try? await item.load(.stringValue), !val.isEmpty {
                    title = val
                } else if key == .commonKeyArtist, let val = try? await item.load(.stringValue), !val.isEmpty {
                    artist = val
                } else if key == .commonKeyAlbumName, let val = try? await item.load(.stringValue), !val.isEmpty {
                    album = val
                }
            }
        }

        let ext = url.pathExtension.uppercased()
        let isLossless = ["FLAC", "ALAC", "WAV", "AIFF"].contains(ext)
        return PlexTrack(
            ratingKey: "local_\(url.lastPathComponent)",
            title: title,
            artistName: artist,
            albumName: album,
            albumRatingKey: "local_album",
            durationMs: durationMs,
            trackIndex: index,
            thumb: "",
            partKey: "",
            codec: ext,
            bitrate: isLossless ? 960 : 320,
            sourceType: .local,
            localUri: url.absoluteString
        )
    }
}
