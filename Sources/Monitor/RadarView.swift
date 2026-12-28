import SwiftUI
import UsageCore

extension MonitorModel {
    var radarProblem: Bool { radarError != nil || radar.failures > 0 }
    var radarStatus: String {
        if radarError != nil { return "记录异常" }
        if radarBusy { return "检查中…" }
        if settings.radarInterval == 0 { return radarProblem ? "手动 · 检查失败" : "仅手动" }
        if radarProblem { return "监测异常" }
        if let date = radar.items.first?.post.published, date.timeIntervalSinceNow < -604800 { return "7 天无新帖" }
        guard radar.lastSuccess != nil else { return "等待检查" }
        return radar.failed.isEmpty ? "监测中" : "备用源"
    }
    var radarLast: String {
        guard let date = radar.lastSuccess else { return "尚未成功" }
        return "上次成功 " + Format.beijing(date)
    }
}

private let forecastColor = Color(nsColor: NSColor(name: nil) { mode in
    mode.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        ? NSColor(srgbRed: 0.65, green: 0.68, blue: 1, alpha: 1)
        : NSColor(srgbRed: 0.30, green: 0.28, blue: 0.81, alpha: 1)
})

struct RadarStrip: View {
    @ObservedObject var model: MonitorModel
    var body: some View {
        let archive = model.radar
        let forecast = archive.forecast(at: model.now)
        let color = model.radarProblem ? Color.orange : forecast == nil ? Palette.color(100) : forecastColor
        Button(action: model.showRadar) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: model.radarProblem ? "exclamationmark.triangle.fill" : "antenna.radiowaves.left.and.right")
                        .foregroundStyle(color)
                    Text("Tibo · X").font(.system(size: 13, weight: .semibold))
                    Text(model.radarStatus).foregroundStyle(color).font(.system(size: 11.5, weight: .medium))
                    Spacer(minLength: 1)
                    Text(model.radarLast).monospacedDigit().foregroundStyle(.secondary)
                    Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                }.lineLimit(1).font(.system(size: 11))
                if let (_, signal) = forecast, let time = signal.expected {
                    HStack(alignment: .firstTextBaseline) {
                        Text(Format.expected(signal) + " · 北京").font(.system(size: 12, weight: .medium))
                        Spacer(minLength: 2)
                        Text(Format.countdown(time, now: model.now)).font(.system(size: 15, weight: .bold, design: .rounded))
                            .monospacedDigit().foregroundStyle(color)
                    }
                    HStack(spacing: 16) {
                        ForEach(model.profiles.prefix(2)) { profile in
                            let state = model.accounts[profile.id]
                            let window = state?.snapshot?.choice(profile.preference, at: model.now)
                            let left = state?.isCached == false ? window?.value(at: model.now) : nil
                            Text(profile.shortName + "  " + Format.percent(left)).font(.callout.weight(.semibold)).monospacedDigit()
                        }
                        Spacer()
                        Text(signal.plans ?? "套餐未知").foregroundStyle(.secondary).lineLimit(1)
                    }
                } else if model.radarProblem {
                    Text(model.radarError ?? (model.settings.radarInterval == 0 ? "公开源不可用，点击查看历史。" : "公开源均不可用，将自动重试。"))
                        .foregroundStyle(.secondary)
                } else if let item = archive.latestReset ?? archive.items.first(where: { !$0.signals.isEmpty }),
                          let main = item.signals.first {
                    HStack(spacing: 5) {
                        if let time = main.expected, time <= model.now {
                            Text("上次预告时间已过").fontWeight(.medium)
                            Spacer(minLength: 1)
                            Text(Format.beijing(time) + " 北京时间").foregroundStyle(.secondary)
                        } else {
                            Text(main.kind == .upcoming ? "上次预告 · 时间未知" : main.summary).fontWeight(.medium)
                            Spacer(minLength: 1)
                            Text(Format.beijing(item.post.published) + " 发布").foregroundStyle(.secondary)
                        }
                    }.lineLimit(1)
                } else {
                    Text(archive.lastSuccess == nil ? (model.radarBusy ? "正在获取公开帖子和回复…" : "点击查看 X 动态和监测设置") : "近期未识别到明确的重置消息")
                        .foregroundStyle(.secondary)
                }
            }.font(.system(size: 12)).padding(.horizontal, 14).padding(.vertical, 11)
                .background(color.opacity(0.075), in: RoundedRectangle(cornerRadius: 13))
                .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(color.opacity(0.16)))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).help("查看 X 动态、公开来源及通知设置。时间均为北京时间。")
    }
}

