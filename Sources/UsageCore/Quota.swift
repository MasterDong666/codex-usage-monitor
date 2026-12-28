import Foundation
import CryptoKit

public enum MonitorError: Error, LocalizedError, Equatable, Sendable {
    case missingCLI, untrustedCLI, unavailable, notSignedIn, unsupported, noIdentity, changedIdentity
    case invalidResponse, timedOut, interrupted, busy, connection, keyring, loginFailed, loginCancelled
    case storage, unsafePath, launch, noPermission, duplicate, cleanup
    public var errorDescription: String? {
        switch self {
        case .missingCLI: "未找到官方 Codex。请安装或更新 ChatGPT 或 Codex。"
        case .untrustedCLI: "无法验证 Codex 的 OpenAI 签名，已停止读取。"
        case .unavailable: "服务端未提供此账号的额度。"
        case .notSignedIn: "登录已失效或尚未登录，请先登录 ChatGPT。"
        case .unsupported: "此登录方式未提供订阅额度，请使用 ChatGPT 登录。"
        case .noIdentity: "无法核对账号身份，已暂停同步。"
        case .changedIdentity: "登录账号已变化。请切回原账号，或移除后重新添加。"
        case .invalidResponse: "无法解析 Codex 返回的数据，请检查版本。"
        case .timedOut: "请求超时，请检查网络后重试。"
        case .interrupted: "Codex 进程已退出，请检查版本和登录状态。"
        case .busy: "服务请求过多，稍后将自动重试。"
        case .connection: "暂时无法读取额度，请检查网络或登录状态。"
        case .keyring: "无法使用系统钥匙串，请解锁后重试。"
        case .loginFailed: "登录未完成，请重试或检查浏览器权限。"
        case .loginCancelled: "登录已取消。"
        case .storage: "本机记录读写失败，请检查磁盘空间与权限。"
        case .unsafePath: "账号目录异常，已停止访问以保护本机数据。"
        case .launch: "无法启动 Codex，请确认已安装官方客户端。"
        case .noPermission: "通知未开启，可在系统设置中允许发送通知。"
        case .duplicate: "这个账号已在监测列表中，请选择其他账号。"
        case .cleanup: "未能确认已退出独立账号，已保留目录，请重试移除。"
        }
    }
    public var hidesData: Bool {
        switch self {
        case .changedIdentity, .notSignedIn, .noIdentity, .unsupported, .unsafePath, .untrustedCLI, .keyring, .duplicate: true
        default: false
        }
    }
}

extension String {
    public var nonempty: String? {
        let value = trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }
    var digest: String { SHA256.hash(data: Data(utf8)).map { String(format: "%02x", $0) }.joined() }
}

public struct AccountInfo: Decodable, Sendable {
    public struct Entry: Decodable, Sendable {
        public let type: String
        let email: String?
        public let planType: String?
    }
    public let account: Entry?
    let userId: String?
    // A salt local to this installation prevents correlating stored hashes between installations.
    public func principal(salt: String) throws -> String? {
        guard let account else { throw MonitorError.notSignedIn }
        guard account.type == "chatgpt" else { throw MonitorError.unsupported }
        if let uid = userId?.nonempty { return (salt + "/user/" + uid).digest }
        if let email = account.email?.nonempty { return (salt + "/email/" + email.lowercased()).digest }
        return nil
    }
}

public struct AccountBinding: Codable, Equatable, Sendable {
    public let principal: String?
    public let workspace: String?
    public init(principal: String?, workspaceId: String?, salt: String) throws {
        self.principal = principal
        workspace = workspaceId?.nonempty.map { (salt + "/workspace/" + $0).digest }
        if principal == nil && workspace == nil { throw MonitorError.noIdentity }
    }
    public func validate(_ current: Self) throws {
        if principal != nil && current.principal == nil || workspace != nil && current.workspace == nil { throw MonitorError.noIdentity }
        if principal != nil && principal != current.principal || workspace != nil && workspace != current.workspace { throw MonitorError.changedIdentity }
    }
    public func sameAccount(as other: Self) -> Bool {
        if let a = principal, let b = other.principal { return a == b && (workspace == nil || other.workspace == nil || workspace == other.workspace) }
        if let a = workspace, let b = other.workspace { return a == b }
        return false
    }
}

