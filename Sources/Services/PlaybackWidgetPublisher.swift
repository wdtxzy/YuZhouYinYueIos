import Foundation
import WidgetKit

@MainActor
enum PlaybackWidgetPublisher {
    private static var previous: PlaybackWidgetData?

    static func update(track: PlexTrack, isPlaying: Bool) {
        guard let url = PlaybackWidgetData.fileURL else { return }
        let state = PlaybackWidgetData(title: track.title, artist: track.artistName, isPlaying: isPlaying)
        guard state != previous else { return }
        do {
            try JSONEncoder().encode(state).write(to: url, options: [.atomic])
            if isPlaying {
                PreferencesStore.shared.saveCodable(track, forKey: "widgetLastPlayableTrack")
            }
            previous = state
            WidgetCenter.shared.reloadTimelines(ofKind: PlaybackWidgetData.kind)
        } catch {
            // Playback is independent of shared widget storage.
        }
    }

    static func lastPlayableTrack() -> PlexTrack? {
        PreferencesStore.shared.loadCodable(PlexTrack?.self, forKey: "widgetLastPlayableTrack", defaultValue: nil)
    }
}
