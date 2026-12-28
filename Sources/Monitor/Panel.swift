import SwiftUI
import UsageCore

struct WindowRow: View {
    let window: QuotaWindow
    let now: Date
    let selected: Bool
    let cached: Bool
    var body: some View {
        let value = window.value(at: now)
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(window.label + (window.slot == "spend" || window.duration == nil ? "" : "额度"))
                    .font(.system(size: 13, weight: .medium))
                if selected {
                    Image(systemName: "menubar.rectangle").font(.system(size: 11)).foregroundStyle(.secondary)
                        .help("菜单栏正在显示这个周期")
                }
                Spacer()
                if value != nil { Text(cached ? "上次剩余" : "剩余").font(.caption).foregroundStyle(.secondary) }
                Text(value == nil ? (window.isDue(now) ? "待确认" : "不可用") : Format.percent(value))
                    .font(.system(size: value == nil ? 14 : 23, weight: .semibold, design: .rounded))
                    .monospacedDigit().foregroundStyle(Palette.color(value))
            }
            QuotaBar(value: value)
            HStack(spacing: 4) {
                if let reset = window.reset {
                    Image(systemName: "clock.arrow.circlepath").font(.system(size: 11))
                    Text(Format.resetDate(reset, now: now) + " 重置")
                    Spacer()
                    Text(Format.countdown(reset, now: now)).monospacedDigit()
                } else {
                    Text("重置时间不可用")
                }
            }.font(.system(size: 11.5)).foregroundStyle(.secondary)
             .help(window.reset?.formatted(date: .long, time: .standard) ?? "服务端没有返回重置时间")
        }.accessibilityElement(children: .combine)
    }
}

struct AccountCard: View {
    @ObservedObject var model: MonitorModel
    let profile: Profile
    let state: AccountState
    @State private var expanded = false
    @Environment(\.colorScheme) private var colorScheme
    var body: some View {
        let snapshot = state.snapshot
        let choice = snapshot?.choice(profile.preference, at: model.now)
        let now = model.now
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 7) {
                Text(profile.name).font(.system(size: 15, weight: .semibold)).lineLimit(1).help(profile.name)
                if let snapshot { PlanBadge(text: snapshot.planTitle) }
                Spacer(minLength: 2)
                if state.inProgress {
                    ProgressView().controlSize(.small).frame(width: 17, height: 17)
                } else if let snapshot {
                    Text(state.isCached ? "历史快照" : Format.freshness(snapshot.date, now: now))
                        .font(.caption).foregroundStyle(.secondary).help(snapshot.date.formatted(date: .long, time: .standard))
                }
                if snapshot != nil {
                    Button { expanded.toggle() } label: {
                        Image(systemName: "chevron.down").font(.system(size: 11, weight: .semibold))
                            .rotationEffect(.degrees(expanded ? 180 : 0)).foregroundStyle(.secondary)
                            .frame(width: 18, height: 20).contentShape(Rectangle())
                    }.buttonStyle(.plain).help("账号详情与显示选项").accessibilityLabel("账号详情与显示选项")
                }
            }
            if let error = state.problem {
                Label(error.localizedDescription, systemImage: "exclamationmark.triangle").font(.callout)
                    .foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            if let issue = state.localError {
                Text(issue).font(.caption).foregroundStyle(.orange)
            }
            if let snapshot {
                if snapshot.allowed == false {
                    Label("当前常规用量受限", systemImage: "pause.circle.fill").font(.callout).foregroundStyle(.orange)
                }
                if snapshot.buckets.isEmpty { Text("额度不可用").foregroundStyle(.secondary) }
                ForEach(snapshot.buckets) { bucket in
                    if bucket.name != "Codex" || snapshot.buckets.count > 1 {
                        Text(bucket.name).font(.subheadline.bold()).foregroundStyle(.secondary)
                    }
                    if let warning = bucket.warning {
                        Text(warning).font(.callout).foregroundStyle(.orange)
                    }
                    if bucket.windows.isEmpty { Text("周期额度不可用").font(.callout).foregroundStyle(.secondary) }
                    ForEach(bucket.windows) { window in
                        WindowRow(window: window, now: now, selected: profile.pinned && choice?.id == window.id, cached: state.isCached)
                    }
                }
                if expanded { details(snapshot) }
            } else if state.problem == nil {
                Text(state.inProgress ? "正在读取 Codex 额度…" : "暂无数据，请手动刷新。").font(.callout).foregroundStyle(.secondary).frame(height: 50)
            }
            if state.problem != nil {
                HStack {
                    Button("重试") { model.refresh(profile.id) }.disabled(state.inProgress)
                    Button("管理账号", action: model.showAccounts)
                }.controlSize(.small)
            }
        }.padding(.horizontal, 15).padding(.vertical, 14)
         .background(colorScheme == .light ? Color.white.opacity(0.77) : Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
         .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).stroke(Color.primary.opacity(0.07), lineWidth: 0.7))
    }
    @ViewBuilder
    func details(_ snapshot: Snapshot) -> some View {
        Divider()
        VStack(spacing: 7) {
            ForEach(snapshot.buckets) { bucket in
                LabeledContent(bucket.name + " 点数", value: bucket.credits ?? "不可用")
                if bucket.unlimitedSpend { LabeledContent("个人支出限额", value: "不限额") }
            }
            LabeledContent("可用重置次数", value: snapshot.resetCredits.map(String.init) ?? "不可用")
            LabeledContent("常规使用权限", value: snapshot.allowed.map { $0 ? "可用" : "受限" } ?? "未知")
            LabeledContent("上次成功同步", value: snapshot.date.formatted(date: .abbreviated, time: .standard))
            if profile.pinned {
                WindowPicker(model: model, profile: profile, snapshot: snapshot)
            }
            HStack {
                Button("使用历史") { model.showHistory(profile.id) }
                Spacer()
                Button("刷新此账号") { model.refresh(profile.id) }.disabled(state.inProgress)
            }.controlSize(.small)
        }.font(.callout)
    }
}

