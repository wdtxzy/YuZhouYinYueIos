import SwiftUI

struct OfflineMusicView: View {
    @ObservedObject private var offline = OfflineMusicService.shared
    @EnvironmentObject private var player: AudioPlayerEngine
    @State private var error: String?

    var body: some View {
        List {
            if offline.downloads.isEmpty {
                ContentUnavailableView("暂无离线音乐", systemImage: "arrow.down.circle",
                                       description: Text("打开 Plex 曲目的菜单，选择下载到本机。"))
            } else {
                Section {
                    let entries = offline.downloads
                    ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                        TrackRowView(track: entry.track, indexNumber: index + 1, showArtwork: false) {
                            player.play(tracks: entries.map(\.track), startIndex: index)
                        }
                    }
                    .onDelete { indices in
                        for index in indices {
                            do { try offline.remove(entries[index]) }
                            catch { self.error = error.localizedDescription }
                        }
                    }
                } footer: {
                    Text(ByteCountFormatter.string(fromByteCount: offline.downloads.reduce(0) { $0 + $1.byteCount }, countStyle: .file))
                }
            }
        }
        .navigationTitle("离线音乐")
        .alert("无法移除下载", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("好", role: .cancel) { error = nil }
        } message: {
            Text(error ?? "")
        }
    }
}
