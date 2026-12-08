import SwiftUI

struct SearchView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var player: AudioPlayerEngine
    @EnvironmentObject private var lxService: LxSourceService

    @State private var query: String = ""
    @State private var selectedSource: String
    @State private var resultTab: Int = 0 // 0=歌曲, 1=专辑
    @State private var tracks: [PlexTrack] = []
    @State private var albums: [PlexAlbum] = []
    @State private var isSearching: Bool = false
    @State private var searchTask: Task<Void, Never>?

    init(initialSource: String = "all") {
        _selectedSource = State(initialValue: initialSource)
    }

    private let sourceOptions: [(key: String, label: String)] = [
        ("all", "聚合"),
        ("plex", "Plex"),
        ("tx", "QQ音乐"),
        ("wy", "网易云"),
        ("kg", "酷狗"),
        ("kw", "酷我")
    ]

    var body: some View {
        ZStack {
            AmbientBackdropView()

            VStack(spacing: 12) {
                // Search Bar + Source Pill
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("搜索歌曲或 Plex 专辑", text: $query)
                        .submitLabel(.search)
                        .onSubmit(startSearch)
                    if !query.isEmpty {
                        Button {
                            query = ""
                            startSearch()
                        } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        }
                    }
                    Button("搜索", action: startSearch)
                    .font(.subheadline.bold())
                    .foregroundStyle(BrandTheme.accent)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .surfaceCard(radius: 20)
                .padding(.horizontal, 16)

                // Source Switcher
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(sourceOptions, id: \.key) { opt in
                            Button(opt.label) {
                                selectedSource = opt.key
                                startSearch()
                            }
                            .buttonStyle(LiquidGlassCapsuleButtonStyle(accent: selectedSource == opt.key))
                        }
                    }
                    .padding(.horizontal, 16)
                }

                // [歌曲 | 专辑] Switcher (exact parity with HarmonyOS)
                Picker("结果分类", selection: $resultTab) {
                    Text("歌曲 (\(tracks.count))").tag(0)
                    Text("专辑 (\(albums.count))").tag(1)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)

                if isSearching {
                    Spacer()
                    ProgressView("正在搜索...")
                    Spacer()
                } else if resultTab == 0 {
                    if tracks.isEmpty {
                        Spacer()
                        ContentUnavailableView(
                            query.isEmpty ? "开始搜索音乐" : "未找到匹配歌曲",
                            systemImage: "magnifyingglass",
                            description: Text("支持 Plex 本地无损曲库与全网多平台聚合搜索")
                        )
                        Spacer()
                    } else {
                        List {
                            ForEach(Array(tracks.enumerated()), id: \.element.id) { idx, track in
                                TrackRowView(track: track, indexNumber: idx + 1) {
                                    player.play(tracks: tracks, startIndex: idx)
                                }
                            }
                        }
                        .listStyle(.plain)
                        .scrollContentBackground(.hidden)
                    }
                } else {
                    if albums.isEmpty {
                        Spacer()
                        ContentUnavailableView("暂无专辑结果", systemImage: "square.stack")
                        Spacer()
                    } else {
                        List(albums) { album in
                            NavigationLink {
                                AlbumDetailView(album: album)
                            } label: {
                                HStack(spacing: 12) {
                                    AsyncArtworkView(urlString: album.thumb, cornerRadius: 10)
                                        .frame(width: 52, height: 52)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(album.title).font(.headline).lineLimit(1)
                                        Text("\(album.artistName)\(album.year > 0 ? " · \(album.year)" : "")")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                        .listStyle(.plain)
                        .scrollContentBackground(.hidden)
                    }
                }
            }
            .padding(.top, 8)
        }
        .navigationTitle("搜索")
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear { searchTask?.cancel() }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("完成") { dismiss() }
            }
        }
    }

    private func startSearch() {
        searchTask?.cancel()
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        tracks = []
        albums = []
        resultTab = 0
        guard !q.isEmpty else {
            isSearching = false
            return
        }
        isSearching = true
        let source = selectedSource
        searchTask = Task {
            let result = await runSearch(query: q, source: source)
            guard !Task.isCancelled else { return }
            tracks = result.tracks
            albums = result.albums
            isSearching = false
        }
    }

    private func runSearch(query q: String, source: String) async -> PlexSearchResult {
        let empty = PlexSearchResult(tracks: [], albums: [])
        if source == "plex" {
            return (try? await PlexApiService.shared.searchAll(query: q)) ?? empty
        } else if source == "all" {
            async let plexTask = PlexApiService.shared.searchAll(query: q)
            async let onlineTask = lxService.search(query: q, platform: "all")
            let plexRes = (try? await plexTask) ?? empty
            let onlineRes = await onlineTask
            return PlexSearchResult(tracks: plexRes.tracks + onlineRes.tracks, albums: plexRes.albums + onlineRes.albums)
        }
        return await lxService.search(query: q, platform: source)
    }
}
