import SwiftUI

struct AlbumDetailView: View {
    let album: PlexAlbum
    @EnvironmentObject private var player: AudioPlayerEngine

    @State private var tracks: [PlexTrack] = []
    @State private var isLoading: Bool = true

    var body: some View {
        ZStack {
            AmbientBackdropView()

            ScrollView {
                VStack(spacing: 18) {
                    AsyncArtworkView(urlString: album.thumb, cornerRadius: 20)
                        .frame(width: 210, height: 210)
                        .shadow(color: Color.black.opacity(0.18), radius: 18, x: 0, y: 10)
                        .padding(.top, 8)

                    VStack(spacing: 5) {
                        Text(album.title)
                            .font(.title2.bold())
                            .multilineTextAlignment(.center)
                        NavigationLink {
                            ArtistDetailView(name: album.artistName, ratingKey: album.artistRatingKey)
                        } label: {
                            Text(album.artistName + (album.year > 0 ? " · \(album.year)" : ""))
                                .font(.subheadline)
                        }
                    }
                    .padding(.horizontal, 20)

                    HStack(spacing: 12) {
                        Button {
                            if !tracks.isEmpty {
                                player.play(tracks: tracks, startIndex: 0)
                            }
                        } label: {
                            Label("播放全部", systemImage: "play.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(LiquidGlassCapsuleButtonStyle(accent: true))

                        Button {
                            if !tracks.isEmpty {
                                player.play(tracks: tracks.shuffled(), startIndex: 0)
                            }
                        } label: {
                            Label("随机播放", systemImage: "shuffle")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(LiquidGlassCapsuleButtonStyle(accent: false))
                    }
                    .padding(.horizontal, 20)

                    if isLoading {
                        ProgressView("正在加载曲目...").padding(.vertical, 30)
                    } else if tracks.isEmpty {
                        ContentUnavailableView("暂无曲目", systemImage: "music.note")
                    } else {
                        VStack(spacing: 2) {
                            ForEach(Array(tracks.enumerated()), id: \.element.id) { idx, track in
                                TrackRowView(track: track, indexNumber: idx + 1, showArtwork: false) {
                                    player.play(tracks: tracks, startIndex: idx)
                                }
                                if idx < tracks.count - 1 {
                                    Divider().padding(.leading, 36)
                                }
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .surfaceCard(radius: 18)
                        .padding(.horizontal, 16)
                    }

                    Spacer().frame(height: 92)
                }
            }
        }
        .navigationTitle(album.title)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            isLoading = true
            tracks = (try? await PlexApiService.shared.fetchAlbumTracks(albumRatingKey: album.ratingKey)) ?? []
            isLoading = false
        }
    }
}
