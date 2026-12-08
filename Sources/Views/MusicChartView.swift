import SwiftUI

struct MusicChartView: View {
    let chart: MusicChart

    @EnvironmentObject private var player: AudioPlayerEngine
    @EnvironmentObject private var lx: LxSourceService
    @State private var tracks: [PlexTrack] = []
    @State private var isLoading = false
    @State private var loadError: String?
    @State private var nextPage: Int?
    @State private var failedPage = 1
    @State private var isSaving = false
    @State private var saveStatus: String?

    private var savesLoadedTracks: Bool { chart.provider == .kugou }

    var body: some View {
        List {
            if let saveStatus {
                Text(saveStatus).font(.footnote).foregroundStyle(.secondary)
            }
            if isLoading && tracks.isEmpty {
                ProgressView("正在获取榜单…")
            }
            if let loadError {
                Text(loadError).font(.footnote).foregroundStyle(.secondary)
                Button("重试") { Task { await load(page: failedPage) } }
                    .disabled(isLoading)
            }
            let displayedTracks = tracks
            if !displayedTracks.isEmpty {
                Section("歌单曲目") {
                    ForEach(Array(displayedTracks.enumerated()), id: \.offset) { index, track in
                        TrackRowView(track: track, indexNumber: index + 1) {
                            player.play(tracks: displayedTracks, startIndex: index)
                        }
                    }
                    if let nextPage {
                        Button(isLoading ? "正在加载…" : "加载更多") { Task { await load(page: nextPage) } }
                            .disabled(isLoading)
                    }
                    if chart.provider == .kugou, nextPage == nil,
                       let web = URL(string: "https://www.kugou.com/yy/rank/home/1-\(chart.remoteID).html") {
                        Link("在酷狗查看完整榜单", destination: web)
                    }
                }
            }
        }
        .navigationTitle(chart.title)
        .toolbar {
            if !tracks.isEmpty {
                Button(nextPage == nil && !savesLoadedTracks ? "播放全部" : "播放已加载曲目", systemImage: "play.fill") {
                    player.play(tracks: tracks)
                }
                Button(savesLoadedTracks ? "将已加载曲目存为歌单" : "保存为歌单", systemImage: "text.badge.plus") {
                    Task { await savePlaylist() }
                }
                    .disabled(isSaving || isLoading)
            }
        }
        .task { await load() }
        .refreshable { await load() }
    }

    private func savePlaylist() async {
        guard !isSaving, !tracks.isEmpty else { return }
        isSaving = true
        saveStatus = "正在保存歌单…"
        defer { isSaving = false }
        do {
            let allTracks = nextPage == nil || savesLoadedTracks ? tracks : try await lx.fetchChartPlaylist(chart)
            player.createLocalPlaylist(title: chart.title, initialTracks: allTracks)
            saveStatus = "已保存到「我的 → 自建歌单」，共 \(allTracks.count) 首"
        } catch {
            saveStatus = error.localizedDescription
        }
    }

    private func load(page: Int = 1) async {
        guard !isLoading else { return }
        isLoading = true
        loadError = nil
        defer { isLoading = false }
        do {
            let result = try await lx.fetchChart(chart, page: page)
            guard !Task.isCancelled else { return }
            if page == 1 { tracks = [] }
            var ids = Set(tracks.map(\.id))
            let additions = result.tracks.filter { ids.insert($0.id).inserted }
            tracks += additions
            nextPage = additions.isEmpty ? nil : result.nextPage
        }
        catch {
            if !Task.isCancelled {
                failedPage = page
                loadError = error.localizedDescription
            }
        }
    }
}
