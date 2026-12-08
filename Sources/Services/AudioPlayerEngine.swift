import AVFoundation
import Combine
import Foundation
import MediaPlayer
import UIKit

/// Native iOS AVFoundation Lossless Audio Engine.
/// Supports Plex direct streams (FLAC/ALAC/WAV/MP3), Bilibili DASH audio with HTTP headers,
/// Audiobookshelf direct streams with Bearer auth, LX JavaScriptCore resolved streams,
/// local Files App audio, background audio session, Lock Screen / Dynamic Island Now Playing,
/// playback speed, sleep timer, Bilibili continuous book expansion, and synced lyrics.
@MainActor
final class AudioPlayerEngine: ObservableObject {
    static let shared = AudioPlayerEngine()

    @Published private(set) var currentTrack: PlexTrack?
    @Published private(set) var queue: [PlexTrack] = []
    @Published private(set) var currentIndex: Int = -1
    @Published private(set) var playState: PlayState = .idle
    @Published private(set) var isBuffering = false
    @Published private(set) var currentTimeMs: Int = 0
    @Published private(set) var durationMs: Int = 0
    @Published private(set) var playbackMode: PlaybackMode = .listLoop
    @Published var playbackRate: Float = 1.0
    @Published private(set) var sleepTimerRemainingSec: Int = 0
    @Published private(set) var statusMessage: String = ""
    @Published private(set) var favoriteKeys: Set<String> = []
    @Published private(set) var favoriteTracks: [PlexTrack] = []
    @Published private(set) var syncingPlexFavorites: Set<String> = []
    @Published private(set) var localPlaylists: [LocalPlaylist] = []

    private var player: AVPlayer?
    private var itemStatusObserver: NSKeyValueObservation?
    private var timeControlObserver: NSKeyValueObservation?
    private var failureObserver: NSObjectProtocol?
    private var timeObserverToken: Any?
    private var endObserver: NSObjectProtocol?
    private var interruptionObserver: NSObjectProtocol?
    private var routeChangeObserver: NSObjectProtocol?
    private var sleepTimer: Timer?
    private var loadTask: Task<Void, Never>?
    private var temporaryPlaybackFile: URL?
    private var usesPlexLocalFile = false
    private var initialPositionMs = 0
    private var echoRecordID: UUID?
    private var plexPlaybackTrack: PlexTrack?
    private var lastArtworkUrl: String = ""
    private var cachedArtworkImage: UIImage?
    private var shuffleOrder = ShufflePlaybackOrder()

    private init() {
        let store = PreferencesStore.shared
        let savedFavs = store.loadCodable([PlexTrack].self, forKey: PreferencesStore.Key.favoriteTracks, defaultValue: [])
        self.favoriteTracks = savedFavs
        self.favoriteKeys = Set(savedFavs.map { $0.ratingKey })
        self.localPlaylists = store.loadCodable([LocalPlaylist].self, forKey: PreferencesStore.Key.localPlaylists, defaultValue: [])
        let savedRate = Float(store.double(forKey: PreferencesStore.Key.playbackRate, defaultValue: 1.0))
        self.playbackRate = max(0.5, min(2.5, savedRate))

        configureAudioSession()
        setupRemoteCommands()
        observeAudioNotifications()
    }

    var isPlaying: Bool {
        playState == .playing
    }

    private var canShuffle: Bool {
        queue.count > 1 && !queue.contains(where: \.isAudiobook)
    }

    var playbackQueueIndices: [Int] {
        playbackMode == .shuffle ? shuffleOrder.indices : Array(queue.indices)
    }

    var progressFraction: Double {
        guard durationMs > 0 else { return 0 }
        return min(1.0, max(0.0, Double(currentTimeMs) / Double(durationMs)))
    }

    // MARK: - Audio Session & Remote Control

