import CryptoKit
import Foundation

/// Full-featured Bilibili Audiobook / Podcast & Auth Service for iOS.
/// Supports WBI MD5 signing, guest buvid bootstrap, QR / Cookie login, category feeds,
/// BV/keyword search, multi-part & ugc_season chapters, user favorites, DASH audio stream resolution,
/// bookshelf, chapter resume progress, and list continuous playback.
@MainActor
final class BilibiliService: ObservableObject {
    static let shared = BilibiliService()

    @Published private(set) var profile: BiliUserProfile
    @Published private(set) var bookshelf: [BiliVideoItem]
    @Published private(set) var progressList: [BiliBookProgress]
    @Published var continuousPlayEnabled: Bool {
        didSet {
            PreferencesStore.shared.setBool(continuousPlayEnabled, forKey: PreferencesStore.Key.biliContinuousPlay)
        }
    }

    private var guestCookie: String = ""
    private var wbiImgKey: String = ""
    private var wbiSubKey: String = ""
    private var wbiFetchedAt: Date = .distantPast
    private var detailCache: [String: BiliVideoDetail] = [:]

    private let session: URLSession
    private static let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"
    private static let referer = "https://www.bilibili.com/"
    private static let wbiMixinTab: [Int] = [
        46, 47, 18, 2, 53, 8, 23, 32, 15, 50, 10, 31, 58, 3, 45, 35,
        27, 43, 5, 49, 33, 9, 42, 19, 29, 28, 14, 39, 12, 38, 41, 13,
        37, 48, 7, 16, 24, 55, 40, 61, 26, 17, 0, 1, 60, 51, 30, 4,
        22, 25, 54, 21, 56, 59, 6, 63, 57, 62, 11, 36, 20, 34, 44, 52
    ]

    private init() {
        let store = PreferencesStore.shared
        self.profile = store.loadCodable(BiliUserProfile.self, forKey: PreferencesStore.Key.biliProfile, defaultValue: .guest)
        self.bookshelf = store.loadCodable([BiliVideoItem].self, forKey: PreferencesStore.Key.biliBookshelf, defaultValue: [])
        self.progressList = store.loadCodable([BiliBookProgress].self, forKey: PreferencesStore.Key.biliProgress, defaultValue: [])
        self.continuousPlayEnabled = store.bool(forKey: PreferencesStore.Key.biliContinuousPlay, defaultValue: true)

        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 12
        self.session = URLSession(configuration: cfg)
    }

    var isLoggedIn: Bool {
        profile.isLogin && !profile.cookie.isEmpty
    }

    var activeCookie: String {
        isLoggedIn ? profile.cookie : guestCookie
    }

    func getStreamHeaders() -> [String: String] {
        var headers: [String: String] = [
            "User-Agent": Self.userAgent,
            "Referer": Self.referer,
            "Origin": "https://www.bilibili.com"
        ]
        if !activeCookie.isEmpty {
            headers["Cookie"] = activeCookie
        }
        return headers
    }

    // MARK: - HTTP & WBI Signing

    private func httpGet(_ urlStr: String, customCookie: String? = nil) async -> (Int, Data, HTTPURLResponse?) {
        guard let url = URL(string: urlStr) else { return (0, Data(), nil) }
        var req = URLRequest(url: url)
        req.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue(Self.referer, forHTTPHeaderField: "Referer")
        let cookieToUse = customCookie ?? activeCookie
        if !cookieToUse.isEmpty {
            req.setValue(cookieToUse, forHTTPHeaderField: "Cookie")
        }
        do {
            let (data, resp) = try await session.data(for: req)
            let http = resp as? HTTPURLResponse
            return (http?.statusCode ?? 0, data, http)
        } catch {
            return (0, Data(), nil)
        }
    }

    private func ensureGuestCookie() async {
        if !activeCookie.isEmpty { return }
        let (code, data, _) = await httpGet("https://api.bilibili.com/x/frontend/finger/spi", customCookie: "")
        if code == 200,
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let d = json["data"] as? [String: Any] {
            let b3 = d["b_3"] as? String ?? ""
            let b4 = d["b_4"] as? String ?? ""
            if !b3.isEmpty {
                guestCookie = b4.isEmpty ? "buvid3=\(b3)" : "buvid3=\(b3); buvid4=\(b4)"
            }
        }
    }