struct Panel: View {
    @ObservedObject var model: MonitorModel
    @State private var height: CGFloat = 185
    var maxHeight: CGFloat = 480
    var onResize: (CGSize) -> Void = { _ in }
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 9) {
                BrandMark()
                VStack(alignment: .leading, spacing: 2) {
                    Text("Codex Radar").font(.system(size: 14, weight: .semibold))
                    Text(model.settings.refreshMinutes == 0 ? "额度手动刷新" : "额度每 \(model.settings.refreshMinutes) 分钟刷新")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Spacer()
                ToolButton(symbol: "arrow.clockwise", label: "刷新账号及已开启的 X 监测") { model.refresh(); if model.settings.radarInterval > 0 { model.checkRadar() } }
                    .disabled(model.isRefreshing).keyboardShortcut("r")
                ToolButton(symbol: model.settings.alerts ? "bell" : "bell.slash",
                           label: model.settings.alerts ? "管理额度提醒" : "开启额度提醒") {
                    if model.settings.alerts || model.services.authorization == .denied { model.showPreferences() }
                    else { model.enableAlerts(true) }
                }
                ToolButton(symbol: "gearshape", label: "设置", action: model.showPreferences).keyboardShortcut(",")
            }.padding(.horizontal, 16).padding(.vertical, 14)
            ScrollView {
                VStack(spacing: 10) {
                    if let issue = model.issue { Text(issue).font(.callout).foregroundStyle(.orange) }
                    RadarStrip(model: model)
                    if model.profiles.isEmpty {
                        ContentUnavailableView("添加第一个账号", systemImage: "person.crop.circle.badge.plus",
                                               description: Text("使用本机 Codex 或独立登录 ChatGPT"))
                            .frame(height: 155)
                    }
                    ForEach(model.profiles) { p in
                        if let state = model.accounts[p.id] {
                            AccountCard(model: model, profile: p, state: state)
                        }
                    }
                }.padding(.horizontal, 12).padding(.bottom, 1)
                    .background(GeometryReader { size in
                        Color.clear.onChange(of: size.size.height, initial: true) { _, h in height = ceil(h) }
                    })
            }.scrollBounceBehavior(.basedOnSize).frame(height: min(maxHeight, height))
            HStack(spacing: 17) {
                Button(action: model.showAccounts) {
                    Label(model.profiles.count < 2 ? "添加账号" : "管理账号", systemImage: model.profiles.count < 2 ? "person.badge.plus" : "person.2")
                }
                Button { model.showHistory(nil) } label: { Label("使用历史", systemImage: "chart.xyaxis.line") }
                    .disabled(model.profiles.isEmpty)
                Spacer()
                ToolButton(symbol: "power", label: "退出 Codex Radar", size: 13) { NSApp.terminate(nil) }.keyboardShortcut("q")
            }.buttonStyle(.plain).foregroundStyle(.secondary).font(.system(size: 12, weight: .medium))
             .padding(.horizontal, 17).padding(.vertical, 9)
        }.frame(width: 382).fixedSize().tint(Palette.accent)
            .background(GeometryReader { size in
                Color.clear.onChange(of: size.size, initial: true) { _, newSize in
                    onResize(newSize)
                }
            })
    }
}