    private func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .default, options: [])
            try session.setActive(true)
        } catch {
            statusMessage = "音频会话初始化失败：\(error.localizedDescription)"
        }
    }

    private func observeAudioNotifications() {
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let userInfo = note.userInfo,
                  let typeVal = userInfo[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: typeVal) else { return }
            Task { @MainActor [weak self] in
                guard let self else { return }
                if type == .began {
                    self.pause()
                } else if type == .ended,
                          let optVal = userInfo[AVAudioSessionInterruptionOptionKey] as? UInt,
                          AVAudioSession.InterruptionOptions(rawValue: optVal).contains(.shouldResume) {
                    self.resume()
                }
            }
        }

        routeChangeObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let userInfo = note.userInfo,
                  let reasonVal = userInfo[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  let reason = AVAudioSession.RouteChangeReason(rawValue: reasonVal),
                  reason == .oldDeviceUnavailable else { return }
            Task { @MainActor [weak self] in
                self?.pause()
            }
        }
    }

    private func setupRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.isEnabled = true
        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.resume() }
            return .success
        }
        center.pauseCommand.isEnabled = true
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.pause() }
            return .success
        }
        center.togglePlayPauseCommand.isEnabled = true
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.togglePlayPause() }
            return .success
        }
        center.nextTrackCommand.isEnabled = true
        center.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.nextTrack() }
            return .success
        }
        center.previousTrackCommand.isEnabled = true
        center.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.previousTrack() }
            return .success
        }
        center.changePlaybackPositionCommand.isEnabled = true
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            if let posEvent = event as? MPChangePlaybackPositionCommandEvent {
                Task { @MainActor in self?.seek(toMs: Int(posEvent.positionTime * 1000)) }
            }
            return .success
        }
    }

    // MARK: - Playback Controls

    func play(tracks: [PlexTrack], startIndex: Int = 0, startPositionMs: Int = 0, mode: PlaybackMode? = nil) {
        guard !tracks.isEmpty else { return }
        let safeIdx = max(0, min(tracks.count - 1, startIndex))
        persistAudiobookProgress()
        queue = tracks
        currentIndex = safeIdx
        setPlaybackMode(mode ?? playbackMode)
        loadCurrentTrack(startPositionMs: startPositionMs)
    }

    func playShuffled(tracks: [PlexTrack]) {
        guard !tracks.contains(where: \.isAudiobook), let index = tracks.indices.randomElement() else { return }
        play(tracks: tracks, startIndex: index, mode: .shuffle)
    }

    func cyclePlaybackMode() {
        setPlaybackMode(playbackMode.next(canShuffle: canShuffle))
    }

    private func setPlaybackMode(_ mode: PlaybackMode) {
        if mode == .shuffle && canShuffle {
            shuffleOrder.reset(count: queue.count, startingAt: currentIndex)
            playbackMode = .shuffle
        } else {
            playbackMode = mode == .shuffle ? .listLoop : mode
        }
    }

    func playSingle(_ track: PlexTrack) {
        play(tracks: [track], startIndex: 0)
    }

    func enqueueNext(_ track: PlexTrack) {
        if queue.isEmpty {
            playSingle(track)
            return
        }
        let insertIdx = min(queue.count, max(0, currentIndex + 1))
        if playbackMode == .shuffle {
            if track.isAudiobook { setPlaybackMode(.listLoop) }
            else { shuffleOrder.insertNext(at: insertIdx, after: currentIndex) }
        }
        queue.insert(track, at: insertIdx)
    }

    func togglePlayPause() {
        if playState == .playing || playState == .loading {
            pause()
        } else if playState == .paused {
            resume()
        } else if currentTrack != nil {
            loadCurrentTrack(startPositionMs: playState == .error ? currentTimeMs : 0)
        }
    }

    func pause() {
        if playState == .loading {
            loadTask?.cancel()
            teardownPlayer()
            playState = .paused
            statusMessage = ""
            updateNowPlayingInfo()
            return
        }
        player?.pause()
        if playState == .playing {
            playState = .paused
            if isBuffering { isBuffering = false }
            if let player { updatePlaybackPosition(from: player.currentTime()) }
            persistAudiobookProgress()
            reportPlexTimeline(state: "paused")
        }
        updateNowPlayingInfo()
    }

    func resume() {
        guard playState != .playing, playState != .loading else { return }
        guard playState == .paused, let player else {
            if currentTrack != nil {
                loadCurrentTrack(startPositionMs: playState == .stopped ? 0 : currentTimeMs)
            }
            return
        }
        configureAudioSession()
        playState = .playing
        player.rate = playbackRate
        refreshBufferingStatus(for: player)
        reportPlexTimeline(state: "playing")
        updateNowPlayingInfo()
    }

    func seek(toMs targetMs: Int) {
        guard let player, playState == .playing || playState == .paused else { return }
        let clamped = max(0, min(max(durationMs, 1), targetMs))
        let cmTime = CMTime(value: CMTimeValue(clamped), timescale: 1000)
        updatePlaybackPosition(from: cmTime)
        player.seek(to: cmTime, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self, weak player] finished in
            guard finished else { return }
            Task { @MainActor in
                guard let self, let player, self.player === player else { return }
                self.updatePlaybackPosition(from: player.currentTime())
                self.updateNowPlayingElapsedOnly()
            }
        }
        updateNowPlayingInfo()
    }

    func skipBy(seconds: Int) {
        seek(toMs: currentTimeMs + seconds * 1000)
    }

    func setPlaybackRate(_ rate: Float) {
        let clamped = max(0.5, min(2.5, rate))
        playbackRate = clamped
        PreferencesStore.shared.setDouble(Double(clamped), forKey: PreferencesStore.Key.playbackRate)
        if playState == .playing {
            player?.rate = clamped
        }
        updateNowPlayingInfo()
    }

    func nextTrack(userTriggered: Bool = true) {
        guard !queue.isEmpty else { return }
        persistAudiobookProgress()
        if !userTriggered && playbackMode == .singleLoop {
            loadCurrentTrack()
            return
        }
        if playbackMode == .shuffle {
            guard let nextIndex = shuffleOrder.next(after: currentIndex) else { return }
            currentIndex = nextIndex
        } else {
            currentIndex = (currentIndex + 1) % queue.count
        }
        loadCurrentTrack()
    }

    func previousTrack() {
        guard !queue.isEmpty else { return }
        if currentTimeMs > 4000 {
            seek(toMs: 0)
            return
        }
        persistAudiobookProgress()
        if playbackMode == .shuffle, let previous = shuffleOrder.previous(before: currentIndex) {
            currentIndex = previous
        } else if currentIndex > 0 {
            currentIndex -= 1
        } else {
            currentIndex = queue.count - 1
        }
        loadCurrentTrack()
    }

    func playQueueIndex(_ idx: Int) {
        guard idx >= 0 && idx < queue.count else { return }
        persistAudiobookProgress()
        if playbackMode == .shuffle { shuffleOrder.prioritize(idx, after: currentIndex) }
        currentIndex = idx
        loadCurrentTrack()
    }

    // MARK: - Sleep Timer

    func setSleepTimer(minutes: Int) {
        sleepTimer?.invalidate()
        sleepTimer = nil
        guard minutes > 0 else {
            sleepTimerRemainingSec = 0
            return
        }
        sleepTimerRemainingSec = minutes * 60
        sleepTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if self.sleepTimerRemainingSec > 1 {
                    self.sleepTimerRemainingSec -= 1
                } else {
                    self.sleepTimer?.invalidate()
                    self.sleepTimer = nil
                    self.sleepTimerRemainingSec = 0
                    self.pause()
                }
            }
        }
    }

    // MARK: - Favorites & Local Playlists

    func isFavorite(_ track: PlexTrack) -> Bool {
        favoriteKeys.contains(track.ratingKey)
    }

    func toggleFavorite(_ track: PlexTrack) async throws {
        guard !syncingPlexFavorites.contains(track.id) else { return }
        let adding = !isFavorite(track)
        if !adding {
            favoriteKeys.remove(track.ratingKey)
            favoriteTracks.removeAll(where: { $0.ratingKey == track.ratingKey })
        } else {
            favoriteKeys.insert(track.ratingKey)
            favoriteTracks.insert(track, at: 0)
        }
        PreferencesStore.shared.saveCodable(favoriteTracks, forKey: PreferencesStore.Key.favoriteTracks)
        if adding { try await syncFavoriteToPlex(track) }
    }

    func canSyncFavoriteToPlex(_ track: PlexTrack) -> Bool {
        track.sourceType == .plex && !track.partKey.isEmpty && PlexApiService.shared.isConfigured
    }

    func syncFavoriteToPlex(_ track: PlexTrack) async throws {
        guard isFavorite(track), canSyncFavoriteToPlex(track), syncingPlexFavorites.insert(track.id).inserted else { return }
        defer { syncingPlexFavorites.remove(track.id) }
        let plex = PlexApiService.shared
        try await plex.addToFavoritesPlaylist(track, server: plex.getConfig())
    }

    func createLocalPlaylist(title: String, initialTracks: [PlexTrack] = []) {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        let pl = LocalPlaylist(
            id: UUID().uuidString,
            title: clean,
            tracks: initialTracks,
            createdAt: Int64(Date().timeIntervalSince1970 * 1000)
        )
        localPlaylists.insert(pl, at: 0)
        PreferencesStore.shared.saveCodable(localPlaylists, forKey: PreferencesStore.Key.localPlaylists)
    }

    func addTrack(_ track: PlexTrack, toPlaylistId playlistId: String) {
        guard let idx = localPlaylists.firstIndex(where: { $0.id == playlistId }) else { return }
        if !localPlaylists[idx].tracks.contains(where: { $0.ratingKey == track.ratingKey }) {
            localPlaylists[idx].tracks.append(track)
            PreferencesStore.shared.saveCodable(localPlaylists, forKey: PreferencesStore.Key.localPlaylists)
        }
    }

    func deleteLocalPlaylist(id: String) {
        localPlaylists.removeAll(where: { $0.id == id })
        PreferencesStore.shared.saveCodable(localPlaylists, forKey: PreferencesStore.Key.localPlaylists)
    }

    func importPublicPlaylist(title: String, tracks: [PlexTrack], source: String) {
        if let index = localPlaylists.firstIndex(where: { $0.sourceUrl == source }) {
            localPlaylists[index].title = title
            localPlaylists[index].tracks = tracks
        } else {
            let list = LocalPlaylist(id: "online:\(source)", title: title, tracks: tracks,
                                     createdAt: Int64(Date().timeIntervalSince1970 * 1000), sourceUrl: source)
            localPlaylists.insert(list, at: 0)
        }
        PreferencesStore.shared.saveCodable(localPlaylists, forKey: PreferencesStore.Key.localPlaylists)
    }

    func applySyncedLibrary(favorites: [PlexTrack], playlists: [LocalPlaylist]) {
        func isDeviceTrack(_ track: PlexTrack) -> Bool {
            track.sourceType == .local || track.localUri != nil || track.isAudiobook
        }

        func restoreLocalDetails(_ synced: PlexTrack, from tracks: [PlexTrack]) -> PlexTrack {
            guard synced.thumb.isEmpty, let local = tracks.first(where: { $0.id == synced.id }) else { return synced }
            var restored = synced
            restored.thumb = local.thumb
            return restored
        }

        let knownFavorites = favoriteTracks
        favoriteTracks = favorites.map { restoreLocalDetails($0, from: knownFavorites) } + knownFavorites.filter(isDeviceTrack)
        favoriteKeys = Set(favoriteTracks.map(\.ratingKey))
        let knownLists = localPlaylists
        localPlaylists = playlists.map { list in
            guard let existing = knownLists.first(where: { $0.id == list.id }) else { return list }
            var merged = list
            merged.sourceUrl = list.sourceUrl ?? existing.sourceUrl
            merged.tracks = list.tracks.map { restoreLocalDetails($0, from: existing.tracks) } + existing.tracks.filter(isDeviceTrack)
            return merged
        }
        let synchronizedIDs = Set(playlists.map(\.id))
        localPlaylists += knownLists.filter { !synchronizedIDs.contains($0.id) && $0.tracks.contains(where: isDeviceTrack) }.map { list in
            var localOnly = list
            localOnly.tracks = list.tracks.filter(isDeviceTrack)
            return localOnly
        }
        PreferencesStore.shared.saveCodable(favoriteTracks, forKey: PreferencesStore.Key.favoriteTracks)
        PreferencesStore.shared.saveCodable(localPlaylists, forKey: PreferencesStore.Key.localPlaylists)
    }

    // MARK: - Core Track Resolution & AVPlayer Pipeline

    private func loadCurrentTrack(startPositionMs: Int = 0, onlineFallback: Bool = false, skipPlexCache: Bool = false) {
        guard queue.indices.contains(currentIndex) else { return }
        loadTask?.cancel()
        reportPlexTimeline(state: "stopped")
        teardownPlayer()

        let index = currentIndex
        let track = queue[index]
        currentTrack = track
        durationMs = track.durationMs
        initialPositionMs = max(0, startPositionMs)
        currentTimeMs = initialPositionMs
        playState = .loading
        statusMessage = ""
        updateNowPlayingInfo()

        loadTask = Task {
            var selectedTrack = track
            if track.sourceType == .bili, (track.biliCid ?? 0) == 0,
               let bvid = track.biliBvid,
               let detail = await BilibiliService.shared.fetchVideoDetail(bvid: bvid),
               !detail.chapters.isEmpty {
                guard !Task.isCancelled else { return }
                let chapters = detail.chapters.map {
                    BilibiliService.shared.toChapterTrack(video: detail.video, chapter: $0, totalPages: detail.chapters.count)
                }
                queue.replaceSubrange(index...index, with: chapters)
                selectedTrack = chapters[0]
            }

            guard !Task.isCancelled else { return }
            let stream = await resolveStream(for: selectedTrack, onlineFallback: onlineFallback)
            guard !Task.isCancelled else { return }
            guard let stream else {
                playState = .error
                statusMessage = selectedTrack.isAudiobook || selectedTrack.sourceType == .local
                    ? "无法打开音频，请检查文件或服务器连接"
                    : "当前音源策略下没有找到可播放的版本，请检查 Plex 和已启用的 LX 音源"
                updateNowPlayingInfo()
                return
            }

            if selectedTrack.sourceType == stream.track.sourceType {
                queue[index] = stream.track
            }
            // Keep the queue item's identity when playing a matched version from another source.
            selectedTrack.codec = stream.track.codec
            selectedTrack.bitrate = stream.track.bitrate
            selectedTrack.absSessionId = stream.track.absSessionId
            currentTrack = selectedTrack
            durationMs = stream.track.durationMs
            var playbackURL = stream.url
            if !skipPlexCache, stream.track.sourceType == .plex, !stream.url.isFileURL {
                playbackURL = await preparePlexPlaybackURL(stream.url, track: stream.track) ?? stream.url
            }
            guard !Task.isCancelled else { return }
            usesPlexLocalFile = stream.track.sourceType == .plex && playbackURL.isFileURL
            plexPlaybackTrack = stream.track.sourceType == .plex ? stream.track : nil
            let lx = LxSourceService.shared
            let canFallBack = plexPlaybackTrack != nil && lx.sourcePriority == .plexFirstLxFallback
                && lx.scripts.contains(where: \.enabled)
            startAVPlayer(url: playbackURL, headers: stream.headers, lyricsTrack: stream.track, canFallBack: canFallBack)
        }
    }

    private func preparePlexPlaybackURL(_ remoteURL: URL, track: PlexTrack) async -> URL? {
        let offline = OfflineMusicService.shared
        if let downloaded = offline.fileURL(for: track) { return downloaded }
        guard PreferencesStore.shared.bool(forKey: PreferencesStore.Key.preloadPlexTrackBeforePlayback),
              LocalLibraryService.supportedExtensions.contains(remoteURL.pathExtension.lowercased()) else { return nil }

        statusMessage = "正在提前缓存 Plex 歌曲…"
        do {
            let file = try await offline.cacheForPlayback(from: remoteURL)
            guard !Task.isCancelled else {
                try? FileManager.default.removeItem(at: file)
                return nil
            }
            temporaryPlaybackFile = file
            statusMessage = ""
            return file
        } catch {
            if !Task.isCancelled { statusMessage = "整首缓存未完成，已切换到流式播放" }
            return nil
        }
    }

    private func resolveStream(for track: PlexTrack, onlineFallback: Bool) async -> (url: URL, headers: [String: String], track: PlexTrack)? {
        var resolved = track
        switch track.sourceType {
        case .local:
            if let cached = OfflineMusicService.shared.fileURL(for: track) { return (cached, [:], track) }
            guard let uri = track.localUri, let url = URL(string: uri), url.isFileURL else { return nil }
            return (url, [:], track)
        case .bili:
            guard let bvid = track.biliBvid,
                  let stream = await BilibiliService.shared.resolveAudioStream(bvid: bvid, cidInput: track.biliCid ?? 0),
                  let url = URL(string: stream.url) else { return nil }
            resolved.codec = stream.codec
            resolved.bitrate = stream.bitrate
            return (url, stream.headers, resolved)
        case .abs:
            guard let stream = await AudiobookshelfService.shared.resolveStream(for: track),
                  let url = URL(string: stream.url) else { return nil }
            resolved.codec = stream.codec
            resolved.bitrate = stream.bitrate
            resolved.absSessionId = stream.sessionId
            return (url, stream.headers, resolved)
        default:
            break
        }

        let plex = PlexApiService.shared
        let lx = LxSourceService.shared
        let policy = lx.sourcePriority
        let query = "\(track.title) \(track.artistName)"
        if !onlineFallback, policy != .lxOnly, plex.isConfigured {
            let plexTrack: PlexTrack?
            if !track.isLxTrack && !track.partKey.isEmpty {
                plexTrack = track
            } else {
                let results = try? await plex.searchAll(query: query)
                plexTrack = track.matchingRecording(in: results?.tracks.filter { !$0.partKey.isEmpty } ?? [])
            }
            if let plexTrack, let url = plex.buildStreamUrl(for: plexTrack) {
                resolved = plexTrack
                resolved.sourceType = .plex
                return (url, [:], resolved)
            }
        }
        guard !Task.isCancelled, policy != .plexOnly, lx.scripts.contains(where: \.enabled) else { return nil }
        let candidates: [PlexTrack]
        if track.isLxTrack, track.lxSourceKey != nil {
            candidates = [track]
        } else {
            let results = await lx.search(query: query, deduplicate: false)
            candidates = track.matchingRecordings(in: results.tracks)
        }
        for candidate in candidates {
            guard !Task.isCancelled else { return nil }
            if let stream = await lx.resolveStreamUrl(for: candidate), let url = URL(string: stream.url) {
                resolved = candidate
                resolved.codec = stream.codec
                resolved.bitrate = stream.bitrate
                return (url, [:], resolved)
            }
        }
        return nil
    }

    private func startAVPlayer(url: URL, headers: [String: String], lyricsTrack: PlexTrack, canFallBack: Bool) {
        let options: [String: Any]? = headers.isEmpty ? nil : ["AVURLAssetHTTPHeaderFieldsKey": headers]
        let item = AVPlayerItem(asset: AVURLAsset(url: url, options: options))
        if !url.isFileURL { item.preferredForwardBufferDuration = 30 }
        let newPlayer = AVPlayer(playerItem: item)
        newPlayer.automaticallyWaitsToMinimizeStalling = !url.isFileURL
        player = newPlayer
        configureAudioSession()

        timeControlObserver = newPlayer.observe(\.timeControlStatus, options: [.new]) { [weak self, weak newPlayer] _, _ in
            Task { @MainActor in
                guard let self, let newPlayer, self.player === newPlayer else { return }
                self.refreshBufferingStatus(for: newPlayer)
            }
        }

        itemStatusObserver = item.observe(\.status, options: [.initial, .new]) { [weak self, weak item] _, _ in
            Task { @MainActor in
                guard let self, let item, self.player?.currentItem === item else { return }
                switch item.status {
                case .readyToPlay:
                    guard self.playState == .loading else { return }
                    await self.beginPlayback(item: item, lyricsTrack: lyricsTrack)
                case .failed:
                    self.handlePlaybackFailure(item.error, canFallBack: canFallBack)
                default:
                    break
                }
            }
        }

        failureObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemFailedToPlayToEndTime, object: item, queue: .main
        ) { [weak self, weak item] notification in
            let error = notification.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
            Task { @MainActor in
                guard let self, let item, self.player?.currentItem === item else { return }
                self.handlePlaybackFailure(error, canFallBack: canFallBack)
            }
        }

        let interval = CMTime(seconds: 0.35, preferredTimescale: 1000)
        timeObserverToken = newPlayer.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self, weak newPlayer] time in
            Task { @MainActor in
                guard let self, let newPlayer, self.player === newPlayer, self.playState == .playing else { return }
                self.updatePlaybackPosition(from: time)
                let duration = newPlayer.currentItem?.duration.seconds ?? 0
                if duration.isFinite && duration > 0 {
                    let durationMs = Int(duration * 1000)
                    if self.durationMs != durationMs {
                        self.durationMs = durationMs
                        self.updateNowPlayingElapsedOnly()
                    }
                }
            }
        }

        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main
        ) { [weak self, weak item] _ in
            Task { @MainActor in
                guard let self, let item, self.player?.currentItem === item else { return }
                if let recordID = self.echoRecordID {
                    EchoStatsService.shared.completePlay(id: recordID)
                }
                self.currentTimeMs = max(self.currentTimeMs, self.durationMs)
                self.nextTrack(userTriggered: false)
            }
        }
    }

    private func beginPlayback(item: AVPlayerItem, lyricsTrack: PlexTrack) async {
        guard let player, let track = currentTrack else { return }
        let duration = item.duration.seconds
        if duration.isFinite && duration > 0 {
            durationMs = Int(duration * 1000)
        }
        if initialPositionMs > 0 {
            let position = durationMs > 0 ? min(initialPositionMs, max(durationMs - 1, 0)) : initialPositionMs
            let time = CMTime(value: CMTimeValue(position), timescale: 1000)
            _ = await player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero)
            guard self.player === player, playState == .loading else { return }
            currentTimeMs = position
        }
        playState = .playing
        player.rate = playbackRate
        refreshBufferingStatus(for: player)
        var historyTrack = track
        historyTrack.durationMs = durationMs
        echoRecordID = track.isAudiobook ? nil : EchoStatsService.shared.startPlay(track: historyTrack)
        reportPlexTimeline(state: "playing")
        updateNowPlayingInfo(fetchArtwork: true)
        await LyricService.shared.loadLyrics(for: lyricsTrack)
    }

    private func refreshBufferingStatus(for player: AVPlayer) {
        let buffering = isPlaying && player.timeControlStatus == .waitingToPlayAtSpecifiedRate
        guard buffering != isBuffering else { return }
        isBuffering = buffering
        updatePlaybackPosition(from: player.currentTime())
        updateNowPlayingElapsedOnly()
    }

    private func updatePlaybackPosition(from time: CMTime) {
        let seconds = time.seconds
        guard seconds.isFinite && seconds >= 0 else { return }
        let positionMs = Int(seconds * 1000)
        if currentTimeMs != positionMs { currentTimeMs = positionMs }
        LyricService.shared.updatePlaybackTime(ms: positionMs)
    }

    private func handlePlaybackFailure(_ error: Error?, canFallBack: Bool) {
        if usesPlexLocalFile {
            loadCurrentTrack(startPositionMs: currentTimeMs, skipPlexCache: true)
            statusMessage = "本机缓存无法播放，已切换到流式播放"
            return
        }
        if canFallBack {
            loadCurrentTrack(startPositionMs: currentTimeMs, onlineFallback: true)
            return
        }
        reportPlexTimeline(state: "stopped")
        teardownPlayer()
        playState = .error
        statusMessage = error?.localizedDescription ?? "音频播放失败"
        updateNowPlayingInfo()
    }

    private func reportPlexTimeline(state: String) {
        guard let track = plexPlaybackTrack else { return }
        PlexApiService.shared.reportTimeline(track: track, state: state, timeMs: currentTimeMs, durationMs: durationMs)
    }

    private func teardownPlayer() {
        itemStatusObserver = nil
        timeControlObserver = nil
        if isBuffering { isBuffering = false }
        if let failureObserver {
            NotificationCenter.default.removeObserver(failureObserver)
            self.failureObserver = nil
        }
        echoRecordID = nil
        plexPlaybackTrack = nil
        if let token = timeObserverToken, let p = player {
            p.removeTimeObserver(token)
        }
        timeObserverToken = nil
        if let obs = endObserver {
            NotificationCenter.default.removeObserver(obs)
        }
        endObserver = nil
        player?.pause()
        player = nil
        usesPlexLocalFile = false
        if let temporaryPlaybackFile {
            try? FileManager.default.removeItem(at: temporaryPlaybackFile)
            self.temporaryPlaybackFile = nil
        }
    }

    func persistAudiobookProgress() {
        guard player != nil, playState == .playing || playState == .paused, let track = currentTrack else { return }
        if track.sourceType == .bili {
            BilibiliService.shared.recordProgress(for: track, positionMs: currentTimeMs, durationMs: durationMs)
        } else if track.sourceType == .abs, let itemId = track.absItemId, !itemId.isEmpty {
            let absTime = (track.absTrackStartOffsetSec ?? 0) + Double(currentTimeMs) / 1000.0
            let absDur = track.absBookDurationSec ?? (Double(durationMs) / 1000.0)
            Task {
                await AudiobookshelfService.shared.syncProgress(itemId: itemId, currentTimeSec: absTime, durationSec: absDur)
            }
        }
    }

    // MARK: - Lock Screen & Control Center Now Playing

    private var nowPlayingRate: Double {
        isPlaying && !isBuffering ? Double(playbackRate) : 0
    }

    private func updateNowPlayingInfo(fetchArtwork: Bool = false) {
        guard let track = currentTrack else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        PlaybackWidgetPublisher.update(track: track, isPlaying: playState == .playing)
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyArtist: track.artistName,
            MPMediaItemPropertyAlbumTitle: track.albumName,
            MPMediaItemPropertyPlaybackDuration: Double(max(durationMs, track.durationMs)) / 1000.0,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: Double(currentTimeMs) / 1000.0,
            MPNowPlayingInfoPropertyPlaybackRate: nowPlayingRate
        ]
        if let img = cachedArtworkImage, lastArtworkUrl == track.thumb {
            info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: img.size) { _ in img }
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info

        if fetchArtwork && !track.thumb.isEmpty && track.thumb != lastArtworkUrl,
           let url = URL(string: track.thumb) {
            lastArtworkUrl = track.thumb
            cachedArtworkImage = nil
            Task {
                if let (data, _) = try? await URLSession.shared.data(from: url),
                   let uiImg = UIImage(data: data), self.lastArtworkUrl == track.thumb {
                    self.cachedArtworkImage = uiImg
                    self.updateNowPlayingInfo(fetchArtwork: false)
                }
            }
        }
    }

    private func updateNowPlayingElapsedOnly() {
        guard var info = MPNowPlayingInfoCenter.default().nowPlayingInfo else { return }
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = Double(currentTimeMs) / 1000.0
        info[MPMediaItemPropertyPlaybackDuration] = Double(max(durationMs, 1)) / 1000.0
        info[MPNowPlayingInfoPropertyPlaybackRate] = nowPlayingRate
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }
}
