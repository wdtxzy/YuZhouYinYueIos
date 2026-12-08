import SwiftUI
import WebKit

struct MusicPlaylistImportView: View {
    @EnvironmentObject private var player: AudioPlayerEngine
    @State private var provider = OnlinePlaylistProvider.netEase
    @State private var input = ""
    @State private var isImporting = false
    @State private var status = ""
    @State private var website: OnlinePlaylistProvider?

    var body: some View {
        Form {
            Section {
                Picker("平台", selection: $provider) {
                    ForEach(OnlinePlaylistProvider.allCases) { platform in
                        Text(platform.title).tag(platform)
                    }
                }
                Button("打开平台网页") { website = provider }
            } footer: {
                Text("数字 ID 使用所选平台。分享链接会自动识别平台。")
            }
            Section("导入公开歌单") {
                TextField("分享链接、分享文案或数字 ID", text: $input, axis: .vertical)
                    .lineLimit(1...4)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("导入到自建歌单", action: importPlaylist)
                    .disabled(input.isEmpty || isImporting)
                if isImporting { ProgressView() }
                if !status.isEmpty { Text(status).font(.footnote).foregroundStyle(.secondary) }
            }
        }
        .navigationTitle("平台歌单")
        .sheet(item: $website) { platform in
            NavigationStack {
                MusicProviderWebsite(provider: platform)
                    .navigationTitle(platform.title)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) { Button("完成") { website = nil } }
                        ToolbarItem(placement: .topBarTrailing) { Link("浏览器", destination: platform.site) }
                    }
            }
        }
    }

    private func importPlaylist() {
        let input = self.input
        let preferred = provider
        isImporting = true
        status = ""
        Task {
            defer { isImporting = false }
            do {
                let source = try await LxSourceService.shared.resolvePublicPlaylist(from: input, preferred: preferred)
                let result = try await source.provider.fetch(id: source.id)
                try Task.checkCancellation()
                provider = source.provider
                player.importPublicPlaylist(title: result.title, tracks: result.tracks, source: source.provider.link(for: source.id))
                status = "已导入 \(result.title)（\(result.tracks.count) 首）"
            } catch {
                status = error.localizedDescription
            }
        }
    }
}

private struct MusicProviderWebsite: UIViewRepresentable {
    let provider: OnlinePlaylistProvider

    func makeCoordinator() -> Coordinator { Coordinator(provider: provider) }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = context.coordinator
        view.load(URLRequest(url: provider.site))
        return view
    }

    func updateUIView(_ webView: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate {
        let provider: OnlinePlaylistProvider

        init(provider: OnlinePlaylistProvider) { self.provider = provider }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            guard let url = navigationAction.request.url, url.scheme?.lowercased() == "https",
                  let host = url.host?.lowercased() else { decisionHandler(.cancel); return }
            if navigationAction.targetFrame?.isMainFrame == false {
                decisionHandler(.allow)
                return
            }
            let hosts = provider == .netEase
                ? ["music.163.com", "passport.163.com", "reg.163.com", "y.music.163.com"]
                : ["y.qq.com", "i.y.qq.com", "graph.qq.com", "xui.ptlogin2.qq.com", "ssl.ptlogin2.qq.com", "open.weixin.qq.com"]
            guard hosts.contains(host) else { decisionHandler(.cancel); return }
            if navigationAction.targetFrame == nil {
                webView.load(navigationAction.request)
                decisionHandler(.cancel)
            } else {
                decisionHandler(.allow)
            }
        }
    }
}
