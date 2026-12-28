import SwiftUI
import Charts
import UsageCore

private struct HistoryQuery: Hashable {
    let id: UUID?
    let days: Int
    let revision: Int
    let hidden: Bool
}

// Downsample once on the reader queue. Moving the chart cursor must not scan
// months of samples or recompute totals on the main actor.
private struct ChartSeries: Sendable {
    let row: Series
    let points: [Sample]
    let decline: Double?
    var title: String { row.title }
    var key: String { row.key }
    var samples: [Sample] { row.samples }
    init(_ row: Series) {
        self.row = row
        points = row.chart()
        decline = row.observedDecline
    }
}

struct HistoryPage: View {
    @ObservedObject var model: MonitorModel
    @State private var series: [ChartSeries] = []
    @State private var days = 7
    @State private var selected = ""
    @State private var erasing = false
    @State private var problem = false
    @State private var loading = false
    @State private var loadedID: UUID?
    @State private var showRecords = false
    var currentID: UUID? { model.selectedID ?? model.profiles.first?.id }
    var account: AccountState? { currentID.flatMap { model.accounts[$0] } }
    private var query: HistoryQuery {
        HistoryQuery(id: currentID, days: days, revision: model.historyRevision, hidden: account?.locked == true)
    }
    var body: some View {
        VStack(spacing: 12) {
            if let id = currentID, let account {
                HStack(spacing: 12) {
                    Picker("账号", selection: Binding(
                        get: { id },
                        set: { key in model.selectedID = key; selected = ""; series = []; showRecords = false }
                    )) {
                        ForEach(model.profiles) { p in Text(p.name).tag(p.id) }
                    }.labelsHidden().frame(maxWidth: 160)
                    Spacer()
                    if account.inProgress { ProgressView().controlSize(.small) }
                    ToolButton(symbol: "arrow.clockwise", label: "更新额度与每日统计") { model.refreshActivity(id) }.disabled(account.inProgress)
                    ToolButton(symbol: "trash", label: "清除此账号历史") { erasing = true }.disabled(account.inProgress || account.locked)
                }.padding(.horizontal, 24)
                if query.hidden {
                    ContentUnavailableView("同步已暂停", systemImage: "lock", description: Text("请先在账号页确认登录身份。"))
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 13) {
                            if !model.settings.keepHistory { Text("已暂停记录新的历史。").font(.callout).foregroundStyle(.secondary) }
                            quotaHistory
                            if let attempt = account.cache.activityAttempt, attempt != account.cache.activityDate {
                                Text("每日统计更新失败，保留上次同步时间。").font(.callout).foregroundStyle(.orange)
                            }
                            DailyCard(activity: account.cache.activity, updated: account.cache.activityDate)
                        }.padding(.horizontal, 23).padding(.bottom, 22).padding(.top, 1)
                    }.scrollBounceBehavior(.basedOnSize)
                }
            } else {
                ContentUnavailableView("还没有记录", systemImage: "chart.xyaxis.line", description: Text("添加账号后会自动记录实际采样。"))
            }
        }
        .task(id: query) { await load(query) }
        .alert("清除此账号的历史记录？", isPresented: $erasing) {
            Button("清除", role: .destructive) {
                if let id = currentID { model.clearHistory(id) }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("清除本机额度采样和每日 Token 缓存，保留最近一次额度和登录状态。官方每日统计可在下一次同步时重新获取。")
        }
    }

    @ViewBuilder
    var quotaHistory: some View {
        Card {
            HStack(spacing: 12) {
                Text("剩余额度").font(.headline)
                Spacer()
                Picker("范围", selection: $days) {
                    ForEach([1, 7, 30, 90], id: \.self) { n in Text(n == 1 ? "24 小时" : "\(n) 天").tag(n) }
                }.pickerStyle(.segmented).labelsHidden().frame(width: 238).controlSize(.small)
            }
            if problem {
                Text("无法读取本机历史文件。").foregroundStyle(.orange)
            } else if loading || loadedID != currentID {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, minHeight: 60)
            } else if let row = series.first(where: { $0.key == selected }) ?? series.first {
                if series.count > 1 {
                    Picker("额度池与周期", selection: $selected) {
                        ForEach(series, id: \.key) { item in Text(item.title).tag(item.key) }
                    }.labelsHidden().controlSize(.small).frame(maxWidth: 360)
                } else { Text(row.title).font(.callout).foregroundStyle(.secondary) }
                TrendView(row: row)
                DisclosureGroup("采样记录（\(row.samples.count)）", isExpanded: $showRecords) {
                    if showRecords { SampleRecords(samples: row.samples).id(row.key + "\(days)") }
                }.font(.callout)
            } else {
                Text("所选时间段暂无有效额度采样。").font(.callout).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 70)
            }
        }
    }

    private func load(_ request: HistoryQuery) async {
        guard let id = request.id, !request.hidden else { series = []; loadedID = nil; return }
        loading = true
        problem = false
        let from = Date().addingTimeInterval(-Double(request.days) * 86400)
        do {
            let history = try History(store: model.store, id: id)
            let data = try await Task.detached(priority: .utility) { try history.series(since: from).map(ChartSeries.init) }.value
            guard !Task.isCancelled, request == query else { return }
            series = data
            if !data.contains(where: { $0.key == selected }) {
                let preferred = model.profiles.first { $0.id == id }?.preference
                let key = account?.snapshot?.choice(preferred, at: .now)?.id
                selected = data.first(where: { $0.key == key })?.key ?? data.first?.key ?? ""
            }
        } catch { if !Task.isCancelled { problem = true; series = [] } }
        if !Task.isCancelled { loading = false; loadedID = id }
    }
}

