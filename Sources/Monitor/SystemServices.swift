import Foundation
import ServiceManagement
import UserNotifications
import AppKit
import UsageCore

final class NotificationPresenter: NSObject, UNUserNotificationCenterDelegate, Sendable {
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completion: @escaping () -> Void) {
        defer { completion() }
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier,
              let id = response.notification.request.content.userInfo["radarPost"] as? String,
              let url = RadarPost.url(for: id) else { return }
        Task { @MainActor in NSWorkspace.shared.open(url) }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler handler: @escaping (UNNotificationPresentationOptions) -> Void) {
        handler([.banner, .list, .sound])
    }
}

@MainActor
final class SystemServices: ObservableObject {
    @Published var authorization: UNAuthorizationStatus = .notDetermined
    @Published var loginItem = SMAppService.mainApp.status
    @Published var errorMessage: String?
    @Published var testResult: String?
    @Published var requesting = false
    @Published var showLoginHelp = false
    private let center = UNUserNotificationCenter.current()
    private let presenter = NotificationPresenter()
    init() { center.delegate = presenter }
    var permitted: Bool { authorization == .authorized || authorization == .provisional }
    nonisolated static func permission() async -> UNAuthorizationStatus {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }
    func refresh() {
        loginItem = SMAppService.mainApp.status
        Task { authorization = await Self.permission() }
    }
    func enableAlerts() async -> Bool {
        requesting = true
        defer { requesting = false }
        do {
            let granted = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
            authorization = await Self.permission()
            if !granted { errorMessage = MonitorError.noPermission.localizedDescription }
            return granted
        } catch { errorMessage = MonitorError.noPermission.localizedDescription; return false }
    }
    func openNotificationSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") { NSWorkspace.shared.open(url) }
    }
    func changeLoginItem(_ enabled: Bool) {
        showLoginHelp = false
        do {
            if enabled { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
            loginItem = SMAppService.mainApp.status
            if loginItem == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
            if enabled && loginItem != .enabled && loginItem != .requiresApproval {
                showLoginHelp = true
                errorMessage = "系统未确认登录项，请在系统设置中检查“登录时打开”。"
            }
        } catch {
            loginItem = SMAppService.mainApp.status
            showLoginHelp = true
            errorMessage = "无法修改登录项。请将应用放入“应用程序”后，在系统设置的“登录时打开”列表中管理。"
        }
    }
    // UNUserNotificationCenter calls completion handlers on a private queue.
    // Do not let the legacy Objective-C blocks inherit this class's MainActor.
    func post(title: String, body: String, group: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.threadIdentifier = group
        content.sound = .default
        let request = UNNotificationRequest(identifier: group + "." + UUID().uuidString, content: content, trigger: nil)
        center.add(request) { @Sendable [weak self] problem in
            if problem != nil {
                Task { @MainActor in self?.errorMessage = "发送通知失败，请检查系统通知设置。" }
            }
        }
    }
    func notify(_ events: [AlertEvent], profile: Profile) {
        guard !events.isEmpty else { return }
        let messages = events.map { event -> String in
            switch event {
            case .low(let name, let value, let threshold):
                return "\(name) 剩余 \(Format.percent(value))，低于 \(threshold)%"
            case .increased(let name, let value):
                return "\(name) 剩余已回升至 \(Format.percent(value))"
            case .accessRestored: return "服务端已确认常规额度恢复可用"
            }
        }
        let low = events.contains { if case .low = $0 { true } else { false } }
        let title = low ? "额度提醒" : events.contains(.accessRestored) ? "额度已恢复" : "剩余额度回升"
        post(title: profile.name + " · " + title, body: messages.joined(separator: "\n"), group: profile.id.uuidString)
    }
    func clearNotifications(for id: UUID) {
        let group = id.uuidString
        center.getDeliveredNotifications { @Sendable notices in
            let ids = notices.filter { $0.request.content.threadIdentifier == group }.map { $0.request.identifier }
            if !ids.isEmpty { UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ids) }
        }
    }
}

extension Format {
    static func beijing(_ date: Date, year: Bool = false) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        return (year ? "\(c.year!)/" : "") + String(format: "%02d/%02d %02d:%02d", c.month!, c.day!, c.hour!, c.minute!)
    }
    static func expected(_ signal: RadarSignal) -> String {
        guard let date = signal.expected else { return "预计重置时间未知" }
        return (signal.timing ?? "预计") + " " + beijing(date) + " 重置"
    }
}

extension SystemServices {
    static func radarContent(_ item: RadarItem?, test: Bool) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        content.threadIdentifier = "radar.thsottiaux"
        content.sound = .default
        if test {
            content.title = "Codex Radar · 测试通知"
            content.body = "通知测试，不代表额度变动。"
        } else if let item, let main = item.signals.first {
            let upcoming = main.kind == .upcoming
            content.title = "Tibo · " + main.summary
            if upcoming { content.interruptionLevel = .timeSensitive }
            content.body = "套餐 \(main.plans ?? "未知") · 范围 \(main.scope ?? "未知")"
            if item.confirmsReset {
                content.body += upcoming ? "\n同时宣布上一次重置，正在核对实际额度。" : "\n正在核对实际额度。"
            }
        }
        if let item {
            let published = Format.beijing(item.post.published) + " 发布"
            let eta = item.signals.first(where: { $0.kind == .upcoming }).map(Format.expected)
            content.subtitle = "北京 " + published + (test ? "" : " · " + (eta ?? "预计重置时间未知"))
            content.userInfo = ["radarPost": item.id]
            content.body += "\n" + item.post.url.absoluteString
        }
        return content
    }

    func sendRadar(_ item: RadarItem, regularPriority: Bool = false) {
        let content = Self.radarContent(item, test: false)
        if regularPriority { content.interruptionLevel = .active }
        center.add(UNNotificationRequest(identifier: "radar." + item.id, content: content, trigger: nil)) { @Sendable [weak self] error in
            guard error != nil else { return }
            Task { @MainActor in
                if item.signals.first?.kind == .upcoming && !regularPriority {
                    self?.sendRadar(item, regularPriority: true)
                } else {
                    self?.errorMessage = "X 提醒发送失败，请检查系统通知权限。"
                }
            }
        }
    }

    func testRadar(_ item: RadarItem?) async -> Bool {
        testResult = nil
        authorization = await Self.permission()
        guard permitted else {
            errorMessage = MonitorError.noPermission.localizedDescription
            return false
        }
        let content = Self.radarContent(item, test: true)
        let id = "radar.test." + UUID().uuidString
        do {
            let accepted: Bool = await withCheckedContinuation { continuation in
                center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil)) { @Sendable error in
                    continuation.resume(returning: error == nil)
                }
            }
            guard accepted else { throw MonitorError.noPermission }
            testResult = "已交给系统"
            try await Task.sleep(for: .seconds(2))
            let delivered: Bool = await withCheckedContinuation { continuation in
                center.getDeliveredNotifications { @Sendable list in
                    continuation.resume(returning: list.contains { $0.request.identifier == id })
                }
            }
            if delivered { testResult = "已送达通知中心" }
            return delivered
        } catch {
            errorMessage = "测试通知发送失败，请检查通知权限。"
            return false
        }
    }
}
