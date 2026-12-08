# 宇宙音乐 iOS (`YuzhouYinyueIOS`)

原生 **SwiftUI + AVFoundation + JavaScriptCore** iOS / iPadOS 音乐与听书客户端（iOS 17.0+）。

## 方式一：GitHub Actions 云端自动封装未签名 IPA（无需 Mac）

1. 将本目录推送到任意 GitHub 仓库（公开或私有均可）。
2. 在 GitHub 仓库打开 **Actions -> Build iOS Unsigned IPA -> Run workflow**（推送 `main` 也会自动触发）。
3. 构建完成后在 **Artifacts** 直接下载带版本号的安装包：`YuzhouYinyue-v0.1.0-unsigned.ipa`。
4. 可通过 **TrollStore / AltStore / SideStore / Sideloadly / 爱思自签** 安装到 iPhone 或 iPad。

## 方式二：在 macOS + Xcode 本地直接打开或命令行打包

- **Xcode 直接打开**：双击 `YuzhouYinyue.xcodeproj`，选择你的 Apple ID Signing Team 后直接点击 Run 安装到真机。
- **一键打包带版本号未签名 IPA**，默认保存到 `~/Desktop/ipa/YuZhouYinYue/`。
  ```bash
  chmod +x scripts/build_unsigned_ipa.sh scripts/bump_version.sh
  ./scripts/build_unsigned_ipa.sh
  ./scripts/build_unsigned_ipa.sh --bump   # 自动递增版本号并打包
  ```

## 同步、CarPlay 和桌面小组件

- 从「设置 → 跨设备同步」手动同步收藏、自建歌单、播放偏好，以及 B 站书架和进度。WebDAV 使用现有目录下的 HTTPS 文件地址，例如 `https://example.com/dav/宇宙音乐.json`，服务器需要支持 ETag 和条件写入。
- 桌面小组件包含独立的 `YuzhouPlaybackWidget` 扩展。给应用和扩展启用同一个 App Group `group.com.iamorange.yuzhouyinyue`。CloudKit 使用私有容器 `iCloud.com.iamorange.yuzhouyinyue`，发布前需要部署记录类型 `MusicLibrarySnapshot`（字段 `snapshot` 为 Asset）。
- CarPlay 需要 Apple 批准音频权限。取得匹配的签名描述文件后，将应用目标的 `YUZHOU_APP_ENTITLEMENTS` 设为 `Config/App-CarPlay.entitlements`。默认配置使用 `Config/App.entitlements`，两者共用同一个小组件 App Group。
- 可在「设置 → 曲库与账号 → 网易云与 QQ 音乐歌单」粘贴公开歌单的分享链接、整段分享文案或数字 ID，随后在「我的 → 自建歌单」刷新。分享链接会自动识别平台。平台登录是在平台自己的网页内完成，私有歌单暂未接入原生账号同步。
