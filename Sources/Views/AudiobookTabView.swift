import SwiftUI

struct AudiobookTabView: View {
    @EnvironmentObject private var player: AudioPlayerEngine
    @EnvironmentObject private var biliService: BilibiliService
    @EnvironmentObject private var absService: AudiobookshelfService

    @State private var provider: String = PreferencesStore.shared.string(forKey: PreferencesStore.Key.audiobookProvider, defaultValue: "bili")
    @State private var activeCategory: BiliAudiobookCategory = BiliAudiobookCategory.all[0]
    @State private var subTab: Int = 0 // 0=发现, 1=书架, 2=B站收藏
    @State private var searchQuery: String = ""
    @State private var biliBooks: [BiliVideoItem] = []
    @State private var isLoadingBili: Bool = false
    @State private var favFolders: [BiliFavFolder] = []
    @State private var selectedFavFolderId: Int = 0
    @State private var favItems: [BiliVideoItem] = []

    // Chapter sheet
    @State private var selectedBiliDetail: BiliVideoDetail?
    @State private var selectedBookContextList: [BiliVideoItem] = []
    @State private var showChapterSheet: Bool = false

    // Audiobookshelf states
    @State private var absBooks: [AbsBookItem] = []
    @State private var absSearchQuery: String = ""
    @State private var isLoadingAbs: Bool = false
    @State private var selectedAbsDetail: AbsBookDetail?
    @State private var showAbsSheet: Bool = false
    @State private var showAbsConfigSheet: Bool = false
    @State private var isOpeningAbsBook = false
    @State private var absPlaybackError = ""

    private let bookColumns = [
        GridItem(.adaptive(minimum: 156, maximum: 220), spacing: 12)
    ]