private struct TrendView: View {
    let row: ChartSeries
    @State private var cursor: Date?
    var body: some View {
        let points = row.points
        let selected = cursor.flatMap { target in points.min { abs($0.date.timeIntervalSince(target)) < abs($1.date.timeIntervalSince(target)) } }
        let last = selected ?? points.last
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                if let last {
                    Text(Format.percent(last.remaining)).font(.system(size: 21, weight: .semibold, design: .rounded)).monospacedDigit()
                        .foregroundStyle(Palette.color(last.remaining))
                    Text(last.date.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if let decrease = row.decline {
                    Text("实测下降 \(decrease.formatted(.number.precision(.fractionLength(0...1)))) 个百分点").font(.caption)
                        .help("仅累计相同重置时间的相邻采样间的降幅，缺失的区间和跨重置变化不计入。")
                }
            }
            if points.count > 1 {
                Chart {
                    ForEach(points) { sample in
                        if let reset = sample.reset {
                            LineMark(x: .value("时间", sample.date), y: .value("剩余", sample.remaining),
                                     series: .value("周期", reset.timeIntervalSince1970))
                                .foregroundStyle(Palette.accent).lineStyle(StrokeStyle(lineWidth: 1.8))
                        }
                        PointMark(x: .value("时间", sample.date), y: .value("剩余", sample.remaining))
                            .symbolSize(points.count > 30 ? 6 : 19).foregroundStyle(Palette.accent)
                    }
                    if let selected {
                        RuleMark(x: .value("采样", selected.date)).foregroundStyle(.secondary.opacity(0.5))
                    }
                }
                .chartYScale(domain: 0...100).chartYAxis {
                    AxisMarks(values: [0, 50, 100]) { value in
                        AxisGridLine()
                        AxisValueLabel { Text("\(value.as(Int.self) ?? 0)%").font(.caption2) }
                    }
                }.chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) }
                 .chartXSelection(value: $cursor).frame(height: 113)
                Text("连线仅连接同一重置周期内的实测点。").font(.caption).foregroundStyle(.secondary)
            } else {
                Text("已记录第一个采样点，下一次刷新后可查看变化。")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct SampleRecords: View {
    let samples: [Sample]
    @State private var page = 0
    private let size = 10
    var body: some View {
        let chunk = Array(samples.reversed().dropFirst(page * size).prefix(size))
        VStack(spacing: 7) {
            ForEach(chunk) { item in
                HStack {
                    Text(item.date.formatted(date: .abbreviated, time: .standard))
                    Spacer()
                    Text(Format.percent(item.remaining)).monospacedDigit().foregroundStyle(Palette.color(item.remaining))
                }.help(item.reset.map { "重置时间 " + $0.formatted() } ?? "重置时间不可用")
            }
            if samples.count > size {
                HStack {
                    Button("上一页") { page -= 1 }.disabled(page == 0)
                    Spacer()
                    Text("第 \(page + 1) / \((samples.count + size - 1) / size) 页").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("下一页") { page += 1 }.disabled((page + 1) * size >= samples.count)
                }.controlSize(.small)
            }
        }.font(.caption).padding(.top, 8)
    }
}

private struct DailyCard: View {
    let activity: Activity?
    let updated: Date?
    @State private var selection: String?
    var body: some View {
        let days = Array((activity?.days ?? []).suffix(30))
        let selected = days.first { $0.id == selection } ?? days.last
        Card {
            HStack {
                Text("每日 Token").font(.headline)
                Spacer()
                if let updated {
                    Text("同步于 " + updated.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(.secondary)
                }
            }
            if let selected {
                HStack(alignment: .firstTextBaseline) {
                    Text(selected.tokens.formatted()).font(.system(size: 20, weight: .semibold, design: .rounded)).monospacedDigit()
                    Text(selected.startDate).font(.caption).foregroundStyle(.secondary)
                }
                Chart(days) { day in
                    BarMark(x: .value("日期", day.startDate), y: .value("Token", day.tokens))
                        .foregroundStyle(day.id == selected.id ? Palette.accent : Palette.accent.opacity(0.42))
                        .cornerRadius(3)
                }
                .chartXAxis {
                    AxisMarks(values: days.enumerated().compactMap { $0.offset % max(1, (days.count + 5) / 6) == 0 ? $0.element.startDate : nil }) { val in
                        AxisValueLabel { Text(String((val.as(String.self) ?? "").suffix(5))).font(.caption2) }
                    }
                }.chartYAxis {
                    AxisMarks(values: .automatic(desiredCount: 3)) { val in
                        AxisGridLine()
                        AxisValueLabel { Text((val.as(Double.self) ?? 0).formatted(.number.notation(.compactName))).font(.caption2) }
                    }
                }.chartXSelection(value: $selection).frame(height: 105)
                Text("官方返回的最近 \(days.count) 条日记录。Token 数不用于换算剩余额度。")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Text("每日统计暂不可用。").font(.callout).foregroundStyle(.secondary)
            }
        }
    }
}