    private func ensureWbiKeys() async {
        if !wbiImgKey.isEmpty && !wbiSubKey.isEmpty && Date().timeIntervalSince(wbiFetchedAt) < 1800 {
            return
        }
        let (code, data, _) = await httpGet("https://api.bilibili.com/x/web-interface/nav")
        if code == 200,
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let d = json["data"] as? [String: Any],
           let wbi = d["wbi_img"] as? [String: Any] {
            wbiImgKey = extractKeyFromUrl(wbi["img_url"] as? String ?? "")
            wbiSubKey = extractKeyFromUrl(wbi["sub_url"] as? String ?? "")
            wbiFetchedAt = Date()
        }
    }

    private func extractKeyFromUrl(_ urlStr: String) -> String {
        guard let last = urlStr.split(separator: "/").last else { return "" }
        return String(last.split(separator: ".").first ?? "")
    }

    private func buildWbiSignedQuery(_ params: [String: String]) async -> String {
        await ensureWbiKeys()
        var merged = params
        merged["wts"] = String(Int(Date().timeIntervalSince1970))
        let sortedKeys = merged.keys.sorted()
        let filterChars = CharacterSet(charactersIn: "!'()*")
        let pairs: [String] = sortedKeys.map { k in
            let cleanedVal = (merged[k] ?? "").components(separatedBy: filterChars).joined()
            return "\(urlEncode(k))=\(urlEncode(cleanedVal))"
        }
        let query = pairs.joined(separator: "&")
        let rawKey = wbiImgKey + wbiSubKey
        guard rawKey.count >= 64 else { return query }
        let chars = Array(rawKey)
        let mixin = String(Self.wbiMixinTab.compactMap { $0 < chars.count ? chars[$0] : nil }.prefix(32))
        let md5 = md5Hex(query + mixin)
        return "\(query)&w_rid=\(md5)"
    }

