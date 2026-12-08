import SwiftUI
import UIKit

struct SettingsView: View {
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var biliService: BilibiliService
    @EnvironmentObject private var absService: AudiobookshelfService
    @EnvironmentObject private var musicOps: MusicOpsService
    @AppStorage(PreferencesStore.Key.preloadPlexTrackBeforePlayback) private var preloadPlexTrack = false

    @State private var filterLive: Bool = PreferencesStore.shared.bool(forKey: PreferencesStore.Key.filterLive, defaultValue: true)
    @State private var filterCover: Bool = PreferencesStore.shared.bool(forKey: PreferencesStore.Key.filterCover, defaultValue: false)
    @State private var customKeywords: [String] = PreferencesStore.shared.loadCustomFilterKeywords()
    @State private var newKeywordInput: String = ""
    @State private var alternateIcon = UIApplication.shared.alternateIconName ?? "default"
    @State private var iconError: String?

    private var versionString: String {
        let ver = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1.0"
        let code = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1000001"
        return "v\(ver) (\(code))"
    }

    var body: some View {
        ZStack {
            AmbientBackdropView()

            Form {
                // 1. Services & Accounts
                Section("曲库与账号") {
                    NavigationLink {
                        MusicPlaylistImportView()
                    } label: {
                        Label("网易云与 QQ 音乐歌单", systemImage: "music.note.list")
                    }
                    Button {
                        appState.showServerSetup = true
                    } label: {
                        HStack {
                            Label("Plex 媒体服务器", systemImage: "server.rack")
                            Spacer()
                            Text(appState.isPlexConfigured ? appState.plexConfig.serverName : "未连接")
                                .foregroundStyle(.secondary)
                        }
                    }

                    NavigationLink {
                        BiliLoginView()
                    } label: {
                        HStack {
                            Label("B 站听书账号", systemImage: "tv")
                            Spacer()
                            Text(biliService.isLoggedIn ? biliService.profile.uname : "游客模式")
                                .foregroundStyle(.secondary)
                        }
                    }

                    NavigationLink {
                        AbsServerConfigView()
                    } label: {
                        HStack {
                            Label("自建听书服务器 (ABS)", systemImage: "books.vertical")
                            Spacer()
                            Text(absService.isConfigured ? absService.config.username : "未连接")
                                .foregroundStyle(.secondary)
                        }
                    }

                    NavigationLink {
                        MusicOpsConfigView()
                    } label: {
                        HStack {
                            Label("MusicOps 自动入库", systemImage: "arrow.down.circle")
                            Spacer()
                            Text(musicOps.config.enabled ? "已启用" : "未启用")
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                Section("同步") {
                    NavigationLink {
                        LibrarySyncView()
                    } label: {
                        Label("跨设备同步", systemImage: "arrow.triangle.2.circlepath")
                    }
                }

                Section {
                    Toggle("Plex 缓存整首再播放", isOn: $preloadPlexTrack)
                } header: {
                    Text("播放缓冲")
                } footer: {
                    Text("播放 Plex 直放歌曲前，先临时缓存整首原音质音频。弱网时开播会更慢。")
                }

                // 2. Track Version Filter (LIVE / Cover / Custom Keywords — 1:1 parity with HarmonyOS)
                Section {
                    Toggle("过滤 LIVE 现场版（保留 Feat 合唱）", isOn: $filterLive)
                        .onChange(of: filterLive) { _, v in
                            PreferencesStore.shared.setBool(v, forKey: PreferencesStore.Key.filterLive)
                        }
                    Toggle("过滤 Cover / 翻唱版本", isOn: $filterCover)
                        .onChange(of: filterCover) { _, v in
                            PreferencesStore.shared.setBool(v, forKey: PreferencesStore.Key.filterCover)
                        }

                    HStack(spacing: 8) {
                        TextField("自定义屏蔽词（逗号分隔，如 DJ,伴奏）", text: $newKeywordInput)
                            .submitLabel(.done)
                            .onSubmit { addCustomKeywords() }
                        Button("添加") { addCustomKeywords() }
                            .font(.subheadline.bold())
                            .foregroundStyle(BrandTheme.accent)
                    }

                    if !customKeywords.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(customKeywords, id: \.self) { kw in
                                    HStack(spacing: 4) {
                                        Text(kw).font(.caption.weight(.medium))
                                        Button {
                                            customKeywords.removeAll(where: { $0 == kw })
                                            PreferencesStore.shared.saveCustomFilterKeywords(customKeywords)
                                        } label: {
                                            Image(systemName: "xmark.circle.fill").font(.caption)
                                        }
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(Capsule().fill(BrandTheme.accentSoft))
                                    .foregroundStyle(BrandTheme.accent)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    }
                } header: {
                    Text("曲目版本过滤")
                } footer: {
                    Text("主动搜索包含对应关键词时将自动放行，不会误屏蔽。")
                }

                if UIApplication.shared.supportsAlternateIcons {
                    Section("外观") {
                        Picker("应用图标", selection: $alternateIcon) {
                            Text("默认").tag("default")
                            Text("夜间唱片").tag("AppIconNight")
                        }
                        .onChange(of: alternateIcon) { _, value in
                            let name = value == "default" ? nil : value
                            guard UIApplication.shared.alternateIconName != name else { return }
                            Task {
                                do { try await UIApplication.shared.setAlternateIconName(name) }
                                catch {
                                    alternateIcon = UIApplication.shared.alternateIconName ?? "default"
                                    iconError = error.localizedDescription
                                }
                            }
                        }
                    }
                }

                // 3. About
                Section("关于宇宙音乐") {
                    HStack {
                        Text("应用版本")
                        Spacer()
                        Text(versionString).foregroundStyle(.secondary)
                    }
                    HStack {
                        Text("包标识")
                        Spacer()
                        Text("com.iamorange.yuzhouyinyue")
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .scrollContentBackground(.hidden)
        }
        .navigationTitle("设置")
        .onAppear {
            filterLive = PreferencesStore.shared.bool(forKey: PreferencesStore.Key.filterLive, defaultValue: true)
            filterCover = PreferencesStore.shared.bool(forKey: PreferencesStore.Key.filterCover)
            customKeywords = PreferencesStore.shared.loadCustomFilterKeywords()
        }
        .alert("无法切换图标", isPresented: Binding(get: { iconError != nil }, set: { if !$0 { iconError = nil } })) {
            Button("好", role: .cancel) { iconError = nil }
        } message: {
            Text(iconError ?? "")
        }
    }

    private func addCustomKeywords() {
        let added = TrackVersionFilter.splitKeywordInput(newKeywordInput)
        guard !added.isEmpty else { return }
        var seen = Set(customKeywords.map { $0.lowercased() })
        for kw in added where !seen.contains(kw.lowercased()) {
            seen.insert(kw.lowercased())
            customKeywords.append(kw)
        }
        PreferencesStore.shared.saveCustomFilterKeywords(customKeywords)
        newKeywordInput = ""
    }
}

// MARK: - Bilibili QR & Cookie Login View

struct BiliLoginView: View {
    @EnvironmentObject private var biliService: BilibiliService

    @State private var loginTab: Int = 0 // 0=扫码, 1=Cookie
    @State private var qrSession: BiliQrSession?
    @State private var qrStatusText: String = "点击下方按钮获取 B 站登录二维码"
    @State private var isPolling: Bool = false
    @State private var cookieInput: String = ""
    @State private var cookieStatus: String = ""

    var body: some View {
        ZStack {
            AmbientBackdropView()

            Form {
                if biliService.isLoggedIn {
                    Section("当前账号") {
                        HStack(spacing: 12) {
                            AsyncArtworkView(urlString: biliService.profile.face, cornerRadius: 24, placeholderSymbol: "person.fill")
                                .frame(width: 48, height: 48)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(biliService.profile.uname).font(.headline)
                                Text("Lv.\(biliService.profile.level) · \(biliService.profile.vipLabel)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Button("退出 B 站账号", role: .destructive) {
                            biliService.logout()
                        }
                    }
                }

                Section {
                    Picker("登录方式", selection: $loginTab) {
                        Text("扫码登录").tag(0)
                        Text("Cookie 导入").tag(1)
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                }

                if loginTab == 0 {
                    Section("哔哩哔哩 App 扫码") {
                        VStack(spacing: 14) {
                            if let qr = qrSession {
                                QRCodeImageView(content: qr.url, size: 196)
                                    .padding(12)
                                    .background(RoundedRectangle(cornerRadius: 16).fill(Color.white))
                            }
                            Text(qrStatusText)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                            Button("生成 / 刷新二维码") {
                                Task { await startQrFlow() }
                            }
                            .buttonStyle(LiquidGlassCapsuleButtonStyle(accent: true))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                    }
                } else {
                    Section("Cookie 导入") {
                        TextField("粘贴包含 SESSDATA 的 B 站 Cookie", text: $cookieInput, axis: .vertical)
                            .lineLimit(3...6)
                        Button("验证并登录") {
                            Task {
                                let ok = await biliService.loginWithCookie(cookieInput)
                                cookieStatus = ok ? "登录成功，已同步 B 站账号" : "Cookie 无效或已过期"
                                if ok { cookieInput = "" }
                            }
                        }
                        .buttonStyle(LiquidGlassCapsuleButtonStyle(accent: true))
                        .listRowBackground(Color.clear)
                        if !cookieStatus.isEmpty {
                            Text(cookieStatus).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
        }
        .navigationTitle("B 站账号")
        .onDisappear { isPolling = false }
    }

    private func startQrFlow() async {
        isPolling = false
        qrStatusText = "正在生成二维码..."
        guard let session = await biliService.generateQrSession() else {
            qrStatusText = "获取二维码失败，请检查网络"
            return
        }
        qrSession = session
        qrStatusText = "请打开哔哩哔哩 App 扫一扫上方二维码"
        isPolling = true
        while isPolling {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard isPolling else { break }
            let res = await biliService.pollQrSession(qrcodeKey: session.qrcodeKey)
            qrStatusText = res.message
            if res.code == 0 || res.code == 86038 {
                isPolling = false
                break
            }
        }
    }
}

// MARK: - Self-Hosted Audiobookshelf Server Config View

struct AbsServerConfigView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var absService: AudiobookshelfService

    @State private var authTab: Int = 0
    @State private var serverUrl: String = ""
    @State private var username: String = ""
    @State private var password: String = ""
    @State private var apiToken: String = ""
    @State private var isLoading: Bool = false
    @State private var statusMsg: String = ""

    var body: some View {
        ZStack {
            AmbientBackdropView()

            Form {
                Section {
                    Picker("认证方式", selection: $authTab) {
                        Text("账号密码登录").tag(0)
                        Text("API Token 登录").tag(1)
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                }

                Section("服务器连接（兼容汤圆听书 / ABS）") {
                    TextField("服务器地址，如 http://192.168.1.10:13378", text: $serverUrl)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    if authTab == 0 {
                        TextField("用户名", text: $username)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        SecureField("密码（无密码可留空）", text: $password)
                    } else {
                        SecureField("API Token", text: $apiToken)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                    Button {
                        Task { await connect() }
                    } label: {
                        HStack {
                            Spacer()
                            if isLoading { ProgressView().tint(.white) }
                            Text(isLoading ? "正在连接..." : "登录并同步有声书库")
                            Spacer()
                        }
                    }
                    .buttonStyle(LiquidGlassCapsuleButtonStyle(accent: true))
                    .disabled(isLoading)
                    .listRowBackground(Color.clear)

                    if !statusMsg.isEmpty {
                        Text(statusMsg).font(.footnote).foregroundStyle(.secondary)
                    }
                }

                if !absService.libraries.isEmpty {
                    Section("切换默认有声书库") {
                        ForEach(absService.libraries) { lib in
                            Button {
                                absService.selectLibrary(lib)
                            } label: {
                                HStack {
                                    Text(lib.name).foregroundStyle(.primary)
                                    Spacer()
                                    if absService.config.selectedLibraryId == lib.id {
                                        Image(systemName: "checkmark.circle.fill").foregroundStyle(BrandTheme.accent)
                                    }
                                }
                            }
                        }
                    }
                }

                if absService.isConfigured {
                    Section {
                        Button("断开自建服务器", role: .destructive) {
                            absService.logout()
                            dismiss()
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
        }
        .navigationTitle("自建听书服务器")
        .onAppear {
            serverUrl = absService.config.serverUrl
            username = absService.config.username
        }
    }

    private func connect() async {
        isLoading = true
        defer { isLoading = false }
        let res: (Bool, String)
        if authTab == 0 {
            res = await absService.loginWithPassword(serverUrl: serverUrl, username: username, password: password)
        } else {
            res = await absService.loginWithToken(serverUrl: serverUrl, token: apiToken)
        }
        statusMsg = res.1
    }
}

// MARK: - MusicOps Automated Ingestion Config View

struct MusicOpsConfigView: View {
    @EnvironmentObject private var musicOps: MusicOpsService
    @State private var statusText: String = ""
    @State private var isTesting: Bool = false

    var body: some View {
        ZStack {
            AmbientBackdropView()

            Form {
                Section("服务开关") {
                    Toggle("启用 MusicOps 自动入库", isOn: $musicOps.config.enabled)
                    Toggle("Plex 未命中时自动投递下载", isOn: $musicOps.config.autoSubmitUnmatched)
                }

                Section("API 服务地址") {
                    TextField("MusicOps API 地址 (https://...)", text: $musicOps.config.serverUrl)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button {
                        Task {
                            isTesting = true
                            let summary = await musicOps.testConnection()
                            statusText = summary.ok
                                ? "\(summary.message)（活跃 \(summary.activeCount) · 排队 \(summary.queuedCount) · 完成 \(summary.finishedCount)）"
                                : summary.message
                            isTesting = false
                        }
                    } label: {
                        HStack {
                            Spacer()
                            if isTesting { ProgressView().tint(.white) }
                            Text(isTesting ? "正在测试..." : "测试连接与队列")
                            Spacer()
                        }
                    }
                    .buttonStyle(LiquidGlassCapsuleButtonStyle(accent: true))
                    .listRowBackground(Color.clear)

                    if !statusText.isEmpty {
                        Text(statusText).font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            .scrollContentBackground(.hidden)
        }
        .navigationTitle("MusicOps 自动入库")
    }
}
