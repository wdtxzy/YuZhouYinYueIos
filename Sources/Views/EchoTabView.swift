import SwiftUI

struct EchoTabView: View {
    @EnvironmentObject private var echoService: EchoStatsService
    @EnvironmentObject private var player: AudioPlayerEngine

    @State private var selectedYear: Int = Calendar.current.component(.year, from: Date())
    @State private var selectedMonth: Int = Calendar.current.component(.month, from: Date())

    var body: some View {
        let stats = echoService.computeStats(year: selectedYear, month: selectedMonth)
        NavigationStack {
            ZStack {
                AmbientBackdropView(darkCanvas: true)

                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 18) {
                        // Year / Month selector
                        HStack(spacing: 10) {
                            Menu("\(selectedYear) 年") {
                                ForEach(statsYears, id: \.self) { yr in
                                    Button("\(yr) 年") { selectedYear = yr }
                                }
                            }
                            .buttonStyle(LiquidGlassCapsuleButtonStyle(accent: false, dark: true))

                            Menu(selectedMonth == 0 ? "全年统计" : "\(selectedMonth) 月") {
                                Button("全年统计") { selectedMonth = 0 }
                                ForEach(1...12, id: \.self) { m in
                                    Button("\(m) 月") { selectedMonth = m }
                                }
                            }
                            .buttonStyle(LiquidGlassCapsuleButtonStyle(accent: true, dark: true))

                            Spacer()
                        }

                        // Hero Summary Card
                        VStack(alignment: .leading, spacing: 14) {
                            Text(selectedMonth == 0 ? "\(selectedYear) 年度回响" : "\(selectedYear) 年 \(selectedMonth) 月回响")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.white.opacity(0.75))

                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Text("\(stats.totalMinutes)")
                                    .font(.system(size: 48, weight: .bold, design: .rounded))
                                    .foregroundStyle(.white)
                                Text("分钟")
                                    .font(.title3.weight(.semibold))
                                    .foregroundStyle(.white.opacity(0.85))
                            }

                            HStack(spacing: 12) {
                                echoMetric(value: "\(stats.totalPlays)", label: "播放次数")
                                echoMetric(value: "\(stats.uniqueSongs)", label: "单曲数")
                                echoMetric(value: "\(stats.uniqueArtists)", label: "艺人")
                                echoMetric(value: "\(stats.activeDays)", label: "活跃天数")
                            }
                        }
                        .padding(20)
                        .background(
                            RoundedRectangle(cornerRadius: 24, style: .continuous)
                                .fill(LinearGradient(
                                    colors: [BrandTheme.accent.opacity(0.85), Color.indigo.opacity(0.72)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ))
                        )

                        // 24h Distribution Chart
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("24 小时聆听节律")
                                    .font(.headline)
                                    .foregroundStyle(.white)
                                Spacer()
                                Text(stats.totalPlays > 0 ? "高峰时段 \(stats.peakHour):00" : "暂无数据")
                                    .font(.caption)
                                    .foregroundStyle(.white.opacity(0.7))
                            }

                            let maxHour = max(1, stats.hourlyCounts.max() ?? 1)
                            HStack(alignment: .bottom, spacing: 4) {
                                ForEach(0..<24, id: \.self) { h in
                                    let ratio = CGFloat(stats.hourlyCounts[h]) / CGFloat(maxHour)
                                    RoundedRectangle(cornerRadius: 3)
                                        .fill(h == stats.peakHour ? BrandTheme.accent : Color.white.opacity(0.32))
                                        .frame(maxWidth: .infinity)
                                        .frame(height: max(4, ratio * 76))
                                }
                            }
                            .frame(height: 80, alignment: .bottom)
                        }
                        .padding(16)
                        .background(
                            RoundedRectangle(cornerRadius: 20, style: .continuous)
                                .fill(Color.white.opacity(0.08))
                        )

                        // Top Tracks
                        if !stats.topTracks.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                Text("最常播放单曲")
                                    .font(.headline)
                                    .foregroundStyle(.white)

