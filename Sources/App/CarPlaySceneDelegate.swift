import CarPlay
import UIKit

@MainActor
final class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate {
    private var libraryTask: Task<Void, Never>?

    func templateApplicationScene(_ scene: CPTemplateApplicationScene, didConnect interfaceController: CPInterfaceController) {
        let root = CPListTemplate(title: "宇宙音乐", sections: [])
        update(root, using: interfaceController)
        interfaceController.setRootTemplate(root, animated: false, completion: nil)
        libraryTask = Task { [weak self, weak root, weak interfaceController] in
            await AppState.shared.bootstrapOnLaunch()
            guard !Task.isCancelled, let root, let interfaceController else { return }
            self?.update(root, using: interfaceController)
        }
    }

    func templateApplicationScene(_ scene: CPTemplateApplicationScene, didDisconnectInterfaceController interfaceController: CPInterfaceController) {
        libraryTask?.cancel()
        libraryTask = nil
    }

    private func update(_ template: CPListTemplate, using controller: CPInterfaceController) {
        let player = AudioPlayerEngine.shared
        var sections: [CPListSection] = []
        let nowPlaying = CPListItem(text: "正在播放", detailText: player.currentTrack?.title)
        nowPlaying.handler = { [weak controller] _, completion in
            controller?.pushTemplate(CPNowPlayingTemplate.shared, animated: true, completion: nil)
            completion()
        }
        sections.append(CPListSection(items: [nowPlaying]))

        let queues = [
            ("离线音乐", OfflineMusicService.shared.downloads.map(\.track)),
            ("收藏", player.favoriteTracks),
            ("Plex 推荐", AppState.shared.recommendedTracks)
        ]
        for (title, tracks) in queues where !tracks.isEmpty {
            let rows = tracks.prefix(15).enumerated().map { index, track in
                let row = CPListItem(text: track.title, detailText: track.artistName)
                row.handler = { [weak controller] _, completion in
                    AudioPlayerEngine.shared.play(tracks: tracks, startIndex: index)
                    controller?.pushTemplate(CPNowPlayingTemplate.shared, animated: true, completion: nil)
                    completion()
                }
                return row
            }
            sections.append(CPListSection(items: rows, header: title, sectionIndexTitle: nil))
        }
        template.updateSections(sections)
    }
}
