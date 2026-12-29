import SwiftUI
import ServiceManagement
import UsageCore

struct SettingsView: View {
    @ObservedObject var model: MonitorModel
    @ObservedObject var services: SystemServices
    init(model: MonitorModel) {
        self.model = model
        self.services = model.services
    }
    var body: some View {
        VStack(spacing: 0) {
            Picker("页面", selection: $model.section) {
                ForEach(SectionID.allCases, id: \.self) { section in
                    Text(section.rawValue).tag(section)
                }
            }
            .labelsHidden().pickerStyle(.segmented).frame(width: 374)
            .padding(.top, 12).padding(.bottom, 16)
            if let issue = model.issue ?? services.errorMessage {
                HStack {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text(issue).font(.callout).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    ToolButton(symbol: "xmark", label: "关闭提示", size: 11) {
                        model.issue = nil; services.errorMessage = nil
                    }
                }.padding(.leading, 12).padding(.vertical, 4).padding(.trailing, 4)
                 .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 9)).padding(.horizontal, 22).padding(.bottom, 10)
            }
            switch model.section {
            case .accounts: AccountsPage(model: model)
            case .history: HistoryPage(model: model)
            case .radar: RadarPage(model: model, services: services)
            case .preferences: PreferencesPage(model: model, services: services)
            }
        }.frame(minWidth: 516, maxWidth: .infinity, minHeight: 430, maxHeight: .infinity, alignment: .top)
         .background(Color(nsColor: .windowBackgroundColor)).tint(Palette.accent)
         .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
             services.refresh()
         }
    }
}

struct Card<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 12) { content() }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(15)
            .background(Color(nsColor: .controlBackgroundColor).opacity(0.72), in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.primary.opacity(0.08)))
    }
}

