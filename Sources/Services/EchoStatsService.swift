import Foundation

/// Listening Analytics ("回响" Echo) Service computing monthly & yearly listening reports.
@MainActor
final class EchoStatsService: ObservableObject {
    static let shared = EchoStatsService()

    @Published private(set) var events: [PlayEventRecord]

    private init() {
        self.events = PreferencesStore.shared.loadCodable(
            [PlayEventRecord].self,
            forKey: PreferencesStore.Key.playHistory,
            defaultValue: []
        )
    }

    func startPlay(track: PlexTrack) -> UUID {
        let id = UUID()
        let record = PlayEventRecord(
            timestamp: Int64(Date().timeIntervalSince1970 * 1000),
            ratingKey: track.ratingKey,
            title: track.title,
            artistName: track.artistName,
            albumName: track.albumName,
            albumRatingKey: track.albumRatingKey,
            thumb: track.thumb,
            durationMs: max(0, track.durationMs),
            completed: false,
            playbackID: id,
            track: track
        )
        events.insert(record, at: 0)
        if events.count > 4000 {
            events = Array(events.prefix(4000))
        }
        PreferencesStore.shared.saveCodable(events, forKey: PreferencesStore.Key.playHistory)
        return id
    }

    func completePlay(id: UUID) {
        guard let index = events.firstIndex(where: { $0.playbackID == id }) else { return }
        events[index].completed = true
        PreferencesStore.shared.saveCodable(events, forKey: PreferencesStore.Key.playHistory)
    }

    func computeStats(year: Int, month: Int) -> EchoStats {
        let cal = Calendar.current
        let filtered = events.filter { ev in
            let date = Date(timeIntervalSince1970: TimeInterval(ev.timestamp) / 1000.0)
            let comps = cal.dateComponents([.year, .month], from: date)
            guard comps.year == year else { return false }
            if month > 0 {
                return comps.month == month
            }
            return true
        }

        var totalMs: Int64 = 0
        var hourly = Array(repeating: 0, count: 24)
        var activeDayKeys = Set<String>()
        var completedCount = 0

        var trackMap: [String: (PlayEventRecord, Int, Int64)] = [:]
        var artistMap: [String: (thumb: String, plays: Int, ms: Int64, songs: Set<String>)] = [:]
        var albumMap: [String: (name: String, key: String, artist: String, thumb: String, plays: Int)] = [:]

        for ev in filtered {
            totalMs += Int64(ev.durationMs)
            if ev.completed { completedCount += 1 }
            let date = Date(timeIntervalSince1970: TimeInterval(ev.timestamp) / 1000.0)
            let hour = cal.component(.hour, from: date)
            if (0..<24).contains(hour) { hourly[hour] += 1 }
            let day = cal.component(.day, from: date)
            let m = cal.component(.month, from: date)
            activeDayKeys.insert("\(year)-\(m)-\(day)")

            let curT = trackMap[ev.ratingKey] ?? (ev, 0, 0)
            trackMap[ev.ratingKey] = (curT.0, curT.1 + 1, curT.2 + Int64(ev.durationMs))

            let artistKey = ev.artistName.isEmpty ? "未知歌手" : ev.artistName
            var curA = artistMap[artistKey] ?? (thumb: ev.thumb, plays: 0, ms: 0, songs: Set<String>())
            if curA.thumb.isEmpty && !ev.thumb.isEmpty { curA.thumb = ev.thumb }
            curA.plays += 1
            curA.ms += Int64(ev.durationMs)
            curA.songs.insert(ev.ratingKey)
            artistMap[artistKey] = curA

            let albKey = ev.albumRatingKey.isEmpty ? ev.albumName : ev.albumRatingKey
            if !albKey.isEmpty {
                var curAlb = albumMap[albKey] ?? (name: ev.albumName, key: ev.albumRatingKey, artist: artistKey, thumb: ev.thumb, plays: 0)
                curAlb.plays += 1
                albumMap[albKey] = curAlb
            }
        }

        let topTracks: [EchoTrackStat] = trackMap.values
            .sorted { $0.1 > $1.1 }
            .prefix(20)
            .map { rec, count, ms in
                let t = rec.track ?? PlexTrack(
                    ratingKey: rec.ratingKey,
                    title: rec.title,
                    artistName: rec.artistName,
                    albumName: rec.albumName,
                    albumRatingKey: rec.albumRatingKey,
                    durationMs: rec.durationMs,
                    trackIndex: 0,
                    thumb: rec.thumb,
                    partKey: "",
                    codec: "HQ",
                    bitrate: 320
                )
                return EchoTrackStat(track: t, playCount: count, totalMinutes: max(1, Int(ms / 60_000)))
            }

        let topArtists: [EchoArtistStat] = artistMap
            .sorted { $0.value.plays > $1.value.plays }
            .prefix(15)
            .map { name, info in
                EchoArtistStat(
                    artistName: name,
                    thumb: info.thumb,
                    playCount: info.plays,
                    totalMinutes: max(1, Int(info.ms / 60_000)),
                    songCount: info.songs.count
                )
            }

        let topAlbums: [EchoAlbumStat] = albumMap.values
            .sorted { $0.plays > $1.plays }
            .prefix(12)
            .map { EchoAlbumStat(albumName: $0.name, albumRatingKey: $0.key, artistName: $0.artist, thumb: $0.thumb, playCount: $0.plays) }

        let peakHour = hourly.enumerated().max(by: { $0.element < $1.element })?.offset ?? 21
        let completionRate = filtered.isEmpty ? 0 : Int(round(Double(completedCount) / Double(filtered.count) * 100.0))

        return EchoStats(
            year: year,
            month: month,
            totalMinutes: Int(totalMs / 60_000),
            totalPlays: filtered.count,
            uniqueSongs: trackMap.count,
            uniqueArtists: artistMap.count,
            topTracks: topTracks,
            topArtists: topArtists,
            topAlbums: topAlbums,
            hourlyCounts: hourly,
            activeDays: activeDayKeys.count,
            peakHour: peakHour,
            completionRate: completionRate
        )
    }
}
