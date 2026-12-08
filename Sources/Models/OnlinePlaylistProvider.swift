import Foundation

struct OnlinePlaylistSource: Equatable {
    let provider: OnlinePlaylistProvider
    let id: String
}

enum OnlinePlaylistProvider: String, CaseIterable, Identifiable {
    case netEase, qqMusic
    var id: Self { self }
    var title: String { self == .netEase ? "网易云音乐" : "QQ 音乐" }
    var site: URL { URL(string: self == .netEase ? "https://music.163.com/" : "https://y.qq.com/")! }

    func playlistID(from value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if let id = Self.numericID(trimmed) { return id }
        guard let url = URLComponents(string: trimmed), ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              url.user == nil, url.password == nil, url.port == nil,
              let host = url.host?.lowercased(), playlistHosts.contains(host) else { return nil }
        let pieces = url.path.split(separator: "/")
        switch self {
        case .netEase:
            if let fragment = url.fragment, let parts = URLComponents(string: fragment),
               parts.path.split(separator: "/").last == "playlist" {
                return Self.numericID(parts.queryItems?.first { $0.name == "id" }?.value)
            }
            guard pieces.contains("playlist") else { return nil }
            return Self.numericID(url.queryItems?.first { $0.name == "id" }?.value) ?? Self.numericID(pieces.last.map(String.init))
        case .qqMusic:
            if pieces.contains("playlist"), let last = pieces.last {
                let pathID = last.hasSuffix(".html") ? String(last.dropLast(5)) : String(last)
                if let id = Self.numericID(pathID) { return id }
            }
            guard pieces.contains("playlist") || pieces.contains("taoge") || pieces.last == "taoge.html" else { return nil }
            return Self.numericID(url.queryItems?.first { ["disstid", "id", "tid"].contains($0.name) }?.value)
        }
    }

    private static func numericID(_ text: String?) -> String? {
        guard let text, let id = Int(text), id > 0, text.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
        return String(id)
    }

    private var playlistHosts: Set<String> {
        switch self {
        case .netEase: return ["music.163.com", "y.music.163.com", "m.music.163.com"]
        case .qqMusic: return ["y.qq.com", "i.y.qq.com", "i2.y.qq.com"]
        }
    }

    private func isShortLink(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        switch self {
        case .netEase: return host == "163cn.tv" && !url.pathComponents.dropFirst().isEmpty
        case .qqMusic: return ["c.y.qq.com", "c6.y.qq.com"].contains(host) && url.path == "/base/fcgi-bin/u"
        }
    }

    static func resolveShareText(_ input: String, preferred: Self,
                                 redirect: (URL) async throws -> URL?) async throws -> OnlinePlaylistSource {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if let id = numericID(trimmed) { return OnlinePlaylistSource(provider: preferred, id: id) }

        let pattern = #/(?i)https?://[^\s<>"“”‘’「」『』【】《》（）〔〕，。；：！？、]+/#
        let urls = trimmed.matches(of: pattern).compactMap { match in
            URL(string: match.output.trimmingCharacters(in: CharacterSet(charactersIn: "[](){},.!;")))
        }
        for url in urls {
            if let (provider, id) = source(for: url.absoluteString) {
                return OnlinePlaylistSource(provider: provider, id: id)
            }
        }

        for url in urls {
            guard let provider = Self.allCases.first(where: { $0.isShortLink(url) }) else { continue }
            var next = url
            var visited = Set<URL>()
            for _ in 0..<5 {
                try Task.checkCancellation()
                if let id = provider.playlistID(from: next.absoluteString) {
                    return OnlinePlaylistSource(provider: provider, id: id)
                }
                guard var components = URLComponents(url: next, resolvingAgainstBaseURL: true),
                      let host = components.host?.lowercased(),
                      provider.isShortLink(next) || provider.playlistHosts.contains(host),
                      ["http", "https"].contains(components.scheme?.lowercased() ?? ""),
                      components.user == nil, components.password == nil, components.port == nil else { break }
                components.scheme = "https"
                guard let requestURL = components.url, visited.insert(requestURL).inserted,
                      let destination = try await redirect(requestURL) else { break }
                next = destination
            }
        }
        throw ShareLinkError.unrecognized
    }

    func link(for id: String) -> String {
        self == .netEase ? "https://music.163.com/playlist?id=\(id)" : "https://y.qq.com/n/ryqq/playlist/\(id)"
    }

    static func source(for link: String?) -> (Self, String)? {
        guard let link, URL(string: link)?.host != nil else { return nil }
        for provider in Self.allCases {
            if let id = provider.playlistID(from: link) { return (provider, id) }
        }
        return nil
    }

    private enum ShareLinkError: LocalizedError {
        case unrecognized

        var errorDescription: String? {
            "未识别到公开歌单。请检查分享内容，或粘贴浏览器打开后的歌单地址。"
        }
    }
}
