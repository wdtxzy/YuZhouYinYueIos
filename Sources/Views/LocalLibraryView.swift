import SwiftUI
import UniformTypeIdentifiers

struct LocalLibraryView: View {
    @EnvironmentObject private var localLibrary: LocalLibraryService
    @EnvironmentObject private var player: AudioPlayerEngine

    @State private var showFileImporter: Bool = false
    @State private var toastText: String = ""
    @State private var importFailed = false

    var body: some View {
        ZStack {
            AmbientBackdropView()

            List {
                Section {
                    HStack(spacing: 12) {
                        Button {
                            showFileImporter = true
                        } label: {
                            Label("从「文件」导入无损音频", systemImage: "square.and.arrow.down")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(LiquidGlassCapsuleButtonStyle(accent: true))

                        if !localLibrary.tracks.isEmpty {
                            Button {
                                player.play(tracks: localLibrary.tracks, startIndex: 0)
                            } label: {
                                Label("全部播放", systemImage: "play.fill")
                            }
                            .buttonStyle(LiquidGlassCapsuleButtonStyle(accent: false))
                        }
                    }
                    .listRowBackground(Color.clear)

                    if !toastText.isEmpty {
                        Text(toastText)
                            .font(.caption)
                            .foregroundStyle(importFailed ? Color.secondary : Color.green)
                    }
                } footer: {
                    Text("支持 FLAC、ALAC、WAV、AIFF、M4A、MP3，也可直接通过系统「文件」App 拷贝至「我的 iPhone -> 宇宙音乐 -> LocalMusic」。")
                }

                Section("本地曲目 (\(localLibrary.tracks.count))") {
                    if localLibrary.isScanning {
                        ProgressView("正在扫描本地曲库...")
                    } else if localLibrary.tracks.isEmpty {
                        ContentUnavailableView(
                            "暂无本地音乐",
                            systemImage: "music.note.house",
                            description: Text("点击上方按钮从 iCloud / 文件 App 导入本地无损音频")
                        )
                    } else {
                        ForEach(Array(localLibrary.tracks.enumerated()), id: \.element.id) { idx, track in
                            TrackRowView(track: track, indexNumber: idx + 1, showArtwork: false) {
                                player.play(tracks: localLibrary.tracks, startIndex: idx)
                            }
                        }
                        .onDelete { offsets in
                            let tracks = offsets.map { localLibrary.tracks[$0] }
                            for track in tracks {
                                localLibrary.deleteTrack(track)
                            }
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
        }
        .navigationTitle("本地音乐")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task { await localLibrary.scanLibrary() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
            }
        }
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: [.audio, .mp3, .mpeg4Audio, .wav, .aiff],
            allowsMultipleSelection: true
        ) { result in
            switch result {
            case .success(let urls):
                Task {
                    let result = await localLibrary.importFiles(urls: urls)
                    importFailed = result.failureCount > 0
                    if result.tracks.isEmpty {
                        toastText = result.firstFailure ?? "没有可导入的音频文件"
                    } else if importFailed {
                        toastText = "已导入 \(result.tracks.count) 首，\(result.failureCount) 个文件导入失败。\(result.firstFailure ?? "")"
                    } else {
                        toastText = "已导入 \(result.tracks.count) 首本地音频"
                    }
                }
            case .failure(let err):
                importFailed = true
                toastText = "导入取消或失败：\(err.localizedDescription)"
            }
        }
    }
}