public struct QuotaResponse: Decodable, Sendable {
    public struct RawWindow: Decodable, Sendable {
        let usedPercent: Double?
        let windowDurationMins: Int?
        let resetsAt: Double?
    }
    public struct Credits: Decodable, Sendable {
        let hasCredits: Bool?
        let unlimited: Bool?
        let balance: String?
    }
    public struct Spend: Decodable, Sendable {
        let limit: String?
        let remainingPercent: Double?
        let resetsAt: Double?
    }
    public struct RawBucket: Decodable, Sendable {
        let limitId, limitName, normalModelSlug, planType, rateLimitReachedType: String?
        let primary, secondary: RawWindow?
        let credits: Credits?
        let individualLimit: Spend?
        let spendControlReached: Bool?
    }
    struct Resets: Decodable, Sendable { let availableCount: Int? }
    let accountId: String?
    let ordinaryUsageAllowed: Bool?
    let rateLimits: RawBucket?
    let rateLimitsByLimitId: [String: RawBucket]?
    let rateLimitResetCredits: Resets?

    public func snapshot(plan: String?, now: Date = Date()) -> Snapshot {
        let items: [(String, RawBucket)]
        if let dict = rateLimitsByLimitId, !dict.isEmpty {
            items = dict.sorted { left, right in
                if left.key == "codex" { return right.key != "codex" }
                if right.key == "codex" { return false }
                return left.key < right.key
            }
        } else if let rateLimits {
            items = [(rateLimits.limitId?.nonempty ?? "default", rateLimits)]
        } else { items = [] }
        let buckets = items.map { Bucket(id: $0.0, raw: $0.1) }
        let actualPlan = items.compactMap { $0.1.planType?.nonempty }.first { $0 != "unknown" } ?? plan
        return Snapshot(date: now, plan: actualPlan, allowed: ordinaryUsageAllowed, buckets: buckets,
                        resetCredits: rateLimitResetCredits?.availableCount.flatMap { $0 >= 0 ? $0 : nil })
    }
}

public struct QuotaWindow: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let duration: Int?
    public let remaining: Double?
    public let reset: Date?
    public let slot: String
    public var label: String {
        if slot == "spend" { return "个人支出限额" }
        guard let minutes = duration else { return slot == "secondary" ? "次窗口 · 周期未知" : "主窗口 · 周期未知" }
        if minutes % 1440 == 0 { return "\(minutes / 1440) 天" }
        if minutes % 60 == 0 { return "\(minutes / 60) 小时" }
        if minutes > 60 { return "\(minutes / 60) 小时 \(minutes % 60) 分钟" }
        return "\(minutes) 分钟"
    }
    public func isDue(_ now: Date) -> Bool { reset.map { $0 <= now } ?? false }
    public func value(at now: Date) -> Double? { isDue(now) ? nil : remaining }
    static func percent(_ value: Double?) -> Double? {
        guard let value, value.isFinite, (0...100).contains(value) else { return nil }
        return value
    }
    static func timestamp(_ seconds: Double?) -> Date? {
        guard let seconds, seconds.isFinite, (1...253402300799).contains(seconds) else { return nil }
        return Date(timeIntervalSince1970: seconds)
    }
}

