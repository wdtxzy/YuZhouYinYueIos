# 宇宙音乐 iOS 移植与分阶段路线图

本项目为「宇宙音乐（`com.iamorange.yuzhouyinyue`）」基于原生 **SwiftUI + AVFoundation + JavaScriptCore** 的 iOS / iPadOS 原生移植工程，严格对齐现有鸿蒙版 [OpAmpHarmony](../OpAmpHarmony) 的功能协议与液态玻璃视觉体系。

## 一、已完成模块（`v0.1.0`）

| 鸿蒙模块 | iOS 对应模块 | 状态 |
| :--- | :--- | :--- |
| `PlexModels.ets` | `Sources/Models/MusicModels.swift` | ✅ 已完整移植 |
| `PreferencesStore.ets` | `Sources/Services/PreferencesStore.swift` | ✅ 已完整移植 |
| `TrackVersionFilter.ets` | `Sources/Services/TrackVersionFilter.swift` | ✅ 已完整移植（LIVE/翻唱/自定义屏蔽词+搜索豁免） |
| `PlexApiService.ets` | `Sources/Services/PlexApiService.swift` | ✅ 已完整移植（账号+2FA、多线并发测速、断线自愈、无损直连） |
| `BilibiliService.ets` | `Sources/Services/BilibiliService.swift` | ✅ 已完整移植（WBI MD5 签名、扫码/Cookie 登录、分P/合集、DASH 音频、列表连播） |
| `AudiobookshelfService.ets` | `Sources/Services/AudiobookshelfService.swift` | ✅ 已完整移植（账号密码/Token、多书库、直连会话、云进度同步） |
| `LxSourceService.ets` | `Sources/Services/LxSourceService.swift` | ✅ 核心与原生 `JavaScriptCore` 脚本解析引擎已落地 |
| `LyricService.ets` | `Sources/Services/LyricService.swift` | ✅ 已完整移植（Plex/网易云双语/LRCLIB + 二分查找 + 偏移微调） |
| `LocalLibraryService.ets` | `Sources/Services/LocalLibraryService.swift` | ✅ 已适配 iOS「文件」App 导入与 `AVURLAsset` 元数据解析 |
| `AudioPlayerService.ets` | `Sources/Services/AudioPlayerEngine.swift` | ✅ 已适配 `AVFoundation` 无损播放、`MPNowPlayingInfoCenter` 锁屏/灵动岛播控、倍速、定时关闭 |
| `MusicOpsService.ets` | `Sources/Services/MusicOpsService.swift` | ✅ 已移植核心队列测试与无损投递（界面隐藏明文凭据） |
| `Echo` 听歌统计 | `Sources/Services/EchoStatsService.swift` + `EchoTabView.swift` | ✅ 已移植年/月报告、24h 节律与榜单 |
| 5 大主 Tab + 播放页 + 搜索 + 登录 + 设置 | `Sources/Views/*` | ✅ 已完成全套原生 SwiftUI 界面（含黑胶唱机、交互歌词、聚合搜索、听书 B站/ABS 切换栏） |
| 构建与版本化 IPA 打包 | `project.yml` + `YuzhouYinyue.xcodeproj` + `.github/workflows/build-ipa.yml` | ✅ 已完成标准 Xcode 工程与 GitHub Actions 自动产出 `YuzhouYinyue-v<版本号>-unsigned.ipa` |

## 二、后续迭代补齐模块（Phase 2 / Phase 3）

1. **网易云 / QQ 音乐完整账密/扫码/内嵌 `WKWebView` 账号直连与歌单同步**（对应鸿蒙 `MusicAccountService.ets` + `LxAccountLoginSheet.ets`）
2. **WebDAV & iCloud CloudKit 多端配置/歌单/听书进度云同步**（对应鸿蒙 `CloudSyncService.ets`）
3. **歌手详情页完整重构**（对应鸿蒙 `ArtistDetailPage.ets`，含热门单曲/专辑双栏与艺人简介）
4. **本地离线下载缓存管理器与自定义应用图标切换**（对应鸿蒙 `PlayCacheService.ets` + `AppIconService.ets`）
5. **CarPlay 与 iOS WidgetKit 桌面播放小组件**

## 三、iOS 当前进度

- 首页已接入网易云热歌榜、QQ 音乐热歌榜、酷狗 TOP500 和酷我飙升榜。回响增加歌手、专辑排行。
- Plex 歌手详情包括简介、热门单曲和专辑。可从专辑详情和回响歌手榜进入。
- Plex 曲目可下载到「我的 → 离线音乐」，设置内可切换默认和夜间图标。
- WebDAV 和 CloudKit 采用手动双向同步，覆盖使用偏好、收藏、自建歌单、B 站书架和续播进度。Audiobookshelf 沿用服务器上的进度同步。
- CarPlay 音频场景和 WidgetKit 扩展已纳入 Xcode 工程。可用范围取决于签名时配置的 Apple 权限。
- 网易云、QQ 音乐已支持官方网页入口和公开歌单的导入、刷新。原生账号授权及私有歌单同步仍待接入。