    var body: some View {
        NavigationStack {
            ZStack {
                AmbientBackdropView()

                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        // Top Control Bar: 自动连播 + B站 / 自建服务器快速切换按钮 (1:1 parity with HarmonyOS)
                        HStack(spacing: 10) {
                            if provider == "bili" {
                                Button {
                                    biliService.continuousPlayEnabled.toggle()
                                } label: {
                                    HStack(spacing: 6) {
                                        Image(systemName: biliService.continuousPlayEnabled ? "repeat.circle.fill" : "repeat.circle")
                                            .foregroundStyle(biliService.continuousPlayEnabled ? BrandTheme.accent : .secondary)
                                        Text(biliService.continuousPlayEnabled ? "列表自动连播：开" : "列表自动连播：关")
                                            .font(.system(size: 12.5, weight: .semibold))
                                            .foregroundStyle(.primary)
                                    }
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 7)
                                    .surfaceCard(radius: 16)
                                }
                                .buttonStyle(.plain)
                            } else {
                                HStack(spacing: 6) {
                                    Image(systemName: "server.rack")
                                        .foregroundStyle(.green)
                                    Text(absService.config.selectedLibraryName.isEmpty ? "自建听书书库" : absService.config.selectedLibraryName)
                                        .font(.system(size: 12.5, weight: .semibold))
                                        .lineLimit(1)
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .surfaceCard(radius: 16)
                            }

                            Spacer()

                            // Symmetric B站 / 自建服务器 Quick Switcher
                            HStack(spacing: 4) {
                                providerPill(title: "B站", value: "bili")
                                providerPill(title: "自建服务器", value: "abs")
                            }
                            .padding(3)
                            .surfaceCard(radius: 18)
                        }

                        if provider == "bili" {
                            biliContentSection
                        } else {
                            absContentSection
                        }

                        Spacer().frame(height: 92)
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                }
                .refreshable {
                    if provider == "bili" {
                        await loadBiliCategory(activeCategory)
                    } else {
                        await loadAbsLibrary()
                    }
                }
            }
            .navigationTitle("听书")
            .task {
                if provider == "bili" && biliBooks.isEmpty {
                    await loadBiliCategory(activeCategory)
                }
                if provider == "abs" && absService.isConfigured && absBooks.isEmpty {
                    await loadAbsLibrary()
                }
            }
            .sheet(isPresented: $showChapterSheet) {
                if let detail = selectedBiliDetail {
                    BiliChapterSheetView(
                        detail: detail,
                        onPlayChapter: { chapterIndex, positionMs in
                            playBiliDetail(detail, startIndex: chapterIndex, positionMs: positionMs, listContext: selectedBookContextList)
                            showChapterSheet = false
                        }
                    )
                }
            }
            .sheet(isPresented: $showAbsSheet) {
                if let detail = selectedAbsDetail {
                    AbsBookDetailSheet(detail: detail, isOpening: isOpeningAbsBook, error: absPlaybackError) { bookTime in
                        Task {
                            guard !isOpeningAbsBook else { return }
                            isOpeningAbsBook = true
                            absPlaybackError = ""
                            defer { isOpeningAbsBook = false }
                            let session = await absService.openPlaySession(itemId: detail.item.id)
                            guard showAbsSheet, selectedAbsDetail?.item.id == detail.item.id else { return }
                            let tracks = absService.toPlexTracks(detail: detail, session: session)
                            guard !tracks.isEmpty else {
                                absPlaybackError = "服务器未返回可播放的音轨"
                                return
                            }
                            let position = detail.playbackPosition(at: bookTime, in: tracks)
                            player.play(tracks: tracks, startIndex: position.index, startPositionMs: position.positionMs)
                            showAbsSheet = false
                        }
                    }
                }
            }
            .sheet(isPresented: $showAbsConfigSheet) {
                NavigationStack {
                    AbsServerConfigView()
                }
            }
        }
    }

    private func providerPill(title: String, value: String) -> some View {
        let active = provider == value
        return Button {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                provider = value
                PreferencesStore.shared.setString(value, forKey: PreferencesStore.Key.audiobookProvider)
            }
            if value == "abs" && absService.isConfigured && absBooks.isEmpty {
                Task { await loadAbsLibrary() }
            }
        } label: {
            Text(title)
                .font(.system(size: 12, weight: active ? .bold : .medium))
                .foregroundStyle(active ? .white : .primary)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    Capsule().fill(active ? BrandTheme.accent : Color.clear)
                )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Bilibili Section

    @ViewBuilder
    private var biliContentSection: some View {
        // Sub-tabs: 发现 / 书架 / B站收藏
        Picker("听书分区", selection: $subTab) {
            Text("精选发现").tag(0)
            Text("我的书架 (\(biliService.bookshelf.count))").tag(1)
            Text("B站收藏").tag(2)
        }
        .pickerStyle(.segmented)
        .onChange(of: subTab) { _, next in
            if next == 2 && biliService.isLoggedIn && favFolders.isEmpty {
                Task { await loadBiliFavFolders() }
            }
        }

        if subTab == 0 {
            // Search or BV input
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("搜索有声书、评书或粘贴 BV 号", text: $searchQuery)
                    .submitLabel(.search)
                    .onSubmit {
                        Task { await performBiliSearch() }
                    }
                if !searchQuery.isEmpty {
                    Button {
                        searchQuery = ""
                        Task { await loadBiliCategory(activeCategory) }
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .surfaceCard(radius: 16)

            // Categories
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(BiliAudiobookCategory.all) { cat in
                        let isSelected = activeCategory.id == cat.id
                        Button(cat.label) {
                            activeCategory = cat
                            searchQuery = ""
                            Task { await loadBiliCategory(cat) }
                        }
                        .buttonStyle(LiquidGlassCapsuleButtonStyle(accent: isSelected))
                    }
                }
            }

            if isLoadingBili {
                HStack {
                    Spacer()
                    ProgressView("正在加载 B 站有声书...")
                        .padding(.vertical, 30)
                    Spacer()
                }
            } else {
                biliBookGrid(items: biliBooks)
            }
        } else if subTab == 1 {
            if biliService.bookshelf.isEmpty {
                emptyBox(icon: "books.vertical", title: "书架空空如也", subtitle: "打开任意有声书详情点击收藏即可加入书架")
            } else {
                biliBookGrid(items: biliService.bookshelf)
            }
        } else {
            if !biliService.isLoggedIn {
                emptyBox(icon: "qrcode", title: "未登录哔哩哔哩账号", subtitle: "前往「我的 -> 设置 -> B 站账号」扫码或 Cookie 登录后即可同步收藏夹")
            } else {
                if !favFolders.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(favFolders) { folder in
                                Button("\(folder.title) (\(folder.mediaCount))") {
                                    selectedFavFolderId = folder.id
                                    Task { favItems = await biliService.fetchFavFolderItems(mediaId: folder.id) }
                                }
                                .buttonStyle(LiquidGlassCapsuleButtonStyle(accent: selectedFavFolderId == folder.id))
                            }
                        }
                    }
                }
                biliBookGrid(items: favItems)
            }
        }
    }

    private func biliBookGrid(items: [BiliVideoItem]) -> some View {
        LazyVGrid(columns: bookColumns, spacing: 12) {
            ForEach(items) { book in
                VStack(alignment: .leading, spacing: 6) {
                    ZStack(alignment: .bottomTrailing) {
                        AsyncArtworkView(urlString: book.pic, cornerRadius: 12, placeholderSymbol: "headphones")
                            .aspectRatio(16 / 10, contentMode: .fill)
                            .clipped()

                        if book.durationSec > 0 {
                            Text(DurationFormatter.formatSeconds(book.durationSec))
                                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(Color.black.opacity(0.65)))
                                .padding(6)
                        }
                    }

                    Text(book.title)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .frame(minHeight: 34, alignment: .topLeading)

                    Text(book.author)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .padding(8)
                .surfaceCard(radius: 16)
                .onTapGesture {
                    Task {
                        if let detail = await biliService.fetchVideoDetail(bvid: book.bvid) {
                            selectedBiliDetail = detail
                            selectedBookContextList = items
                            showChapterSheet = true
                        }
                    }
                }
            }
        }
    }

    // MARK: - Self-Hosted Audiobookshelf Section

    @ViewBuilder
    private var absContentSection: some View {
        if !absService.isConfigured {
            VStack(spacing: 14) {
                Image(systemName: "books.vertical.circle.fill")
                    .font(.system(size: 46))
                    .foregroundStyle(BrandTheme.accent)
                Text("连接自建听书服务器")
                    .font(.title3.bold())
                Text("兼容 Audiobookshelf（与「汤圆听书」同协议），连接个人私有有声书库并支持多端云进度同步")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button("配置 Audiobookshelf 服务器") {
                    showAbsConfigSheet = true
                }
                .buttonStyle(LiquidGlassCapsuleButtonStyle(accent: true))
            }
            .frame(maxWidth: .infinity)
            .padding(28)
            .surfaceCard(radius: 20)
        } else {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("搜索自建有声书库", text: $absSearchQuery)
                    .submitLabel(.search)
                    .onSubmit {
                        Task { await performAbsSearch() }
                    }
                Button {
                    showAbsConfigSheet = true
                } label: {
                    Image(systemName: "gearshape.fill")
                        .foregroundStyle(BrandTheme.accent)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .surfaceCard(radius: 16)

            if isLoadingAbs {
                HStack {
                    Spacer()
                    ProgressView("正在加载自建书库...").padding(.vertical, 30)
                    Spacer()
                }
            } else if absBooks.isEmpty {
                emptyBox(icon: "book.closed", title: "暂无有声书", subtitle: "下拉刷新或切换服务器书库")
            } else {
                LazyVGrid(columns: bookColumns, spacing: 12) {
                    ForEach(absBooks) { book in
                        VStack(alignment: .leading, spacing: 6) {
                            AsyncArtworkView(urlString: book.coverUrl, cornerRadius: 12, placeholderSymbol: "book.fill")
                                .aspectRatio(1, contentMode: .fit)
                            Text(book.title)
                                .font(.system(size: 13.5, weight: .semibold))
                                .lineLimit(2)
                            Text(book.authorName.isEmpty ? "自建有声书" : book.authorName)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        .padding(8)
                        .surfaceCard(radius: 16)
                        .onTapGesture {
                            Task {
                                if let detail = await absService.fetchBookDetail(itemId: book.id) {
                                    absPlaybackError = ""
                                    selectedAbsDetail = detail
                                    showAbsSheet = true
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func emptyBox(icon: String, title: String, subtitle: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 36))
                .foregroundStyle(.secondary)
            Text(title).font(.headline)
            Text(subtitle)
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(32)
        .surfaceCard(radius: 18)
    }

    // MARK: - Actions

    private func loadBiliCategory(_ category: BiliAudiobookCategory) async {
        isLoadingBili = true
        defer { isLoadingBili = false }
        biliBooks = await biliService.fetchCategory(category)
    }

    private func performBiliSearch() async {
        guard !searchQuery.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        isLoadingBili = true
        defer { isLoadingBili = false }
        biliBooks = await biliService.searchAudiobooks(keyword: searchQuery)
    }

    private func loadBiliFavFolders() async {
        let folders = await biliService.fetchUserFavFolders()
        favFolders = folders
        if let first = folders.first {
            selectedFavFolderId = first.id
            favItems = await biliService.fetchFavFolderItems(mediaId: first.id)
        }
    }

    private func loadAbsLibrary() async {
        isLoadingAbs = true
        defer { isLoadingAbs = false }
        absBooks = await absService.fetchLibraryItems()
    }

    private func performAbsSearch() async {
        let q = absSearchQuery.trimmingCharacters(in: .whitespaces)
        if q.isEmpty {
            await loadAbsLibrary()
            return
        }
        isLoadingAbs = true
        defer { isLoadingAbs = false }
        absBooks = await absService.searchLibrary(query: q)
    }

    private func playBiliDetail(_ detail: BiliVideoDetail, startIndex: Int, positionMs: Int, listContext: [BiliVideoItem]) {
        var queue = detail.chapters.map {
            biliService.toChapterTrack(video: detail.video, chapter: $0, totalPages: detail.chapters.count)
        }
        // Append lazy placeholders for subsequent books when list continuous play is ON
        if biliService.continuousPlayEnabled,
           let curIdx = listContext.firstIndex(where: { $0.bvid == detail.video.bvid }) {
            let following = listContext.dropFirst(curIdx + 1)
            queue.append(contentsOf: following.map { biliService.toLazyBookStub(video: $0) })
        }
        player.play(tracks: queue, startIndex: startIndex, startPositionMs: positionMs)
    }
}

private struct BiliChapterSheetView: View {
    let detail: BiliVideoDetail
    let onPlayChapter: (Int, Int) -> Void

    @EnvironmentObject private var biliService: BilibiliService

    private var savedPosition: (index: Int, positionMs: Int)? {
        guard let progress = biliService.progressList.first(where: { $0.bvid == detail.video.bvid }),
              progress.positionMs > 0,
              let index = detail.chapters.firstIndex(where: { $0.cid == progress.cid }) else { return nil }
        if progress.durationMs > 0 && progress.positionMs >= progress.durationMs {
            return detail.chapters.indices.contains(index + 1) ? (index + 1, 0) : nil
        }
        return (index, progress.positionMs)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 12) {
                        AsyncArtworkView(urlString: detail.video.pic, cornerRadius: 12)
                            .frame(width: 84, height: 60)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(detail.video.title)
                                .font(.headline)
                                .lineLimit(2)
                            Text("\(detail.video.author) · 共 \(detail.chapters.count) 集")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    if let savedPosition {
                        Button("继续播放 · 第 \(savedPosition.index + 1) 集 \(DurationFormatter.formatMs(savedPosition.positionMs))") {
                            onPlayChapter(savedPosition.index, savedPosition.positionMs)
                        }
                        .buttonStyle(LiquidGlassCapsuleButtonStyle(accent: true))
                    }
                    HStack(spacing: 10) {
                        Button("从第 1 集播放") {
                            onPlayChapter(0, 0)
                        }
                        .buttonStyle(LiquidGlassCapsuleButtonStyle(accent: true))

                        Button(biliService.isInBookshelf(detail.video.bvid) ? "移出书架" : "加入书架") {
                            biliService.toggleBookshelf(detail.video)
                        }
                        .buttonStyle(LiquidGlassCapsuleButtonStyle(accent: false))
                    }
                    .listRowBackground(Color.clear)
                }

                Section("全部章节 (\(detail.chapters.count))") {
                    ForEach(Array(detail.chapters.enumerated()), id: \.element.id) { idx, ch in
                        Button {
                            onPlayChapter(idx, 0)
                        } label: {
                            HStack {
                                Text("\(ch.page).")
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                                    .frame(width: 28, alignment: .leading)
                                Text(ch.partTitle)
                                    .foregroundStyle(.primary)
                                    .lineLimit(2)
                                Spacer()
                                if ch.durationSec > 0 {
                                    Text(DurationFormatter.formatSeconds(ch.durationSec))
                                        .font(.caption.monospaced())
                                        .foregroundStyle(.tertiary)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("章节列表")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

private struct AbsBookDetailSheet: View {
    let detail: AbsBookDetail
    let isOpening: Bool
    let error: String
    let onPlay: (Double) -> Void

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 14) {
                        AsyncArtworkView(urlString: detail.item.coverUrl, cornerRadius: 12)
                            .frame(width: 72, height: 72)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(detail.item.title).font(.headline)
                            Text(detail.item.authorName).font(.subheadline).foregroundStyle(.secondary)
                            Text("\(detail.audioTracks.count) 段音频 · \(DurationFormatter.formatSeconds(Int(detail.item.duration)))")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                        }
                    }
                    if isOpening {
                        ProgressView("正在打开播放会话…")
                    } else {
                        if detail.resumeTime > 0 {
                            Button("继续播放 · \(DurationFormatter.formatSeconds(Int(detail.resumeTime)))") {
                                onPlay(detail.resumeTime)
                            }
                            .buttonStyle(LiquidGlassCapsuleButtonStyle(accent: true))
                        }
                        Button(detail.resumeTime > 0 ? "从头播放" : "开始播放有声书") {
                            onPlay(0)
                        }
                        .buttonStyle(LiquidGlassCapsuleButtonStyle(accent: detail.resumeTime == 0))
                    }
                    if !error.isEmpty {
                        Text(error).font(.footnote).foregroundStyle(.red)
                    }
                }
                if !detail.chapters.isEmpty {
                    Section("章节目录 (\(detail.chapters.count))") {
                        ForEach(detail.chapters) { ch in
                            Button {
                                onPlay(ch.start)
                            } label: {
                                HStack {
                                    Text(ch.title)
                                    Spacer()
                                    Text(DurationFormatter.formatSeconds(Int(ch.start)))
                                        .font(.caption.monospaced())
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .disabled(isOpening)
                        }
                    }
                }
            }
            .navigationTitle("有声书详情")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}
