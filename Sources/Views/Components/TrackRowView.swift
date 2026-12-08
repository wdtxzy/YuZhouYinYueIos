import SwiftUI

struct TrackRowView: View {
    let track: PlexTrack
    var indexNumber: Int? = nil
    var showArtwork: Bool = true
    var onTap: () -> Void

    @EnvironmentObject private var player: AudioPlayerEngine
    @EnvironmentObject private var musicOps: MusicOpsService
    @ObservedObject private var offline = OfflineMusicService.shared
    @State private var downloadError: String?
    @State private var favoriteSyncFailure: PlexFavoriteSyncFailure?

    private var isActive: Bool {
        player.currentTrack?.ratingKey == track.ratingKey
    }

    var body: some View {
        HStack(spacing: 12) {
            Button(action: onTap) {
                HStack(spacing: 12) {
                    if let idx = indexNumber {
                        Text("\(idx)")
                            .font(.system(size: 13, weight: isActive ? .bold : .medium, design: .monospaced))
                            .foregroundStyle(isActive ? BrandTheme.accent : .secondary)
                            .frame(width: 24, alignment: .center)
                    }

                    if showArtwork {
                        AsyncArtworkView(urlString: track.thumb, cornerRadius: 9)
                            .frame(width: 46, height: 46)
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        Text(track.title)
                            .font(.system(size: 15, weight: isActive ? .bold : .medium))
                            .foregroundStyle(isActive ? BrandTheme.accent : .primary)
                            .lineLimit(1)

                        HStack(spacing: 6) {
                            Text(track.qualityBadgeText)
                                .font(.system(size: 9.5, weight: .bold))
                                .foregroundStyle(track.isLossless ? BrandTheme.accent : .blue)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1.5)
                                .background(
                                    Capsule().fill((track.isLossless ? BrandTheme.accent : Color.blue).opacity(0.14))
                                )

                            Text(track.artistName + (track.albumName.isEmpty ? "" : " · \(track.albumName)"))
                                .font(.system(size: 12.5))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }

                    Spacer(minLength: 4)

                    if track.durationMs > 0 {
                        Text(DurationFormatter.formatMs(track.durationMs))
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(.tertiary)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Menu {
                Button {
                    player.enqueueNext(track)
                } label: {
                    Label("下一首播放", systemImage: "text.insert")
                }
                Button {
                    Task {
                        do { try await player.toggleFavorite(track) }
                        catch { favoriteSyncFailure = PlexFavoriteSyncFailure(track: track, error: error) }
                    }
                } label: {
                    Label(
                        player.isFavorite(track) ? "取消收藏" : "收藏歌曲",
                        systemImage: player.isFavorite(track) ? "heart.slash" : "heart"
                    )
                }
                .disabled(player.syncingPlexFavorites.contains(track.id))
                if player.isFavorite(track), player.canSyncFavoriteToPlex(track) {
                    Button {
                        Task {
                            do { try await player.syncFavoriteToPlex(track) }
                            catch { favoriteSyncFailure = PlexFavoriteSyncFailure(track: track, error: error) }
                        }
                    } label: {
                        Label("同步到 Plex「喜欢」", systemImage: "arrow.clockwise")
                    }
                    .disabled(player.syncingPlexFavorites.contains(track.id))
                }
                if track.sourceType == .plex && !track.partKey.isEmpty {
                    let downloaded = offline.isDownloaded(track)
                    let isDownloading = offline.activeIDs.contains(track.id)
                    Button {
                        Task {
                            do { try await offline.download(track) }
                            catch { downloadError = error.localizedDescription }
                        }
                    } label: {
                        Label(downloaded ? "已下载" : isDownloading ? "正在下载…" : "下载到本机", systemImage: downloaded ? "checkmark.circle" : "arrow.down.circle")
                    }
                    .disabled(downloaded || isDownloading)
                }
                if musicOps.isReady {
                    Button {
                        Task { _ = await musicOps.submitTrack(track) }
                    } label: {
                        Label("投递 MusicOps 无损入库", systemImage: "arrow.down.circle")
                    }
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 30, height: 30)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("曲目操作")
        }
        .padding(.vertical, 6)
        .modifier(PlexFavoriteSyncAlert(failure: $favoriteSyncFailure))
        .alert("下载失败", isPresented: Binding(get: { downloadError != nil }, set: { if !$0 { downloadError = nil } })) {
            Button("好", role: .cancel) { downloadError = nil }
        } message: {
            Text(downloadError ?? "")
        }
    }
}

struct PlexFavoriteSyncFailure {
    let track: PlexTrack
    let error: Error
}

struct PlexFavoriteSyncAlert: ViewModifier {
    @EnvironmentObject private var player: AudioPlayerEngine
    @Binding var failure: PlexFavoriteSyncFailure?

    func body(content: Content) -> some View {
        content.alert("已收藏，Plex 同步失败", isPresented: Binding(
            get: { failure != nil },
            set: { if !$0 { failure = nil } }
        ), presenting: failure) { failed in
            Button("重试同步") {
                Task {
                    do { try await player.syncFavoriteToPlex(failed.track) }
                    catch { failure = PlexFavoriteSyncFailure(track: failed.track, error: error) }
                }
            }
            Button("好", role: .cancel) {}
        } message: { failed in
            Text(failed.error.localizedDescription)
        }
    }
}

struct PlaylistPlaybackActions: View {
    let tracks: [PlexTrack]
    var playTitle = "播放全部"

    var body: some View {
        HStack(spacing: 12) {
            Button {
                AudioPlayerEngine.shared.play(tracks: tracks, mode: .listLoop)
            } label: {
                Label(playTitle, systemImage: "play.fill").frame(maxWidth: .infinity)
            }

            Button {
                AudioPlayerEngine.shared.playShuffled(tracks: tracks)
            } label: {
                Label("随机播放", systemImage: "shuffle").frame(maxWidth: .infinity)
            }
            .disabled(tracks.count < 2 || tracks.contains(where: \.isAudiobook))
        }
        .buttonStyle(.borderless)
        .font(.subheadline.weight(.semibold))
        .padding(.vertical, 4)
    }
}