public struct Bucket: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let windows: [QuotaWindow]
    public let credits: String?
    public let unlimitedSpend: Bool
    public let warning: String?
    init(id: String, raw: QuotaResponse.RawBucket) {
        self.id = id
        let title = raw.limitName?.nonempty ?? ((id == "default" || id == "codex") ? "Codex" : id)
        if let model = raw.normalModelSlug?.nonempty, model != title { name = title + " · " + model }
        else { name = title }
        var list: [QuotaWindow] = []
        for (slot, candidate) in [("primary", raw.primary), ("secondary", raw.secondary)] {
            guard let item = candidate else { continue }
            let duration = item.windowDurationMins.flatMap { $0 > 0 ? $0 : nil }
            let key = duration.map { "m\($0)" } ?? slot
            let suffix = list.contains { $0.duration == duration } ? "-\(slot)" : ""
            list.append(QuotaWindow(id: id + "/" + key + suffix, duration: duration,
                remaining: QuotaWindow.percent(item.usedPercent).map { 100 - $0 },
                reset: QuotaWindow.timestamp(item.resetsAt), slot: slot))
        }
        unlimitedSpend = raw.individualLimit?.limit?.lowercased() == "unlimited"
        if let spend = raw.individualLimit, spend.limit != nil, !unlimitedSpend {
            list.append(QuotaWindow(id: id + "/spend", duration: nil,
                remaining: QuotaWindow.percent(spend.remainingPercent), reset: QuotaWindow.timestamp(spend.resetsAt), slot: "spend"))
        }
        windows = list
        if let c = raw.credits, c.unlimited == true { credits = "不限量" }
        else { credits = raw.credits?.balance?.nonempty }
        if raw.spendControlReached == true { warning = "已达到支出限额" }
        else if let reason = raw.rateLimitReachedType?.nonempty {
            switch reason {
            case "rate_limit_reached": warning = "已达到使用上限"
            case "workspace_owner_credits_depleted", "workspace_member_credits_depleted": warning = "工作区点数已用尽"
            case "workspace_owner_usage_limit_reached", "workspace_member_usage_limit_reached": warning = "已达到工作区限额"
            default: warning = "服务端报告用量受限"
            }
        } else { warning = nil }
    }
}

public struct Snapshot: Codable, Equatable, Sendable {
    public let date: Date
    public let plan: String?
    public let allowed: Bool?
    public let buckets: [Bucket]
    public let resetCredits: Int?
    public var windows: [QuotaWindow] { buckets.flatMap(\.windows) }
    public var planTitle: String {
        guard let plan = plan?.nonempty, plan != "unknown" else { return "套餐未知" }
        switch plan.lowercased() {
        case "prolite": return "Pro Lite"
        case "promax": return "Pro Max"
        default: return plan.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }
    public func choice(_ preferred: String?, at now: Date) -> QuotaWindow? {
        if let preferred { return windows.first { $0.id == preferred } }
        // Do not combine independent model pools into a fabricated account-wide percentage.
        guard let bucket = buckets.first(where: { $0.id == "codex" }) ?? buckets.first else { return nil }
        let ordinary = bucket.windows.filter { $0.slot != "spend" }
        let candidates = ordinary.isEmpty ? bucket.windows : ordinary
        return candidates.filter { $0.value(at: now) != nil }.min { ($0.remaining ?? 101) < ($1.remaining ?? 101) } ?? candidates.first
    }
    public func title(for window: QuotaWindow) -> String {
        guard let bucket = buckets.first(where: { $0.windows.contains(window) }) else { return window.label }
        return "\(bucket.name) · \(window.label)"
    }
}

public struct Activity: Codable, Equatable, Sendable {
    public struct Day: Codable, Equatable, Identifiable, Sendable {
        public let startDate: String
        public let tokens: Int64
        public var id: String { startDate }
    }
    public let dailyUsageBuckets: [Day]?
    public var days: [Day] {
        var dict: [String: Day] = [:]
        for day in dailyUsageBuckets ?? [] where day.tokens >= 0 && day.startDate.count == 10 {
            dict[day.id] = day
        }
        return dict.values.sorted { $0.startDate < $1.startDate }
    }
}

public struct Reading: Sendable {
    public let binding: AccountBinding
    public let snapshot: Snapshot
    public let activity: Activity?
}
