import SwiftUI

struct MineTabView: View {
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var player: AudioPlayerEngine
    @EnvironmentObject private var localLibrary: LocalLibraryService
    @EnvironmentObject private var lxService: LxSourceService
    @EnvironmentObject private var biliService: BilibiliService
    @EnvironmentObject private var absService: AudiobookshelfService

    @State private var showNewPlaylistAlert: Bool = false
    @State private var newPlaylistName: String = ""

    var body: some View {
        NavigationStack {
            ZStack {
                AmbientBackdropView()

                List {
                    // Plex Account / Server Hero Card
                    Section {
                        Button {
                            appState.showServerSetup = true
                        } label: {
                            HStack(spacing: 14) {
                                ZStack {
                                    Circle()
                                        .fill(BrandTheme.accentSoft)
                                        .frame(width: 56, height: 56)
                                    if !appState.plexConfig.avatarUrl.isEmpty {
                                        AsyncArtworkView(urlString: appState.plexConfig.avatarUrl, cornerRadius: 28, placeholderSymbol: "person.fill")
                                            .frame(width: 56, height: 56)
                                    } else {
                                        Image(systemName: appState.isPlexConfigured ? "server.rack" : "person.crop.circle.badge.plus")
                                            .font(.system(size: 26))
                                            .foregroundStyle(BrandTheme.accent)
                                    }
                                }

                                VStack(alignment: .leading, spacing: 4) {
                                    Text(appState.isPlexConfigured
                                         ? (appState.plexConfig.username.isEmpty ? appState.plexConfig.serverName : appState.plexConfig.username)
                                         : "未连接 Plex 服务器")
                                        .font(.headline)
                                        .foregroundStyle(.primary)
                                    Text(appState.isPlexConfigured
                                         ? "\(appState.plexConfig.serverName) · \(PlexApiService.shared.describeConnectionMode())"
                                         : "点击登录 Plex 账号或手动配置 Token")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                            }
                            .padding(.vertical, 4)
                        }
                    }

                    // Core Library & Sources
                    Section("曲库与音源") {
                        NavigationLink {
                            LocalLibraryView()
                        } label: {
                            mineRow(icon: "folder.fill", color: .blue, title: "本地音乐与文件导入", trailing: "\(localLibrary.tracks.count) 首")
                        }

                        NavigationLink {
                            LxSourceManageView()
                        } label: {
                            mineRow(icon: "globe", color: BrandTheme.accent, title: "在线音源插件 (LX)", trailing: "\(lxService.scripts.filter { $0.enabled }.count) 启用")
                        }

                        NavigationLink {
                            OfflineMusicView()
                        } label: {
                            mineRow(icon: "arrow.down.circle.fill", color: .green, title: "离线音乐", trailing: "")
                        }

                        NavigationLink {
                            FavoritesListView()
                        } label: {
                            mineRow(icon: "heart.fill", color: .pink, title: "我喜欢的音乐", trailing: "\(player.favoriteTracks.count) 首")
                        }
                    }

                    plexPlaylistSection

                    // Custom Local Playlists
                    Section {
                        if player.localPlaylists.isEmpty {
                            Text("暂无自建歌单，点击右上角「+」新建")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(player.localPlaylists) { pl in
                                NavigationLink {
                                    LocalPlaylistDetailView(playlistID: pl.id)
                                } label: {
                                    mineRow(icon: "music.note.list", color: .purple, title: pl.title, trailing: "\(pl.tracks.count) 首")
                                }
                            }
                            .onDelete { offsets in
                                let ids = offsets.map { player.localPlaylists[$0].id }
                                for id in ids {
                                    player.deleteLocalPlaylist(id: id)
                                }
                            }
                        }
                    } header: {
                        HStack {
                            Text("自建歌单")
                            Spacer()
                            Button {
                                newPlaylistName = ""
                                showNewPlaylistAlert = true
                            } label: {
                                Image(systemName: "plus.circle.fill")
                                    .foregroundStyle(BrandTheme.accent)
                            }
                        }
                    }

                    // Audiobook & Settings
                    Section("账号与设置") {
                        NavigationLink {
                            SettingsView()
                        } label: {
                            mineRow(
                                icon: "gearshape.fill",
                                color: .gray,
                                title: "全局设置与账号管理",
                                trailing: biliService.isLoggedIn || absService.isConfigured ? "已配服务" : ""
                            )
                        }
                    }

                    Section {
                        Color.clear.frame(height: 60).listRowBackground(Color.clear)
                    }
                }
                .scrollContentBackground(.hidden)
                .refreshable { await appState.loadPlexPlaylists() }
            }
            .navigationTitle("我的")
            .task { await appState.loadPlexPlaylists() }
            .alert("新建自建歌单", isPresented: $showNewPlaylistAlert) {
                TextField("输入歌单名称", text: $newPlaylistName)
                Button("取消", role: .cancel) {}
                Button("创建") {
                    player.createLocalPlaylist(title: newPlaylistName)
                }
            }
        }
    }

    private var plexPlaylistSection: some View {
        Section("Plex 歌单") {
            if !appState.isPlexConfigured {
                Button("连接 Plex 查看歌单") { appState.showServerSetup = true }
            } else {
                if appState.isLoadingPlaylists {
                    ProgressView("正在加载 Plex 歌单…")
                } else if let error = appState.playlistLoadError {
                    Text(error).font(.footnote).foregroundStyle(.secondary)
                    Button("重试加载歌单") { Task { await appState.loadPlexPlaylists() } }
                } else if appState.playlists.isEmpty {
                    Text("当前 Plex 账号暂无音乐歌单").font(.footnote).foregroundStyle(.secondary)
                    Button("刷新歌单") { Task { await appState.loadPlexPlaylists() } }
                }

                ForEach(appState.playlists) { playlist in
                    NavigationLink {
                        PlexPlaylistDetailView(playlist: playlist)
                    } label: {
                        mineRow(icon: "music.note.list", color: .orange, title: playlist.title, trailing: "\(playlist.leafCount) 首")
                    }
                }
            }
        }
    }

    private func mineRow(icon: String, color: Color, title: String, trailing: String) -> some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(color.opacity(0.15))
                    .frame(width: 32, height: 32)
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(color)
            }
            Text(title)
                .font(.system(size: 15.5, weight: .medium))
            Spacer()
            if !trailing.isEmpty {
                Text(trailing)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct PlexPlaylistDetailView: View {
    let playlist: PlexPlaylist
    @State private var tracks: [PlexTrack] = []
    @State private var isLoading = false
    @State private var errorMessage: String?

    var body: some View {
        List {
            if isLoading && tracks.isEmpty {
                ProgressView("正在加载歌单…")
            }
            if let errorMessage {
                Text(errorMessage).font(.footnote).foregroundStyle(.secondary)
                Button("重试") { Task { await loadTracks() } }
            }
            if !tracks.isEmpty {
                PlaylistPlaybackActions(tracks: tracks)
                PlexPlaylistTrackRows(tracks: tracks)
            } else if !isLoading && errorMessage == nil {
                ContentUnavailableView("暂无曲目", systemImage: "music.note.list")
            }
        }
        .navigationTitle(playlist.title)
        .task(id: playlist.id) { await loadTracks() }
        .refreshable { await loadTracks() }
    }

    private func loadTracks() async {
        guard !isLoading else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            let fetched = try await PlexApiService.shared.fetchPlaylistTracks(playlistRatingKey: playlist.ratingKey)
            guard !Task.isCancelled else { return }
            tracks = fetched
        } catch {
            if !Task.isCancelled { errorMessage = error.localizedDescription }
        }
    }
}

private struct FavoritesListView: View {
    @EnvironmentObject private var player: AudioPlayerEngine

