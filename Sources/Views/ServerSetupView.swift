import SwiftUI

struct ServerSetupView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var appState: AppState

    @State private var loginMode: Int = 0 // 0=账号密码, 1=手动Token
    @State private var accountLogin: String = ""
    @State private var accountPassword: String = ""
    @State private var twoFactorCode: String = ""
    @State private var customServerUrl: String = ""

    @State private var serverUrl: String = ""
    @State private var serverName: String = ""
    @State private var token: String = ""
    @State private var authToken: String = ""
    @State private var signedInUsername: String = ""
    @State private var signedInAvatarUrl: String = ""
    @State private var selectedServerClientId: String = ""
    @State private var selectedConnections: [PlexServerConnection] = []
    @State private var discoveredServers: [PlexDiscoveredServer] = []
    @State private var sections: [PlexLibrarySection] = []
    @State private var selectedKey: String = ""
    @State private var selectedTitle: String = ""

    @State private var statusMessage: String = ""
    @State private var isError: Bool = false
    @State private var isLoading: Bool = false

    var body: some View {
        ZStack {
            AmbientBackdropView()

            Form {
                Section {
                    Picker("登录方式", selection: $loginMode) {
                        Text("账号密码登录").tag(0)
                        Text("手动 Token 连接").tag(1)
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                }

                if loginMode == 0 {
                    Section("Plex 账号登录") {
                        TextField("Plex 邮箱 / 用户名", text: $accountLogin)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        SecureField("Plex 登录密码", text: $accountPassword)
                        TextField("两步验证码（未开启 2FA 请留空）", text: $twoFactorCode)
                            .keyboardType(.numberPad)
                        TextField("自定义服务器地址（留空自动测速发现）", text: $customServerUrl)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()

                        Button {
                            Task { await signInWithAccount() }
                        } label: {
                            HStack {
                                Spacer()
                                if isLoading { ProgressView().tint(.white) }
                                Text(isLoading ? "正在登录与测速..." : "登录并搜索 Plex 服务器")
                                Spacer()
                            }
                        }
                        .buttonStyle(LiquidGlassCapsuleButtonStyle(accent: true))
                        .disabled(isLoading)
                        .listRowBackground(Color.clear)
                    }
                } else {
                    Section("手动 Token 连接") {
                        TextField("服务器地址，如 http://192.168.1.100:32400", text: $serverUrl)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        SecureField("X-Plex-Token", text: $token)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()

                        Button {
                            Task { await testManualConnection() }
                        } label: {
                            HStack {
                                Spacer()
                                if isLoading { ProgressView().tint(.white) }
                                Text(isLoading ? "正在测试连接..." : "测试连接并获取音乐库")
                                Spacer()
                            }
                        }
                        .buttonStyle(LiquidGlassCapsuleButtonStyle(accent: true))
                        .disabled(isLoading)
                        .listRowBackground(Color.clear)
                    }
                }

                if !statusMessage.isEmpty {
                    Section {
                        Text(statusMessage)
                            .font(.footnote)
                            .foregroundStyle(isError ? .red : .green)
                    }
                }

                if !discoveredServers.isEmpty {
                    Section("已发现的 Plex 服务器") {
                        ForEach(discoveredServers) { srv in
                            Button {
                                Task { await selectServer(srv) }
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(srv.name).font(.headline).foregroundStyle(.primary)
                                        Text(srv.preferredUri).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                    Spacer()
                                    if serverUrl == srv.preferredUri {
                                        Image(systemName: "checkmark.circle.fill").foregroundStyle(BrandTheme.accent)
                                    }
                                }
                            }
                        }
                    }
                }

                if !sections.isEmpty {
                    Section("选择默认音乐库") {
                        ForEach(sections) { sec in
                            Button {
                                selectedKey = sec.key
                                selectedTitle = sec.title
                            } label: {
                                HStack {
                                    Text(sec.title).foregroundStyle(.primary)
                                    Spacer()
                                    if selectedKey == sec.key {
                                        Image(systemName: "checkmark.circle.fill").foregroundStyle(BrandTheme.accent)
                                    }
                                }
                            }
                        }
                    }
                }

                Section {
                    Button {
                        saveAndClose()
                    } label: {
                        Text("完成并进入音乐库")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(LiquidGlassCapsuleButtonStyle(accent: true))
                    .disabled(serverUrl.trimmingCharacters(in: .whitespaces).isEmpty || token.trimmingCharacters(in: .whitespaces).isEmpty)
                    .listRowBackground(Color.clear)

                    if appState.isPlexConfigured {
                        Button("退出当前 Plex 账号", role: .destructive) {
                            PlexApiService.shared.clearConfig()
                            appState.refreshPlexConfigState()
                            dismiss()
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
        }
        .navigationTitle("登录 Plex")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("取消") { dismiss() }
            }
        }
        .onAppear {
            let cfg = PlexApiService.shared.getConfig()
            serverUrl = cfg.serverUrl
            serverName = cfg.serverName
            token = cfg.token
            authToken = cfg.authToken
            signedInUsername = cfg.username
            accountLogin = cfg.username
            selectedKey = cfg.selectedSectionKey
            selectedTitle = cfg.selectedSectionTitle
            selectedServerClientId = cfg.serverClientId
            selectedConnections = cfg.connections
        }
    }

    private func signInWithAccount() async {
        guard !accountLogin.trimmingCharacters(in: .whitespaces).isEmpty, !accountPassword.isEmpty else {
            isError = true
            statusMessage = "请输入 Plex 邮箱/用户名和密码"
            return
        }
        isLoading = true
        isError = false
        statusMessage = "正在登录 Plex 账号..."
        defer { isLoading = false }

        do {
            let user = try await PlexApiService.shared.signInWithCredentials(
                login: accountLogin,
                password: accountPassword,
                verificationCode: twoFactorCode
            )
            token = user.authToken
            authToken = user.authToken
            signedInUsername = user.username
            signedInAvatarUrl = user.thumb
            statusMessage = "欢迎 \(user.username)，正在发现并测速服务器..."

            let servers = await PlexApiService.shared.fetchDiscoveredServers(authToken: user.authToken)
            discoveredServers = servers
            let manual = PlexApiService.normalizeServerUrl(customServerUrl)
            if !manual.isEmpty {
                serverUrl = manual
                if let first = servers.first {
                    serverName = first.name
                    token = first.accessToken.isEmpty ? user.authToken : first.accessToken
                    selectedServerClientId = first.clientIdentifier
                    selectedConnections = first.connections
                }
                await loadSections(url: manual, accessToken: token)
            } else if let first = servers.first {
                await connectServer(first, cloudToken: user.authToken)
            } else {
                statusMessage = "账号登录成功，但未自动发现服务器，请填写自定义地址或切换手动模式"
            }
        } catch {
            isError = true
            statusMessage = error.localizedDescription
        }
    }

    private func selectServer(_ srv: PlexDiscoveredServer) async {
        isLoading = true
        defer { isLoading = false }
        await connectServer(srv, cloudToken: authToken.isEmpty ? token : authToken)
    }

    private func connectServer(_ srv: PlexDiscoveredServer, cloudToken: String) async {
        let srvTok = srv.accessToken.isEmpty ? cloudToken : srv.accessToken
        serverName = srv.name
        token = srvTok
        selectedServerClientId = srv.clientIdentifier
        selectedConnections = srv.connections
        statusMessage = "正在测速优选「\(srv.name)」最佳线路..."
        let best = await PlexApiService.shared.probeBestConnection(connections: srv.connections, token: srvTok)
        let targetUri = best.isEmpty ? srv.preferredUri : best
        serverUrl = targetUri
        await loadSections(url: targetUri, accessToken: srvTok)
    }

    private func testManualConnection() async {
        let clean = PlexApiService.normalizeServerUrl(serverUrl)
        guard !clean.isEmpty, !token.trimmingCharacters(in: .whitespaces).isEmpty else {
            isError = true
            statusMessage = "请填写服务器地址和 X-Plex-Token"
            return
        }
        serverUrl = clean
        isLoading = true
        isError = false
        statusMessage = "正在连接 Plex 服务器..."
        defer { isLoading = false }
        await loadSections(url: clean, accessToken: token.trimmingCharacters(in: .whitespaces))
    }

    private func loadSections(url: String, accessToken: String) async {
        let temp = PlexServerConfig(
            serverUrl: url,
            token: accessToken,
            clientId: PlexApiService.shared.getConfig().clientId,
            selectedSectionKey: selectedKey,
            selectedSectionTitle: selectedTitle,
            username: signedInUsername,
            serverName: serverName,
            avatarUrl: signedInAvatarUrl,
            authToken: authToken.isEmpty ? accessToken : authToken,
            serverClientId: selectedServerClientId,
            connections: selectedConnections
        )
        PlexApiService.shared.setConfig(temp, persist: false)
        do {
            let musicSecs = try await PlexApiService.shared.fetchMusicSections()
            sections = musicSecs
            if let first = musicSecs.first {
                selectedKey = first.key
                selectedTitle = first.title
                isError = false
                let mode = PlexApiService.shared.describeConnectionMode(uri: url)
                statusMessage = "已通过「\(mode)」连接成功，发现 \(musicSecs.count) 个音乐库"
            } else {
                isError = true
                statusMessage = "连接成功，但未找到音乐媒体库"
            }
        } catch {
            isError = true
            statusMessage = error.localizedDescription
        }
    }

    private func saveAndClose() {
        let finalCfg = PlexServerConfig(
            serverUrl: PlexApiService.normalizeServerUrl(serverUrl),
            token: token.trimmingCharacters(in: .whitespaces),
            clientId: PlexApiService.shared.getConfig().clientId,
            selectedSectionKey: selectedKey,
            selectedSectionTitle: selectedTitle,
            username: signedInUsername,
            serverName: serverName.isEmpty ? "Plex Server" : serverName,
            avatarUrl: signedInAvatarUrl,
            authToken: (authToken.isEmpty ? token : authToken).trimmingCharacters(in: .whitespaces),
            serverClientId: selectedServerClientId,
            connections: selectedConnections
        )
        PlexApiService.shared.setConfig(finalCfg, persist: true)
        appState.refreshPlexConfigState()
        appState.plexSetupSkipped = true
        Task { await appState.loadPlexLibrary() }
        dismiss()
    }
}
