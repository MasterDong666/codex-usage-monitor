import SwiftUI
import UsageCore

struct PhonePushSettings: View {
    @State private var presented = false

    var body: some View {
        Card {
            HStack(spacing: 12) {
                Image(systemName: "iphone.radiowaves.left.and.right")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(Palette.color(100))
                    .frame(width: 34, height: 34)
                    .background(Palette.accent.opacity(0.11), in: RoundedRectangle(cornerRadius: 9))
                VStack(alignment: .leading, spacing: 4) {
                    Text("手机推送").font(.headline)
                    Text("云端监测重置消息，Mac 关机后仍可提醒。")
                        .foregroundStyle(.secondary).font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Button("配置与状态…") { presented = true }.fixedSize()
            }
        }
        .sheet(isPresented: $presented) { PhonePushPanel() }
    }
}

struct PhonePushPanel: View {
    @Environment(\.dismiss) private var dismiss
    private static let keychain = PhonePushKeychain()
    @State private var pairing: PhonePairing?
    @State private var address = ""
    @State private var secret = ""
    @State private var status: PhonePushStatus?
    @State private var busy = false
    @State private var loaded = false
    @State private var problem: PhonePushError?
    @State private var tested = false
    @State private var removing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("手机推送").font(.title2.bold())
                Spacer()
                Link(destination: URL(string: "https://github.com/MasterDong666/codex-usage-monitor/blob/main/docs/Cloud.md")!) {
                    Label("部署指南", systemImage: "arrow.up.right.square")
                }
            }
            if let pairing {
                paired(pairing)
            } else if loaded {
                setup
            }
            if let problem {
                Label(problem.localizedDescription, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange).font(.callout).fixedSize(horizontal: false, vertical: true)
            } else if tested {
                Label("Bark 已接受测试请求，请在设备上确认通知。", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(Palette.color(100)).font(.callout)
            }
            Text("Apple Watch 可在 iPhone 的 Watch App 中开启 Bark 通知镜像。")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Divider()
            HStack {
                if pairing != nil {
                    Button("移除配对…", role: .destructive) { removing = true }.disabled(busy)
                }
                if busy { ProgressView().controlSize(.small).padding(.horizontal, 4) }
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction).disabled(busy)
                if !loaded {
                    Button("重试") { Task { await load() } }.disabled(busy)
                } else if pairing == nil {
                    Button("验证并保存") { Task { await save() } }
                        .keyboardShortcut(.defaultAction).disabled(busy || secret.isEmpty || address.isEmpty)
                }
            }
        }
        .padding(22).frame(width: 460).controlSize(.regular).tint(Palette.accent)
        .interactiveDismissDisabled(busy)
        .task { await load() }
        .onDisappear { secret = ""; pairing = nil }
        .alert("移除本机配对？", isPresented: $removing) {
            Button("移除", role: .destructive) { Task { await remove() } }
            Button("取消", role: .cancel) {}
        } message: {
            Text("仅删除此 Mac 钥匙串中的地址和配对密钥。云端监测和推送会继续运行，若要停止，请在 Cloudflare 移除定时触发器。")
        }
    }

    private var setup: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("先在 iPhone 安装 Bark，再按指南部署自己的 Cloudflare Worker。云端只监测公开消息。")
                .fixedSize(horizontal: false, vertical: true).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 5) {
                Text("Worker 地址").fontWeight(.medium)
                TextField("https://radar.example.workers.dev", text: Binding(get: { address }, set: { value in
                    if value != address { secret = ""; problem = nil }
                    address = value
                })).textFieldStyle(.roundedBorder).autocorrectionDisabled()
            }
            VStack(alignment: .leading, spacing: 5) {
                Text("配对密钥").fontWeight(.medium)
                SecureField("部署时生成的 64 位密钥", text: $secret)
                    .textFieldStyle(.roundedBorder).privacySensitive().disabled(address.isEmpty)
                    .onChange(of: secret) { _, _ in problem = nil }
                Text("地址和密钥会一起保存在本机钥匙串。请勿填写 Bark 设备密钥。")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }.disabled(busy)
    }

    private func paired(_ pairing: PhonePairing) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(pairing.address, systemImage: "lock.fill")
                .lineLimit(1).truncationMode(.middle).help(pairing.address)
                .font(.callout).foregroundStyle(.secondary)
            if let status {
                TimelineView(.periodic(from: .now, by: 60)) { context in
                    PhonePushReadout(status: status, now: context.date)
                }
            }
            HStack {
                Button("刷新状态") { Task { await check(pairing, .status) } }
                Spacer()
                Button("发送测试通知") { Task { await check(pairing, .test) } }
                    .buttonStyle(.borderedProminent)
                    .disabled(status?.configured != true)
            }.disabled(busy)
        }
    }

    private func perform(_ operation: () async throws -> Void) async {
        guard !busy else { return }
        busy = true
        tested = false
        problem = nil
        defer { busy = false }
        do { try await operation() }
        catch {
            status = nil
            problem = error as? PhonePushError ?? .keychain
        }
    }

    private func load() async {
        await perform {
            pairing = try await Self.keychain.load()
            loaded = true
            if let pairing { status = try await pairing.fetch(.status) }
        }
    }

    private func save() async {
        await perform {
            let candidate = try PhonePairing(address: address, secret: secret)
            let result = try await candidate.fetch(.status)
            guard result.configured else { throw PhonePushError.notConfigured }
            try await Self.keychain.save(candidate)
            secret = ""
            address = ""
            pairing = candidate
            status = result
        }
    }

    private func check(_ pairing: PhonePairing, _ action: PhonePairing.Action) async {
        await perform {
            let result = try await pairing.fetch(action)
            if action == .test {
                guard result.configured, let date = result.lastTest, date != status?.lastTest
                else { throw PhonePushError.response }
                tested = true
            }
            status = result
        }
    }

    private func remove() async {
        await perform {
            try await Self.keychain.remove()
            pairing = nil
            status = nil
        }
    }
}

struct PhonePushReadout: View {
    let status: PhonePushStatus
    let now: Date

    private var indicator: (String, Color) {
        switch status.health(at: now) {
        case .unconfigured: ("云端配置不完整", .orange)
        case .waiting: ("等待首次检查", .secondary)
        case .stale: ("状态已过期，请刷新", .orange)
        case .feedIssue: ("消息源异常", .orange)
        case .pushIssue: ("推送异常或等待重试", .orange)
        case .running: ("云端监测中", Palette.color(100))
        }
    }

    var body: some View {
        Card {
            HStack(spacing: 6) {
                Circle().fill(indicator.1).frame(width: 7, height: 7)
                Text(indicator.0).font(.headline).foregroundStyle(indicator.1)
                Spacer()
                Text("每 \(status.intervalMinutes) 分钟 · 北京时间")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Divider()
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 9) {
                    reading("最近检查", status.lastAttempt)
                    reading("最近成功", status.lastSuccess)
                }
                Spacer()
                VStack(alignment: .leading, spacing: 9) {
                    reading("公告推送", status.lastPush)
                    reading("测试推送", status.lastTest)
                }
            }
            HStack {
                Text("消息源  " + (status.source?.name ?? "未知"))
                Spacer()
                Text("连续失败 \(status.failures) 次  ·  待推送 \(status.pending) 条")
            }.font(.caption).foregroundStyle(.secondary)
        }
    }

    private func reading(_ title: String, _ date: Date?) -> some View {
        HStack(spacing: 7) {
            Text(title).foregroundStyle(.secondary)
            Text(date.map { Format.beijing($0) } ?? "—").monospacedDigit()
        }.font(.callout)
    }
}
