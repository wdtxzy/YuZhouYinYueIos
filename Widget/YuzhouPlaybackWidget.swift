import SwiftUI
import WidgetKit

struct PlaybackEntry: TimelineEntry {
    let date: Date
    let data: PlaybackWidgetData?
}

struct PlaybackTimeline: TimelineProvider {
    func placeholder(in context: Context) -> PlaybackEntry {
        PlaybackEntry(date: Date(), data: PlaybackWidgetData(title: "宇宙音乐", artist: "正在播放", isPlaying: true))
    }

    func getSnapshot(in context: Context, completion: @escaping (PlaybackEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : current())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<PlaybackEntry>) -> Void) {
        completion(Timeline(entries: [current()], policy: .never))
    }

    private func current() -> PlaybackEntry {
        PlaybackEntry(date: Date(), data: PlaybackWidgetData.read())
    }
}

@main
struct YuzhouPlaybackWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: PlaybackWidgetData.kind, provider: PlaybackTimeline()) { entry in
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: "record.circle.fill").foregroundStyle(.pink)
                Spacer(minLength: 0)
                Text(entry.data?.title ?? "宇宙音乐").font(.headline).lineLimit(2)
                Text(entry.data?.artist ?? "打开应用播放音乐").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                if let data = entry.data {
                    Button(intent: ToggleMusicIntent()) {
                        Image(systemName: data.isPlaying ? "pause.fill" : "play.fill")
                        .frame(width: 25, height: 22)
                    }
                    .accessibilityLabel(data.isPlaying ? "暂停" : "播放")
                    .buttonStyle(.bordered)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .widgetURL(PlaybackWidgetData.route)
            .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("宇宙音乐")
        .description("查看当前曲目，播放或暂停。")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}
