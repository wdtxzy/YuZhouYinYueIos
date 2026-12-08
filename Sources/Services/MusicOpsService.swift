import Foundation

/// MusicOps Automated Lossless Library Ingestion Client (Basic Auth).
@MainActor
final class MusicOpsService: ObservableObject {
    static let shared = MusicOpsService()

    @Published var config: MusicOpsConfig {
        didSet {
            PreferencesStore.shared.saveCodable(config, forKey: PreferencesStore.Key.musicOpsConfig)
        }
    }

    private let session: URLSession

    private init() {
        self.config = PreferencesStore.shared.loadCodable(
            MusicOpsConfig.self,
            forKey: PreferencesStore.Key.musicOpsConfig,
            defaultValue: MusicOpsConfig()
        )
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 12
        self.session = URLSession(configuration: cfg)
    }

    var isReady: Bool {
        config.enabled && !config.serverUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func authHeaderValue() -> String? {
        guard !config.username.isEmpty else { return nil }
        let raw = "\(config.username):\(config.password)"
        return "Basic \(Data(raw.utf8).base64EncodedString())"
    }

    func testConnection() async -> MusicOpsStatusSummary {
        let base = PlexApiService.normalizeServerUrl(config.serverUrl)
        guard !base.isEmpty, let url = URL(string: "\(base)/api/jobs/counts") else {
            return MusicOpsStatusSummary(ok: false, activeCount: 0, queuedCount: 0, reviewCount: 0, failedCount: 0, finishedCount: 0, totalCount: 0, pipelinePaused: false, message: "请填写有效的 MusicOps API 地址")
        }
        var req = URLRequest(url: url)
        if let auth = authHeaderValue() {
            req.setValue(auth, forHTTPHeaderField: "Authorization")
        }
        do {
            let (data, resp) = try await session.data(for: req)
            guard let http = resp as? HTTPURLResponse else {
                return MusicOpsStatusSummary(ok: false, activeCount: 0, queuedCount: 0, reviewCount: 0, failedCount: 0, finishedCount: 0, totalCount: 0, pipelinePaused: false, message: "连接超时")
            }
            guard (200..<300).contains(http.statusCode),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return MusicOpsStatusSummary(ok: false, activeCount: 0, queuedCount: 0, reviewCount: 0, failedCount: 0, finishedCount: 0, totalCount: 0, pipelinePaused: false, message: "鉴权或服务异常 (HTTP \(http.statusCode))")
            }
            let counts = json["counts"] as? [String: Any] ?? [:]
            return MusicOpsStatusSummary(
                ok: true,
                activeCount: json["active_count"] as? Int ?? 0,
                queuedCount: counts["queued"] as? Int ?? 0,
                reviewCount: counts["review"] as? Int ?? 0,
                failedCount: counts["failed"] as? Int ?? 0,
                finishedCount: counts["finished"] as? Int ?? 0,
                totalCount: counts["total"] as? Int ?? 0,
                pipelinePaused: json["pipeline_paused"] as? Bool ?? false,
                message: "连接成功 · 队列任务正常"
            )
        } catch {
            return MusicOpsStatusSummary(ok: false, activeCount: 0, queuedCount: 0, reviewCount: 0, failedCount: 0, finishedCount: 0, totalCount: 0, pipelinePaused: false, message: error.localizedDescription)
        }
    }

    func submitTrack(_ track: PlexTrack) async -> (Bool, String) {
        let base = PlexApiService.normalizeServerUrl(config.serverUrl)
        guard isReady, let url = URL(string: "\(base)/v1/search") else {
            return (false, "MusicOps 未启用或地址未配置")
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let auth = authHeaderValue() {
            req.setValue(auth, forHTTPHeaderField: "Authorization")
        }
        let jobId = "ios-\(Int(Date().timeIntervalSince1970))-\(Int.random(in: 1000...9999))"
        let payload: [String: Any] = [
            "job_id": jobId,
            "batch_id": "ios-single",
            "scene": "yuzhouyinyue_ios",
            "query": "\(track.title) \(track.artistName)",
            "expected_title": track.title,
            "expected_artist": track.artistName,
            "source_track_ids": [track.ratingKey],
            "synthetic": false
        ]
        req.httpBody = try? JSONSerialization.data(withJSONObject: payload)
        do {
            let (_, resp) = try await session.data(for: req)
            if let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) {
                return (true, "已投递无损入库任务")
            }
            return (false, "投递失败")
        } catch {
            return (false, error.localizedDescription)
        }
    }
}
