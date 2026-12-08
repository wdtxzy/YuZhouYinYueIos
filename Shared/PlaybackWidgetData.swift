import AppIntents
import Foundation

struct PlaybackWidgetData: Codable, Equatable {
    static let group = "group.com.iamorange.yuzhouyinyue"
    static let kind = "YuzhouNowPlaying"
    static let route = URL(string: "yuzhouyinyue://now-playing")!

    var title: String
    var artist: String
    var isPlaying: Bool

    static var fileURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)?
            .appending(path: "widget-playback.json")
    }

    static func read() -> Self? {
        guard let url = fileURL, let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }
}

struct ToggleMusicIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "播放或暂停"

    @MainActor
    func perform() async throws -> some IntentResult {
        #if !YUZHOU_WIDGET
        let player = AudioPlayerEngine.shared
        if player.currentTrack != nil {
            player.togglePlayPause()
        } else if let lastTrack = PlaybackWidgetPublisher.lastPlayableTrack() {
            player.playSingle(lastTrack)
        }
        #endif
        return .result()
    }
}
