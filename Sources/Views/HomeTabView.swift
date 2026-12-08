import SwiftUI

struct HomeTabView: View {
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var player: AudioPlayerEngine
    @EnvironmentObject private var localLibrary: LocalLibraryService
    @State private var chartCategory: MusicChart.Category = .hot

    private let gridColumns = [
        GridItem(.adaptive(minimum: 150, maximum: 220), spacing: 14)
    ]

    var body: some View {
        NavigationStack {
            ZStack {
                AmbientBackdropView()

                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 20) {
                        // Quick Search Pill
                        Button {
                            appState.openSearch()
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "magnifyingglass")
                                    .foregroundStyle(.secondary)
                                Text("搜索歌曲、专辑、歌手或全网聚合")
                                    .font(.system(size: 14.5))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Text("聚合")
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(BrandTheme.accent)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(Capsule().fill(BrandTheme.accentSoft))
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 11)
                            .surfaceCard(radius: 22)
                        }
                        .buttonStyle(.plain)

                        // Plex status prompt when skipped
                        if !appState.isPlexConfigured {
                            HStack(spacing: 14) {
                                Image(systemName: "server.rack")
                                    .font(.system(size: 26))
                                    .foregroundStyle(BrandTheme.accent)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("连接自建 Plex 无损曲库")
                                        .font(.headline)
                                    Text("登录后畅听个人 FLAC/ALAC 母带曲库与同步歌单")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button("登录") {
                                    appState.showServerSetup = true
                                }
                                .buttonStyle(LiquidGlassCapsuleButtonStyle(accent: true))
                            }
                            .padding(16)
                            .surfaceCard(radius: 18)
                        }

                        // Hero Recommendation Cards
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 14) {
                                HeroCardView(
                                    title: "为你推荐",
                                    subtitle: appState.recommendedTracks.isEmpty
                                        ? "探索你的私藏无损曲库"
                                        : "\(appState.recommendedTracks.count) 首精选 · 随机漫游",
                                    coverUrl: appState.recommendedTracks.first?.thumb ?? appState.albums.first?.thumb ?? "",
                                    gradientColors: [Color(red: 0.96, green: 0.22, blue: 0.44), Color(red: 0.42, green: 0.14, blue: 0.54)]
                                ) {
                                    if !appState.recommendedTracks.isEmpty {
                                        player.play(tracks: appState.recommendedTracks.shuffled(), startIndex: 0)
                                    } else if !localLibrary.tracks.isEmpty {
                                        player.play(tracks: localLibrary.tracks.shuffled(), startIndex: 0)
                                    } else {
                                        appState.openSearch()
                                    }
                                }

                                HeroCardView(
                                    title: "每日 30 首",
                                    subtitle: "按你的聆听偏好即时刷新",
                                    coverUrl: appState.recommendedTracks.dropFirst().first?.thumb ?? "",
                                    gradientColors: [Color(red: 0.12, green: 0.52, blue: 0.92), Color(red: 0.16, green: 0.24, blue: 0.56)]
                                ) {
                                    if !appState.recommendedTracks.isEmpty {
                                        player.play(tracks: appState.recommendedTracks, startIndex: 0)
                                    } else {
                                        appState.openSearch()
                                    }
                                }
                            }
                        }

                        VStack(alignment: .leading, spacing: 10) {
                            Text("实时榜单").font(.title3.bold())
                            Picker("榜单分类", selection: $chartCategory) {
                                ForEach(MusicChart.Category.allCases, id: \.self) { category in
                                    Text(category.rawValue).tag(category)
                                }
                            }
                            .pickerStyle(.segmented)

                            ForEach(MusicChart.catalog.filter { $0.category == chartCategory }) { chart in
                                NavigationLink {
                                    MusicChartView(chart: chart)
                                } label: {
                                    HStack {
                                        Label(chart.title, systemImage: "music.note.list")
                                        Spacer()
                                        Image(systemName: "chevron.right").font(.caption)
                                    }
                                    .padding(12)
                                    .surfaceCard(radius: 14)
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        // Online Music Providers
                        VStack(alignment: .leading, spacing: 12) {
                            Text("按平台搜索")
                                .font(.title3.bold())
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 12) {
                                    ForEach(LxSourceService.searchProviders) { provider in
                                        Button {
                                            appState.openSearch(source: provider.id)
                                        } label: {
                                            VStack(alignment: .leading, spacing: 6) {
                                                Spacer()
                                                Text(provider.title)
                                                    .font(.system(size: 16, weight: .bold))
                                                    .foregroundStyle(.white)
                                            }
                                            .frame(width: 152, height: 92, alignment: .bottomLeading)
                                            .padding(14)
                                            .background(
                                                RoundedRectangle(cornerRadius: 18, style: .continuous)
                                                    .fill(LinearGradient(
                                                        colors: [
                                                            BrandTheme.color(hex: provider.colorHexStart),
                                                            BrandTheme.color(hex: provider.colorHexEnd)
                                                        ],
                                                        startPoint: .topLeading,
                                                        endPoint: .bottomTrailing
                                                    ))
                                            )
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        }

                        // Recommended Tracks Preview
                        if !appState.recommendedTracks.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                HStack {
                                    Text("猜你喜欢")
                                        .font(.title3.bold())
                                    Spacer()
                                    Button("播放全部") {
                                        player.play(tracks: appState.recommendedTracks, startIndex: 0)
                                    }
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(BrandTheme.accent)
                                }

                                VStack(spacing: 2) {
                                    ForEach(Array(appState.recommendedTracks.prefix(8).enumerated()), id: \.element.id) { idx, track in
                                        TrackRowView(track: track) {
                                            player.play(tracks: appState.recommendedTracks, startIndex: idx)
                                        }
                                        if idx < min(7, appState.recommendedTracks.count - 1) {
                                            Divider().padding(.leading, 58)
                                        }
                                    }
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .surfaceCard(radius: 18)
                            }
                        }

                        // Recently Added Albums Grid
                        if !appState.albums.isEmpty {
                            VStack(alignment: .leading, spacing: 12) {
                                Text("最近入库专辑")
                                    .font(.title3.bold())

                                LazyVGrid(columns: gridColumns, spacing: 16) {
                                    ForEach(appState.albums) { album in
                                        NavigationLink {
                                            AlbumDetailView(album: album)
                                        } label: {
                                            VStack(alignment: .leading, spacing: 6) {
                                                AsyncArtworkView(urlString: album.thumb, cornerRadius: 14)
                                                    .aspectRatio(1, contentMode: .fit)
                                                    .shadow(color: Color.black.opacity(0.08), radius: 8, x: 0, y: 4)
                                                Text(album.title)
                                                    .font(.system(size: 14, weight: .semibold))
                                                    .foregroundStyle(.primary)
                                                    .lineLimit(1)
                                                Text(album.artistName)
                                                    .font(.caption)
                                                    .foregroundStyle(.secondary)
                                                    .lineLimit(1)
                                            }
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        } else if appState.isLoadingLibrary {
                            HStack {
                                Spacer()
                                ProgressView("正在加载曲库...")
                                    .padding(.vertical, 32)
                                Spacer()
                            }
                        } else if !appState.libraryError.isEmpty {
                            Text(appState.libraryError)
                                .font(.footnote)
                                .foregroundStyle(.red)
                                .padding(14)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .surfaceCard(radius: 14)
                        }

                        Spacer().frame(height: 92)
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                }
                .refreshable {
                    await appState.loadPlexLibrary()
                }
            }
            .navigationTitle("宇宙音乐")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        appState.openSearch()
                    } label: {
                        Image(systemName: "magnifyingglass")
                            .fontWeight(.semibold)
                    }
                }
            }
        }
    }
}

private struct HeroCardView: View {
    let title: String
    let subtitle: String
    let coverUrl: String
    let gradientColors: [Color]
    let onPlay: () -> Void

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            LinearGradient(colors: gradientColors, startPoint: .topLeading, endPoint: .bottomTrailing)

            if !coverUrl.isEmpty {
                AsyncArtworkView(urlString: coverUrl, cornerRadius: 0)
                    .frame(width: 268, height: 152)
                    .opacity(0.32)
                    .blur(radius: 16)
            }

            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(title)
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(.white)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.86))
                }
                Spacer()
                ZStack {
                    Circle()
                        .fill(Color.white.opacity(0.24))
                        .frame(width: 44, height: 44)
                    Image(systemName: "play.fill")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.white)
                        .offset(x: 1.5)
                }
            }
            .padding(18)
        }
        .frame(width: 268, height: 152)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .shadow(color: gradientColors[0].opacity(0.28), radius: 14, x: 0, y: 8)
        .onTapGesture(perform: onPlay)
    }
}
