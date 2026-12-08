import SwiftUI

struct LibrarySyncView: View {
    @AppStorage("webdavSnapshotURL") private var address = ""
    @AppStorage("webdavSnapshotUser") private var username = ""
    @State private var password = ""
    @State private var isSyncing = false
    @State private var status: String?

    var body: some View {
        Form {
            Section("iCloud") {
                Button("立即通过 iCloud 同步") { sync(.cloudKit) }
                    .disabled(isSyncing)
            }
            Section("WebDAV") {
                TextField("HTTPS JSON 文件地址", text: $address)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
                    .autocorrectionDisabled()
                TextField("用户名", text: $username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField("密码", text: $password)
                Button("立即通过 WebDAV 同步") {
                    guard let url = URL(string: address.trimmingCharacters(in: .whitespacesAndNewlines)) else {
                        status = "请填写 WebDAV 文件地址"
                        return
                    }
                    sync(.webDAV(url: url, username: username, password: password))
                }
                .disabled(isSyncing || address.isEmpty)
            }
            Section {
                if isSyncing { ProgressView("正在同步…") }
                if let status { Text(status).font(.footnote) }
            } footer: {
                Text("同步收藏、自建歌单、播放偏好和 B 站书架与进度。账号密码、服务器令牌和离线文件保存在本机。Audiobookshelf 进度由对应的听书服务器维护。")
            }
        }
        .navigationTitle("跨设备同步")
    }

    private func sync(_ backend: LibrarySyncService.Backend) {
        guard !isSyncing else { return }
        isSyncing = true
        status = nil
        Task {
            defer { isSyncing = false }
            do {
                try await LibrarySyncService.shared.synchronize(using: backend)
                status = "同步完成"
            } catch {
                status = error.localizedDescription
            }
        }
    }
}