struct RadarPage: View {
    @ObservedObject var model: MonitorModel
    @ObservedObject var services: SystemServices
    @State private var all = false
    @State private var testing = false
    @State private var interval = ""
    @FocusState private var editing: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 8) {
                BrandMark(size: 35)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 7) {
                        Text("Tibo").font(.system(size: 17, weight: .semibold))
                        Link("@thsottiaux", destination: URL(string: "https://x.com/thsottiaux")!).font(.callout)
                    }
                    Text("免费公开镜像   ·   帖子与回复   ·   北京时间").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button { model.checkRadar() } label: {
                    Label(model.radarBusy ? "检查中…" : "立即检查", systemImage: "arrow.clockwise")
                }.disabled(model.radarBusy).keyboardShortcut("r")
            }
            controls
            HStack(spacing: 10) {
                Picker("显示消息", selection: $all) {
                    Text("额度动态").tag(false)
                    Text("全部帖子").tag(true)
                }.labelsHidden().pickerStyle(.segmented).frame(width: 182)
                Spacer()
                Text("公开源可能延迟或漏帖").font(.caption).foregroundStyle(.secondary)
            }
            let items = model.radar.items.filter { all || !$0.signals.isEmpty }
            if items.isEmpty {
                ContentUnavailableView(model.radarProblem ? "暂时无法获取动态" : model.radarBusy ? "正在读取公开消息" : "暂无相关消息",
                                       systemImage: "antenna.radiowaves.left.and.right",
                                       description: Text("仅在检测到明确的额度公告时提醒。"))
            } else {
                ScrollView {
                    LazyVStack(spacing: 12) {
                        ForEach(items) { item in
                            RadarRow(model: model, item: item)
                        }
                    }.padding(.bottom, 20)
                }.scrollBounceBehavior(.basedOnSize).id(all)
            }
        }.padding(.horizontal, 22)
         .onAppear { interval = String(max(model.settings.radarInterval, 1)) }
         .onChange(of: editing) { _, focused in if !focused { commitInterval() } }
    }

    private func commitInterval() {
        let previous = model.settings.radarInterval
        if previous > 0, let n = Int(interval), (1...1440).contains(n), n != previous { model.radarInterval(n) }
        interval = String(max(1, model.settings.radarInterval))
    }

    private var controls: some View {
        Card {
            HStack(spacing: 7) {
                Circle().fill(model.radarProblem ? .orange : model.settings.radarInterval == 0 ? .secondary : Palette.color(100))
                    .frame(width: 7, height: 7)
                Text(model.radarStatus).fontWeight(.medium)
                if let source = model.radar.source, !model.radarProblem { PlanBadge(text: source.name) }
                Spacer(minLength: 2)
                Text(model.radarLast).monospacedDigit().foregroundStyle(.secondary)
            }
            if let error = model.radarError {
                Text(error).foregroundStyle(.orange)
            } else if model.radar.failures > 0 {
                Text("所有来源均检查失败，仅显示历史。" + (model.radarNext.map { "下次重试 " + Format.beijing($0) } ?? ""))
                    .foregroundStyle(.orange)
            } else if !model.radar.failed.isEmpty {
                Text(model.radar.failed.map(\.name).joined(separator: "、") + " 无响应或内容无效，已切换来源。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Divider()
            HStack(spacing: 7) {
                Toggle("自动检查", isOn: Binding(get: { model.settings.radarInterval > 0 },
                    set: { model.radarInterval($0 ? 5 : 0); interval = $0 ? "5" : "1" }))
                if model.settings.radarInterval > 0 {
                    Text("每")
                    TextField("分钟", text: $interval).textFieldStyle(.roundedBorder).multilineTextAlignment(.center)
                        .frame(width: 46).focused($editing).onSubmit { commitInterval(); editing = false }
                        .help("输入 1 至 1440，按回车保存")
                    Text("分钟")
                }
                Spacer()
                Toggle("X 提醒", isOn: Binding(get: { model.radarAlerts && services.permitted }, set: { on in
                    if !on { model.update { $0.radarAlerts = false } }
                    else if services.authorization == .denied { services.openNotificationSettings() }
                    else {
                        Task {
                            guard await services.enableAlerts() else { return }
                            model.update { $0.radarAlerts = true }
                        }
                    }
                })).disabled(services.requesting)
                Button("测试通知") {
                    testing = true
                    Task {
                        _ = await services.testRadar(model.radar.items.first)
                        testing = false
                    }
                }.disabled(testing || !services.permitted)
            }.toggleStyle(.switch).controlSize(.small)
            if services.authorization == .denied {
                Button("在系统设置中允许通知") { services.openNotificationSettings() }
            } else if let result = services.testResult {
                Label(result, systemImage: "bell.badge").font(.caption).foregroundStyle(.secondary)
            }
        }.font(.callout)
    }
}

private struct RadarRow: View {
    @ObservedObject var model: MonitorModel
    let item: RadarItem
    @State private var expanded = false
    var body: some View {
        Card {
            HStack(spacing: 7) {
                Text(Format.beijing(item.post.published, year: true)).monospacedDigit()
                Text(item.post.isReply ? "回复" : "帖子")
                Spacer()
                Button { NSWorkspace.shared.open(item.post.url) } label: {
                    Label("查看原文", systemImage: "arrow.up.right")
                }.buttonStyle(.link)
            }.font(.callout).foregroundStyle(.secondary)
            ForEach(Array(item.signals.enumerated()), id: \.offset) { _, signal in
                VStack(alignment: .leading, spacing: 5) {
                    Label(signal.kind == .upcoming ? "额度重置预告" : signal.summary, systemImage: signal.kind == .upcoming ? "clock" : signal.kind == .completed ? "checkmark.circle" : "slider.horizontal.3")
                        .font(.headline).foregroundStyle(signal.kind == .upcoming ? forecastColor : Palette.color(100))
                    Text("套餐 \(signal.plans ?? "未知")    ·    范围 \(signal.scope ?? "未知")")
                        .foregroundStyle(.secondary)
                    if signal.kind == .upcoming {
                        TimelineView(.periodic(from: .now, by: 30)) { context in
                            let extra = signal.expected.map { $0 > context.date ? "  ·  还剩 " + Format.countdown($0, now: context.date) : "  ·  预告时间已过" } ?? ""
                            Text(Format.expected(signal) + extra).monospacedDigit()
                        }
                    }
                }.font(.callout)
            }
            Text(verbatim: item.post.text).font(.system(size: 12.5)).lineSpacing(2)
                .lineLimit(expanded ? nil : 4).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            if item.post.text.count > 180 || item.post.text.contains("\n") {
                Button(expanded ? "收起" : "展开全文") { expanded.toggle() }.buttonStyle(.link).font(.caption)
            }
            if item.confirmsReset {
                Divider()
                let check = model.radar.checks[item.id]
                HStack {
                    Text(check.map { "核对于 " + Format.beijing($0.date) } ?? "公告不代表账号额度已恢复")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(model.verifying.contains(item.id) ? "核对中…" : "核对当前额度") { model.verifyRadar([item.id]) }
                        .controlSize(.small).disabled(!model.verifying.isEmpty || model.profiles.isEmpty)
                }.font(.callout)
                if let check {
                    ForEach(model.profiles) { p in
                        if let outcome = check.outcomes[p.id] {
                            LabeledContent(p.name, value: outcome.rawValue).font(.callout)
                        }
                    }
                }
            }
        }
    }
}
