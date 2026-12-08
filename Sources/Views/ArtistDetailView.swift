import SwiftUI

struct ArtistDetailView: View {
    let name: String
    var ratingKey: String?

    @EnvironmentObject private var player: AudioPlayerEngine
    @EnvironmentObject private var echo: EchoStatsService
    @EnvironmentObject private var library: LocalLibraryService
    @State private var detail: PlexArtistDetail?
    @State private var isLoading = true
    @State private var error: String?
    @State private var showsAlbums = false

    private var tracks: [PlexTrack] {
        if let detail { return detail.topTracks }
        let available = echo.events.compactMap(\.track) + player.favoriteTracks + library.tracks
        var seen = Set<String>()
        return Array(available.filter {
            $0.artistName.localizedCaseInsensitiveCompare(name) == .orderedSame && seen.insert($0.id).inserted
        }.prefix(30))
    }

    var body: some View {
        List {
            Section {
                HStack(spacing: 14) {
                    AsyncArtworkView(urlString: detail?.artist.thumb ?? tracks.first?.thumb ?? "",
                                     cornerRadius: 14, placeholderSymbol: "person.fill")
                        .frame(width: 76, height: 76)
                    Text(detail?.artist.name ?? name).font(.title2.bold())
                }
                if let summary = detail?.artist.summary, !summary.isEmpty {
                    Text(summary).font(.subheadline).foregroundStyle(.secondary)
                }
                Picker("曲库内容", selection: $showsAlbums) {
                    Text(detail == nil ? "单曲" : "热门单曲").tag(false)
                    Text("专辑").tag(true)
                }
                .pickerStyle(.segmented)
            }
            if isLoading {
                ProgressView("正在加载歌手资料…")
            } else if showsAlbums {
                if let albums = detail?.albums, !albums.isEmpty {
                    ForEach(albums) { album in
                        NavigationLink {
                            AlbumDetailView(album: album)
                        } label: {
                            HStack(spacing: 10) {
                                AsyncArtworkView(urlString: album.thumb, cornerRadius: 8).frame(width: 44, height: 44)
                                Text(album.title)
                            }
                        }
                    }
                } else {
                    ContentUnavailableView("暂无专辑", systemImage: "square.stack")
                }
            } else if !tracks.isEmpty {
                let songs = tracks
                ForEach(songs.indices, id: \.self) { index in
                    TrackRowView(track: songs[index], indexNumber: index + 1) {
                        player.play(tracks: songs, startIndex: index)
                    }
                }
            } else {
                ContentUnavailableView("暂无单曲", systemImage: "music.note")
            }
            if let error {
                Text(error).font(.caption).foregroundStyle(.secondary)
                Button("重试") { Task { await loadArtist() } }
            }
        }
        .navigationTitle(name)
        .navigationBarTitleDisplayMode(.inline)
        .task { await loadArtist() }
    }

    private func loadArtist() async {
        isLoading = true
        error = nil
        defer { isLoading = false }
        let plex = PlexApiService.shared
        guard plex.isConfigured else { return }
        do {
            let key: String?
            if let ratingKey, !ratingKey.isEmpty {
                key = ratingKey
            } else {
                key = try await plex.findArtist(named: name)
            }
            if let key { detail = try await plex.fetchArtistDetail(ratingKey: key) }
        } catch {
            if !Task.isCancelled { self.error = error.localizedDescription }
        }
    }
}