    private func md5Hex(_ input: String) -> String {
        let digest = Insecure.MD5.hash(data: Data(input.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private func urlEncode(_ str: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return str.addingPercentEncoding(withAllowedCharacters: allowed) ?? str
    }

    // MARK: - QR & Cookie Auth

    func generateQrSession() async -> BiliQrSession? {
        let (code, data, _) = await httpGet("https://passport.bilibili.com/x/passport-login/web/qrcode/generate", customCookie: "")
        guard code == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let d = json["data"] as? [String: Any],
              let url = d["url"] as? String,
              let key = d["qrcode_key"] as? String else {
            return nil
        }
        return BiliQrSession(url: url, qrcodeKey: key)
    }

    func pollQrSession(qrcodeKey: String) async -> BiliQrPollResult {
        let urlStr = "https://passport.bilibili.com/x/passport-login/web/qrcode/poll?qrcode_key=\(urlEncode(qrcodeKey))"
        let (code, data, http) = await httpGet(urlStr, customCookie: "")
        guard code == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let d = json["data"] as? [String: Any] else {
            return BiliQrPollResult(code: -1, message: "轮询失败", cookie: "")
        }
        let status = d["code"] as? Int ?? -1
        let msg = d["message"] as? String ?? ""
        if status == 0 {
            var cookieParts: [String] = []
            if let httpResp = http, let fields = httpResp.allHeaderFields as? [String: String], let url = httpResp.url {
                let cookies = HTTPCookie.cookies(withResponseHeaderFields: fields, for: url)
                for c in cookies {
                    cookieParts.append("\(c.name)=\(c.value)")
                }
            }
            if let redirectUrl = d["url"] as? String, let comps = URLComponents(string: redirectUrl) {
                for item in comps.queryItems ?? [] {
                    if ["SESSDATA", "bili_jct", "DedeUserID", "DedeUserID__ckMd5"].contains(item.name),
                       let v = item.value, !v.isEmpty {
                        cookieParts.append("\(item.name)=\(v)")
                    }
                }
            }
            let cookieStr = cookieParts.joined(separator: "; ")
            if !cookieStr.isEmpty {
                _ = await loginWithCookie(cookieStr, method: "qr")
            }
            return BiliQrPollResult(code: 0, message: "扫码登录成功", cookie: cookieStr)
        }
        let friendly: String
        switch status {
        case 86101: friendly = "请使用哔哩哔哩 App 扫一扫二维码"
        case 86090: friendly = "已扫码，请在手机上点击确认登录"
        case 86038: friendly = "二维码已过期，请刷新"
        default: friendly = msg.isEmpty ? "等待扫码..." : msg
        }
        return BiliQrPollResult(code: status, message: friendly, cookie: "")
    }

    func loginWithCookie(_ rawCookie: String, method: String = "cookie") async -> Bool {
        var normalized = rawCookie.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: #"(?i)^Cookie:\s*"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"[\r\n]+"#, with: " ", options: .regularExpression)
        guard !normalized.isEmpty else { return false }
        if !normalized.contains("=") {
            normalized = "SESSDATA=\(normalized)"
        }
        let (code, data, _) = await httpGet("https://api.bilibili.com/x/web-interface/nav", customCookie: normalized)
        guard code == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let d = json["data"] as? [String: Any],
              (d["isLogin"] as? Bool) == true else {
            return false
        }
        if let wbi = d["wbi_img"] as? [String: Any] {
            wbiImgKey = extractKeyFromUrl(wbi["img_url"] as? String ?? "")
            wbiSubKey = extractKeyFromUrl(wbi["sub_url"] as? String ?? "")
            wbiFetchedAt = Date()
        }
        let vipType = d["vipType"] as? Int ?? 0
        let vipLabelObj = d["vip_label"] as? [String: Any]
        let vipText = (vipLabelObj?["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let levelInfo = d["level_info"] as? [String: Any]
        let nextProfile = BiliUserProfile(
            mid: d["mid"] as? Int ?? 0,
            uname: d["uname"] as? String ?? "B站用户",
            face: normalizeImageUrl(d["face"] as? String ?? ""),
            vipType: vipType,
            vipLabel: !vipText.isEmpty ? vipText : (vipType >= 2 ? "年度大会员" : (vipType == 1 ? "大会员" : "正式会员")),
            level: levelInfo?["current_level"] as? Int ?? 0,
            isLogin: true,
            cookie: normalized,
            loginMethod: method
        )
        profile = nextProfile
        PreferencesStore.shared.saveCodable(nextProfile, forKey: PreferencesStore.Key.biliProfile)
        return true
    }

    func logout() {
        profile = .guest
        PreferencesStore.shared.removeCodable(forKey: PreferencesStore.Key.biliProfile)
    }

    // MARK: - Search, Categories & Chapters

    func extractBvid(from input: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: #"BV[0-9A-Za-z]{10}"#),
              let match = regex.firstMatch(in: input, range: NSRange(input.startIndex..<input.endIndex, in: input)),
              let range = Range(match.range, in: input) else {
            return ""
        }
        return String(input[range])
    }

    func fetchCategory(_ category: BiliAudiobookCategory, page: Int = 1) async -> [BiliVideoItem] {
        await searchAudiobooks(keyword: category.query, page: page, order: category.order, categoryTag: category.label)
    }

    func searchAudiobooks(keyword: String, page: Int = 1, order: String = "totalrank", categoryTag: String = "") async -> [BiliVideoItem] {
        let q = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return [] }
        let directBvid = extractBvid(from: q)
        if !directBvid.isEmpty, let detail = await fetchVideoDetail(bvid: directBvid) {
            return [detail.video]
        }
        await ensureGuestCookie()
        let signed = await buildWbiSignedQuery([
            "search_type": "video",
            "keyword": q,
            "order": order,
            "page": "\(page)",
            "page_size": "20"
        ])
        var (code, data, _) = await httpGet("https://api.bilibili.com/x/web-interface/wbi/search/type?\(signed)")
        if code != 200 {
            let legacy = "https://api.bilibili.com/x/web-interface/search/type?search_type=video&keyword=\(urlEncode(q))&order=\(urlEncode(order))&page=\(page)"
            (code, data, _) = await httpGet(legacy)
        }
        guard code == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let d = json["data"] as? [String: Any],
              let list = d["result"] as? [[String: Any]] else {
            return []
        }
        var results: [BiliVideoItem] = []
        var seen = Set<String>()
        for it in list {
            let bvid = (it["bvid"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !bvid.isEmpty, !seen.contains(bvid) else { continue }
            seen.insert(bvid)
            results.append(BiliVideoItem(
                bvid: bvid,
                aid: it["aid"] as? Int ?? 0,
                cid: 0,
                title: stripHtmlTags(it["title"] as? String ?? ""),
                author: (it["author"] as? String ?? "B站UP主").trimmingCharacters(in: .whitespacesAndNewlines),
                mid: it["mid"] as? Int ?? 0,
                pic: normalizeImageUrl(it["pic"] as? String ?? ""),
                durationSec: parseDuration(it["duration"]),
                playCount: it["play"] as? Int ?? 0,
                desc: stripHtmlTags(it["description"] as? String ?? ""),
                partCount: 1,
                categoryTag: categoryTag.isEmpty ? (it["typename"] as? String ?? "有声书") : categoryTag
            ))
        }
        return results
    }

    func fetchVideoDetail(bvid: String) async -> BiliVideoDetail? {
        let clean = bvid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        if let cached = detailCache[clean] {
            return cached
        }
        await ensureGuestCookie()
        let (code, data, _) = await httpGet("https://api.bilibili.com/x/web-interface/view?bvid=\(urlEncode(clean))")
        guard code == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (json["code"] as? Int) == 0,
              let d = json["data"] as? [String: Any] else {
            return nil
        }
        let owner = d["owner"] as? [String: Any]
        let stat = d["stat"] as? [String: Any]
        let pages = d["pages"] as? [[String: Any]] ?? []
        var chapters: [BiliChapterItem] = pages.enumerated().map { idx, p in
            BiliChapterItem(
                cid: p["cid"] as? Int ?? 0,
                page: p["page"] as? Int ?? (idx + 1),
                partTitle: p["part"] as? String ?? "第 \(idx + 1) 集",
                durationSec: p["duration"] as? Int ?? 0,
                bvid: clean,
                cover: nil
            )
        }
        var seasonTitle: String? = nil
        var currentChapterIdx: Int? = nil
        if chapters.count <= 1,
           let ugcSeason = d["ugc_season"] as? [String: Any],
           let sections = ugcSeason["sections"] as? [[String: Any]] {
            var seasonEps: [BiliChapterItem] = []
            for sec in sections {
                let eps = sec["episodes"] as? [[String: Any]] ?? []
                for ep in eps {
                    let epBvid = ep["bvid"] as? String ?? clean
                    let epCid = ep["cid"] as? Int ?? 0
                    let arc = ep["arc"] as? [String: Any]
                    if epBvid == clean {
                        currentChapterIdx = seasonEps.count
                    }
                    seasonEps.append(BiliChapterItem(
                        cid: epCid,
                        page: seasonEps.count + 1,
                        partTitle: ep["title"] as? String ?? "第 \(seasonEps.count + 1) 集",
                        durationSec: arc?["duration"] as? Int ?? 0,
                        bvid: epBvid,
                        cover: normalizeImageUrl(arc?["pic"] as? String ?? "")
                    ))
                }
            }
            if seasonEps.count > 1 {
                chapters = seasonEps
                seasonTitle = ugcSeason["title"] as? String
            }
        }
        let video = BiliVideoItem(
            bvid: clean,
            aid: d["aid"] as? Int ?? 0,
            cid: d["cid"] as? Int ?? (chapters.first?.cid ?? 0),
            title: stripHtmlTags(d["title"] as? String ?? ""),
            author: owner?["name"] as? String ?? "B站UP主",
            mid: owner?["mid"] as? Int ?? 0,
            pic: normalizeImageUrl(d["pic"] as? String ?? ""),
            durationSec: d["duration"] as? Int ?? 0,
            playCount: stat?["view"] as? Int ?? 0,
            desc: stripHtmlTags(d["desc"] as? String ?? ""),
            partCount: max(1, chapters.count),
            categoryTag: d["tname"] as? String ?? "有声书"
        )
        let detail = BiliVideoDetail(
            video: video,
            chapters: chapters,
            seasonTitle: seasonTitle,
            currentChapterIndex: currentChapterIdx
        )
        detailCache[clean] = detail
        return detail
    }

    func fetchUserFavFolders() async -> [BiliFavFolder] {
        guard isLoggedIn, profile.mid > 0 else { return [] }
        let (code, data, _) = await httpGet("https://api.bilibili.com/x/v3/fav/folder/created/list-all?up_mid=\(profile.mid)")
        guard code == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let d = json["data"] as? [String: Any],
              let list = d["list"] as? [[String: Any]] else { return [] }
        return list.compactMap { f in
            guard let id = f["id"] as? Int, id > 0 else { return nil }
            return BiliFavFolder(
                id: id,
                title: f["title"] as? String ?? "默认收藏夹",
                mediaCount: f["media_count"] as? Int ?? 0,
                cover: normalizeImageUrl(f["cover"] as? String ?? "")
            )
        }
    }

    func fetchFavFolderItems(mediaId: Int, page: Int = 1) async -> [BiliVideoItem] {
        guard mediaId > 0 else { return [] }
        let (code, data, _) = await httpGet("https://api.bilibili.com/x/v3/fav/resource/list?media_id=\(mediaId)&pn=\(page)&ps=20&platform=web")
        guard code == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let d = json["data"] as? [String: Any],
              let medias = d["medias"] as? [[String: Any]] else { return [] }
        return medias.compactMap { m in
            guard let bvid = m["bvid"] as? String, !bvid.isEmpty else { return nil }
            let upper = m["upper"] as? [String: Any]
            let cnt = m["cnt_info"] as? [String: Any]
            return BiliVideoItem(
                bvid: bvid,
                aid: m["id"] as? Int ?? 0,
                cid: 0,
                title: stripHtmlTags(m["title"] as? String ?? ""),
                author: upper?["name"] as? String ?? "B站UP主",
                mid: upper?["mid"] as? Int ?? 0,
                pic: normalizeImageUrl(m["cover"] as? String ?? ""),
                durationSec: m["duration"] as? Int ?? 0,
                playCount: cnt?["play"] as? Int ?? 0,
                desc: m["intro"] as? String ?? "",
                partCount: max(1, m["page"] as? Int ?? 1),
                categoryTag: "B站收藏"
            )
        }
    }

    // MARK: - DASH Audio Stream Resolution

    func resolveAudioStream(bvid: String, cidInput: Int = 0) async -> BiliAudioStreamResult? {
        let clean = bvid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        var cid = cidInput
        if cid <= 0, let detail = await fetchVideoDetail(bvid: clean) {
            cid = detail.chapters.first?.cid ?? detail.video.cid
        }
        guard cid > 0 else { return nil }

        await ensureGuestCookie()
        let signed = await buildWbiSignedQuery([
            "bvid": clean,
            "cid": "\(cid)",
            "qn": "80",
            "fnval": "4048",
            "fnver": "0",
            "fourk": "1"
        ])
        let (code, data, _) = await httpGet("https://api.bilibili.com/x/player/wbi/playurl?\(signed)")
        if code == 200, let stream = parsePlayUrlAudio(data) {
            return stream
        }
        let (legacyCode, legacyData, _) = await httpGet(
            "https://api.bilibili.com/x/player/playurl?bvid=\(urlEncode(clean))&cid=\(cid)&qn=64&fnval=16&fnver=0"
        )
        if legacyCode == 200 {
            return parsePlayUrlAudio(legacyData)
        }
        return nil
    }

    private func parsePlayUrlAudio(_ data: Data) -> BiliAudioStreamResult? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (json["code"] as? Int) == 0,
              let d = json["data"] as? [String: Any] else { return nil }

        if let dash = d["dash"] as? [String: Any] {
            if let flac = dash["flac"] as? [String: Any],
               let flacAudio = flac["audio"] as? [String: Any],
               let flacUrl = (flacAudio["baseUrl"] as? String) ?? (flacAudio["base_url"] as? String),
               !flacUrl.isEmpty {
                let bw = flacAudio["bandwidth"] as? Int ?? 960_000
                return BiliAudioStreamResult(url: flacUrl, headers: getStreamHeaders(), codec: "FLAC", bitrate: max(320, bw / 1000))
            }
            if let audios = dash["audio"] as? [[String: Any]], !audios.isEmpty {
                let best = audios.max {
                    let lhs = ($0["bandwidth"] as? Int) ?? ($0["id"] as? Int) ?? 0
                    let rhs = ($1["bandwidth"] as? Int) ?? ($1["id"] as? Int) ?? 0
                    return lhs < rhs
                } ?? audios[0]
                let baseUrl = (best["baseUrl"] as? String) ?? (best["base_url"] as? String) ?? ""
                let backup = ((best["backupUrl"] as? [String]) ?? (best["backup_url"] as? [String]))?.first ?? ""
                let finalUrl = !baseUrl.isEmpty ? baseUrl : backup
                if !finalUrl.isEmpty {
                    let bw = best["bandwidth"] as? Int ?? 192_000
                    return BiliAudioStreamResult(url: finalUrl, headers: getStreamHeaders(), codec: "M4A", bitrate: max(64, bw / 1000))
                }
            }
        }
        if let durl = d["durl"] as? [[String: Any]], let first = durl.first, let url = first["url"] as? String, !url.isEmpty {
            return BiliAudioStreamResult(url: url, headers: getStreamHeaders(), codec: "MP4", bitrate: 192)
        }
        return nil
    }

    // MARK: - Track Conversion, Bookshelf & Progress

    func toChapterTrack(video: BiliVideoItem, chapter: BiliChapterItem, totalPages: Int) -> PlexTrack {
        let epBvid = chapter.bvid.isEmpty ? video.bvid : chapter.bvid
        let cover = (chapter.cover?.isEmpty == false) ? chapter.cover! : video.pic
        let title = totalPages <= 1
            ? video.title
            : (chapter.partTitle.contains(video.title) ? chapter.partTitle : String(format: "%02d · %@", chapter.page, chapter.partTitle))
        return PlexTrack(
            ratingKey: "bili_\(epBvid)_\(chapter.cid)",
            title: title,
            artistName: video.author.isEmpty ? "B站听书" : video.author,
            albumName: video.title,
            albumRatingKey: "bili_book_\(video.bvid)",
            durationMs: max(0, (chapter.durationSec > 0 ? chapter.durationSec : video.durationSec) * 1000),
            trackIndex: chapter.page,
            thumb: cover,
            partKey: "",
            codec: "M4A",
            bitrate: 192,
            sourceType: .bili,
            biliBvid: epBvid,
            biliCid: chapter.cid,
            biliAid: video.aid,
            biliPageIndex: chapter.page,
            biliTotalPages: totalPages
        )
    }

    func toLazyBookStub(video: BiliVideoItem) -> PlexTrack {
        PlexTrack(
            ratingKey: "bili_stub_\(video.bvid)",
            title: video.title,
            artistName: video.author.isEmpty ? "B站听书" : video.author,
            albumName: video.title,
            albumRatingKey: "bili_book_\(video.bvid)",
            durationMs: max(0, video.durationSec * 1000),
            trackIndex: 1,
            thumb: video.pic,
            partKey: "",
            codec: "M4A",
            bitrate: 192,
            sourceType: .bili,
            biliBvid: video.bvid,
            biliCid: 0,
            biliAid: video.aid,
            biliPageIndex: 1,
            biliTotalPages: max(1, video.partCount)
        )
    }

    func toggleBookshelf(_ video: BiliVideoItem) {
        if let idx = bookshelf.firstIndex(where: { $0.bvid == video.bvid }) {
            bookshelf.remove(at: idx)
        } else {
            bookshelf.insert(video, at: 0)
        }
        PreferencesStore.shared.saveCodable(bookshelf, forKey: PreferencesStore.Key.biliBookshelf)
    }

    func isInBookshelf(_ bvid: String) -> Bool {
        bookshelf.contains(where: { $0.bvid == bvid })
    }

    func applySyncedBooks(bookshelf: [BiliVideoItem], progress: [BiliBookProgress]) {
        self.bookshelf = bookshelf
        self.progressList = progress
        PreferencesStore.shared.saveCodable(bookshelf, forKey: PreferencesStore.Key.biliBookshelf)
        PreferencesStore.shared.saveCodable(progress, forKey: PreferencesStore.Key.biliProgress)
    }

    func recordProgress(for track: PlexTrack, positionMs: Int, durationMs: Int) {
        guard track.sourceType == .bili, let bvid = track.biliBvid, !bvid.isEmpty else { return }
        let entry = BiliBookProgress(
            bvid: bvid,
            cid: track.biliCid ?? 0,
            page: track.biliPageIndex ?? 1,
            totalPages: track.biliTotalPages ?? 1,
            partTitle: track.title,
            bookTitle: track.albumName.isEmpty ? track.title : track.albumName,
            author: track.artistName,
            cover: track.thumb,
            positionMs: positionMs,
            durationMs: durationMs,
            updatedAt: Int64(Date().timeIntervalSince1970 * 1000)
        )
        progressList.removeAll(where: { $0.bvid == bvid })
        progressList.insert(entry, at: 0)
        if progressList.count > 60 {
            progressList = Array(progressList.prefix(60))
        }
        PreferencesStore.shared.saveCodable(progressList, forKey: PreferencesStore.Key.biliProgress)
    }

    // MARK: - Parsing Helpers

    private func normalizeImageUrl(_ raw: String) -> String {
        let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.hasPrefix("//") { return "https:\(clean)" }
        if clean.hasPrefix("http://") { return "https://" + clean.dropFirst(7) }
        return clean
    }

    private func stripHtmlTags(_ raw: String) -> String {
        raw.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func parseDuration(_ raw: Any?) -> Int {
        if let num = raw as? Int { return max(0, num) }
        guard let text = raw as? String else { return 0 }
        let parts = text.split(separator: ":").compactMap { Int($0) }
        if parts.count == 2 { return parts[0] * 60 + parts[1] }
        if parts.count == 3 { return parts[0] * 3600 + parts[1] * 60 + parts[2] }
        return Int(text) ?? 0
    }
}