struct PageHeader: View {
    let title: String
    let subtitle: String
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.system(size: 19, weight: .semibold))
            Text(subtitle).font(.system(size: 12)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

private enum Edit: Identifiable {
    case new, rename(Profile)
    var id: String { switch self { case .new: "new"; case .rename(let p): p.id.uuidString } }
}

struct AccountsPage: View {
    @ObservedObject var model: MonitorModel
    @State private var edit: Edit?
    @State private var removal: Profile?
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 13) {
                HStack(alignment: .top) {
                    PageHeader(title: "监测账号", subtitle: "最多在菜单栏并排显示两个账号。")
                    Button { edit = .new } label: { Label("添加账号", systemImage: "plus") }
                        .buttonStyle(.borderedProminent).disabled(model.signingIn != nil)
                }
                if model.profiles.isEmpty {
                    ContentUnavailableView("还没有账号", systemImage: "person.2", description: Text("添加本机 Codex 登录，或用浏览器授权独立账号。"))
                        .frame(maxWidth: .infinity, minHeight: 190)
                }
                ForEach(model.settings.profiles) { p in
                    if let state = model.accounts[p.id] {
                        Card {
                            HStack(spacing: 11) {
                                ZStack {
                                    Circle().fill(Palette.accent.opacity(0.12))
                                    Image(systemName: p.isDefault ? "desktopcomputer" : "person.fill").foregroundStyle(Palette.color(100))
                                }.frame(width: 36, height: 36)
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 6) {
                                        Text(p.name).font(.headline).lineLimit(1).help(p.name)
                                        if let last = state.snapshot { PlanBadge(text: last.planTitle) }
                                    }
                                    Text(p.isDefault ? "本机 Codex 登录" : "独立登录 · 系统钥匙串").font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if state.inProgress && model.signingIn != p.id { ProgressView().controlSize(.small) }
                                Button("改名") { edit = .rename(p) }.controlSize(.small)
                                Menu {
                                    Button("立即刷新") { model.refresh(p.id) }
                                    Button("查看历史") { model.showHistory(p.id) }
                                    if !p.isDefault {
                                        Button("重新登录") { model.signIn(p) }.disabled(model.signingIn != nil)
                                    }
                                    Divider()
                                    Button("移除账号…", role: .destructive) { removal = p }
                                } label: {
                                    Image(systemName: "ellipsis.circle").frame(width: 20, height: 22)
                                }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().disabled(state.inProgress)
                                 .help("更多账号选项")
                            }
                            if model.signingIn == p.id {
                                HStack {
                                    ProgressView().controlSize(.small)
                                    Text(model.authURL == nil ? "正在连接 Codex…" : "请在浏览器选择要添加的账号。")
                                        .font(.callout)
                                    Spacer()
                                    if model.authURL != nil { Button("重新打开") { model.openBrowser() } }
                                    Button("取消") { model.loginTask?.cancel() }
                                }.controlSize(.small)
                            } else if let problem = state.problem {
                                HStack {
                                    Text(problem.localizedDescription).font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                                    Spacer()
                                    if !p.isDefault && problem.hidesData {
                                        Button("重新登录") { model.signIn(p) }.disabled(model.signingIn != nil || state.inProgress)
                                    } else {
                                        Button("重试") { model.refresh(p.id) }.disabled(state.inProgress)
                                    }
                                }.controlSize(.small)
                            }
                            Divider()
                            HStack {
                                Toggle("显示在菜单栏", isOn: Binding(get: { p.pinned }, set: { on in
                                    _ = model.update { $0.setPin(p.id, to: on) }
                                })).toggleStyle(.switch).controlSize(.small).fixedSize()
                                Spacer()
                                if p.pinned, let snapshot = state.snapshot {
                                    WindowPicker(model: model, profile: p, snapshot: snapshot)
                                        .labelsHidden().frame(maxWidth: 225).help("选择菜单栏显示的周期")
                                } else if !p.pinned && model.settings.pins.count == 2 {
                                    Text("开启后替换第二项").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
                Label {
                    Text("独立账号会在默认浏览器打开官方登录页，不会切换本机 Codex 账号。每个账号单独保存额度记录，移除时会清除对应数据。")
                        .fixedSize(horizontal: false, vertical: true)
                } icon: { Image(systemName: "lock.shield") }
                .font(.callout).foregroundStyle(.secondary).padding(.top, 2)
            }.padding(.horizontal, 23).padding(.bottom, 22).padding(.top, 2)
        }.scrollBounceBehavior(.basedOnSize)
         .sheet(item: $edit) { mode in
            switch mode {
            case .new: ProfileEditor(model: model, profile: nil)
            case .rename(let p): ProfileEditor(model: model, profile: p)
            }
         }
         .alert("移除「\(removal?.name ?? "")」？", isPresented: Binding(get: { removal != nil }, set: { if !$0 { removal = nil } }), presenting: removal) { p in
             Button("移除", role: .destructive) { model.remove(p) }
             Button("取消", role: .cancel) {}
         } message: { p in
             Text(p.isDefault ? "仅清除监测工具内该账号的设置和历史，不会退出本机 Codex。" : "将退出此独立登录，清除对应的钥匙串凭据、设置和本机历史。此操作无法撤销。")
         }
    }
}

struct WindowPicker: View {
    @ObservedObject var model: MonitorModel
    let profile: Profile
    let snapshot: Snapshot
    var body: some View {
        Picker("菜单栏", selection: Binding<String>(
            get: { profile.preference ?? "" },
            set: { choice in _ = model.update { s in
                if let i = s.profiles.firstIndex(where: { $0.id == profile.id }) { s.profiles[i].preference = choice.nonempty }
            }}
        )) {
            Text("自动 · 主额度池最低剩余").tag("")
            ForEach(snapshot.windows) { window in Text(snapshot.title(for: window)).tag(window.id) }
            if let id = profile.preference, !snapshot.windows.contains(where: { $0.id == id }) { Text("原周期不可用").tag(id) }
        }.controlSize(.small)
    }
}

struct ProfileEditor: View {
    @ObservedObject var model: MonitorModel
    let profile: Profile?
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var local = false
    init(model: MonitorModel, profile: Profile?) {
        self.model = model
        self.profile = profile
        _name = State(initialValue: profile?.name ?? "")
    }
    private var clean: String? { name.nonempty }
    private var duplicate: Bool { model.settings.profiles.contains { $0.id != profile?.id && $0.name == clean } }
    var body: some View {
        VStack(alignment: .leading, spacing: 17) {
            Text(profile == nil ? "添加账号" : "修改账号名称").font(.title3.bold())
            TextField("账号名称，例如 工作、个人", text: $name).textFieldStyle(.roundedBorder)
                .onChange(of: name) { _, value in if value.count > 32 { name = String(value.prefix(32)) } }
            if duplicate { Text("已有同名账号，请使用不同的名称。").font(.caption).foregroundStyle(.orange) }
            if profile == nil {
                if !model.settings.profiles.contains(where: \.isDefault) {
                    Picker("登录方式", selection: $local) {
                        Text("独立登录 ChatGPT").tag(false)
                        Text("使用本机 Codex 登录").tag(true)
                    }.pickerStyle(.radioGroup)
                }
                Text(local ? "使用本机已有的 Codex 登录，账号变化时将暂停同步。" : "点击后在浏览器完成 OpenAI 授权。请选择不同的 ChatGPT 账号。登录凭据由本机 Codex 保存在系统钥匙串中。")
                    .fixedSize(horizontal: false, vertical: true).foregroundStyle(.secondary).font(.callout)
            }
            HStack {
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(profile == nil ? (local ? "添加" : "打开登录页") : "保存") {
                    guard let clean else { return }
                    if let profile {
                        _ = model.update { s in
                            if let i = s.profiles.firstIndex(where: { $0.id == profile.id }) { s.profiles[i].name = clean }
                        }
                    } else if local { model.addDefault(name: clean) }
                    else { model.addIndependent(name: clean) }
                    dismiss()
                }.keyboardShortcut(.defaultAction).disabled(clean == nil || duplicate)
            }
        }.padding(24).frame(width: 380)
    }
}

struct PreferencesPage: View {
    @ObservedObject var model: MonitorModel
    @ObservedObject var services: SystemServices
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Card {
                    LabeledContent("账号额度刷新") {
                        Picker("自动刷新", selection: Binding(get: { model.settings.refreshMinutes }, set: { value in model.interval(value) })) {
                            ForEach([1, 3, 5, 10, 15, 30, 60, 0], id: \.self) { n in
                                Text(n == 0 ? "仅手动" : "每 \(n) 分钟").tag(n)
                            }
                        }.labelsHidden().frame(width: 130)
                    }
                    Divider()
                    LabeledContent("菜单栏布局") {
                        Picker("菜单栏布局", selection: Binding(
                            get: { model.settings.menuLayout ?? .automatic },
                            set: { mode in _ = model.update { $0.menuLayout = mode } }
                        )) {
                            Text("自动适应").tag(MenuLayout.automatic)
                            Text("优先单行").tag(MenuLayout.horizontal)
                            Text("紧凑双行").tag(MenuLayout.stacked)
                            Text("仅图标").tag(MenuLayout.icon)
                        }.labelsHidden().frame(width: 130)
                    }
                    switchRow("菜单栏显示账号简称", setting(\.showNames))
                        .disabled(model.settings.menuLayout == .icon)
                    Text("自动模式在刘海屏上优先上下显示两个账号。按住 ⌘ 拖动可调整位置。")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Divider()
                    switchRow("登录 Mac 时自动启动", Binding(get: {
                        services.loginItem == .enabled || services.loginItem == .requiresApproval
                    }, set: { value in services.changeLoginItem(value) }))
                    if services.loginItem == .requiresApproval || services.showLoginHelp {
                        Button("打开系统设置中的登录项") { SMAppService.openSystemSettingsLoginItems() }
                    }
                }
                PhonePushSettings()
                Card {
                    switchRow("额度提醒", Binding(get: { model.settings.alerts }, set: { value in model.enableAlerts(value) })).disabled(services.requesting)
                    Text("剩余低于 20%、10% 或 5% 时提醒。每次跨过多个阈值只发送最紧急的一条。收到额度回升或恢复可用的确认后再通知。")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    if services.authorization == .denied {
                        Button("在系统设置中允许通知") { services.openNotificationSettings() }
                    } else if model.settings.alerts && services.permitted {
                        Button("发送测试通知") {
                            services.post(title: "Codex Radar", body: "测试通知已送达，额度提醒已开启。", group: "test")
                        }.controlSize(.small)
                    }
                }
                Card {
                    switchRow("在本机记录历史", setting(\.keepHistory))
                    Text("按账号保留最近 90 天的额度采样。每日 Token 来自官方统计，与额度百分比分开显示。关闭后停止新增，不删除已有记录。")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    Text("Codex Radar  \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")")
                    Spacer()
                    Text("使用本机 OpenAI Codex")
                }.font(.caption).foregroundStyle(.secondary)
            }.padding(.horizontal, 23).padding(.bottom, 18).padding(.top, 2)
        }.toggleStyle(.switch).controlSize(.small).scrollBounceBehavior(.basedOnSize)
    }
    func switchRow(_ title: String, _ state: Binding<Bool>) -> some View {
        LabeledContent(title) {
            Toggle(title, isOn: state).labelsHidden().accessibilityLabel(title)
        }
    }
    func setting(_ keyPath: WritableKeyPath<MonitorSettings, Bool>) -> Binding<Bool> {
        Binding(get: { model.settings[keyPath: keyPath] }, set: { value in
            _ = model.update { $0[keyPath: keyPath] = value }
        })
    }
}