                                VStack(spacing: 8) {
                                    ForEach(Array(stats.topTracks.prefix(10).enumerated()), id: \.element.id) { idx, item in
                                        HStack(spacing: 12) {
                                            Text("\(idx + 1)")
                                                .font(.system(size: 14, weight: .bold, design: .monospaced))
                                                .foregroundStyle(idx < 3 ? BrandTheme.accent : .white.opacity(0.6))
                                                .frame(width: 24)
                                            AsyncArtworkView(urlString: item.track.thumb, cornerRadius: 8)
                                                .frame(width: 42, height: 42)
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(item.track.title)
                                                    .font(.system(size: 14.5, weight: .semibold))
                                                    .foregroundStyle(.white)
                                                    .lineLimit(1)
                                                Text(item.track.artistName)
                                                    .font(.caption)
                                                    .foregroundStyle(.white.opacity(0.65))
                                                    .lineLimit(1)
                                            }
                                            Spacer()
                                            Text("\(item.playCount) 次")
                                                .font(.caption.bold())
                                                .foregroundStyle(.white.opacity(0.85))
                                        }
                                        .contentShape(Rectangle())
                                        .onTapGesture {
                                            player.playSingle(item.track)
                                        }
                                    }
                                }
                                .padding(14)
                                .background(
                                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                                        .fill(Color.white.opacity(0.08))
                                )
                            }
                        } else {
                            VStack(spacing: 8) {
                                Image(systemName: "waveform.path.ecg")
                                    .font(.system(size: 36))
                                    .foregroundStyle(.white.opacity(0.5))
                                Text("暂无本时段聆听记录")
                                    .font(.headline)
                                    .foregroundStyle(.white)
                                Text("播放歌曲后会自动生成专属于你的音乐回响报告")
                                    .font(.caption)
                                    .foregroundStyle(.white.opacity(0.6))
                            }
                            .frame(maxWidth: .infinity)
                            .padding(32)
                            .background(RoundedRectangle(cornerRadius: 20).fill(Color.white.opacity(0.07)))
                        }

                        if !stats.topArtists.isEmpty {
                            ranking("最常播放歌手") {
                                ForEach(stats.topArtists.prefix(10)) { item in
                                    NavigationLink {
                                        ArtistDetailView(name: item.artistName)
                                    } label: {
                                        rankRow(title: item.artistName, subtitle: "\(item.songCount) 首", artwork: item.thumb, count: item.playCount)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                        if !stats.topAlbums.isEmpty {
                            ranking("最常播放专辑") {
                                ForEach(stats.topAlbums.prefix(10)) { item in
                                    rankRow(title: item.albumName, subtitle: item.artistName, artwork: item.thumb, count: item.playCount)
                                }
                            }
                        }
                        Spacer().frame(height: 92)
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                }
            }
            .navigationTitle("回响")
            .toolbarColorScheme(.dark, for: .navigationBar)
        }
    }

    private var statsYears: [Int] {
        let calendar = Calendar.current
        let currentYear = calendar.component(.year, from: Date())
        let recorded = echoService.events.map { calendar.component(.year, from: Date(timeIntervalSince1970: Double($0.timestamp) / 1000)) }
        return Set(recorded + [currentYear]).sorted(by: >)
    }

    private func ranking<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline).foregroundStyle(.white)
            VStack(spacing: 10, content: content)
                .padding(14)
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 20))
        }
    }

    private func rankRow(title: String, subtitle: String, artwork: String, count: Int) -> some View {
        HStack(spacing: 12) {
            AsyncArtworkView(urlString: artwork, cornerRadius: 8).frame(width: 42, height: 42)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text(subtitle).font(.caption).foregroundStyle(.white.opacity(0.65)).lineLimit(1)
            }
            Spacer()
            Text("\(count) 次").font(.caption.bold())
        }
        .foregroundStyle(.white)
        .contentShape(Rectangle())
    }

    private func echoMetric(value: String, label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.system(size: 18, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
            Text(label)
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.75))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