    var body: some View {
        List {
            if player.favoriteTracks.isEmpty {
                ContentUnavailableView("暂无收藏歌曲", systemImage: "heart.slash", description: Text("在播放页或歌曲菜单点击收藏即可添加到这里"))
            } else {
                PlaylistPlaybackActions(tracks: player.favoriteTracks)
                ForEach(Array(player.favoriteTracks.enumerated()), id: \.element.id) { idx, track in
                    TrackRowView(track: track, indexNumber: idx + 1) {
                        player.play(tracks: player.favoriteTracks, startIndex: idx)
                    }
                }
            }
        }
        .navigationTitle("我喜欢的音乐")
    }
}

private struct LocalPlaylistDetailView: View {
    let playlistID: String
    @EnvironmentObject private var player: AudioPlayerEngine
    @State private var syncStatus: String?
    @State private var isUpdating = false

    private var playlist: LocalPlaylist? { player.localPlaylists.first { $0.id == playlistID } }

    var body: some View {
        List {
            if let syncStatus { Text(syncStatus).font(.footnote).foregroundStyle(.secondary) }
            if isUpdating { ProgressView("正在更新歌单…") }
            if let playlist, !playlist.tracks.isEmpty {
                PlaylistPlaybackActions(tracks: playlist.tracks)
                ForEach(playlist.tracks.indices, id: \.self) { idx in
                    TrackRowView(track: playlist.tracks[idx], indexNumber: idx + 1) {
                        player.play(tracks: playlist.tracks, startIndex: idx)
                    }
                }
            } else {
                ContentUnavailableView("歌单暂无歌曲", systemImage: "music.note")
            }
        }
        .navigationTitle(playlist?.title ?? "自建歌单")
        .toolbar {
            if OnlinePlaylistProvider.source(for: playlist?.sourceUrl) != nil {
                Button("更新歌单", systemImage: "arrow.clockwise") { Task { await syncPlaylist() } }
                    .disabled(isUpdating)
            }
        }
        .refreshable { await syncPlaylist() }
    }

    private func syncPlaylist() async {
        guard !isUpdating, let (provider, id) = OnlinePlaylistProvider.source(for: playlist?.sourceUrl) else { return }
        isUpdating = true
        syncStatus = nil
        defer { isUpdating = false }
        do {
            let result = try await provider.fetch(id: id)
            guard playlist != nil, !Task.isCancelled else { return }
            player.importPublicPlaylist(title: result.title, tracks: result.tracks, source: provider.link(for: id))
            syncStatus = "已更新 \(result.tracks.count) 首"
        } catch {
            if !Task.isCancelled { syncStatus = error.localizedDescription }
        }
    }
}

private struct PlexPlaylistTrackRows: View {
    let tracks: [PlexTrack]
    @State private var visibleCount = 60

    var body: some View {
        ForEach(Array(tracks.prefix(visibleCount).enumerated()), id: \.offset) { offset, track in
            TrackRowView(track: track, indexNumber: offset + 1, showArtwork: false) {
                AudioPlayerEngine.shared.play(tracks: tracks, startIndex: offset)
            }
        }
        if tracks.count > visibleCount {
            Button("加载更多（\(visibleCount)/\(tracks.count) 首）") {
                visibleCount += 60
            }
        }
    }
}
