import Foundation

public struct RadarItem: Codable, Sendable, Identifiable, Equatable {
    public let post: RadarPost
    public let signals: [RadarSignal]
    public var id: String { post.id }
    public var confirmsReset: Bool { signals.contains { $0.kind == .completed } }
    public init(_ post: RadarPost, signals: [RadarSignal]) {
        self.post = post
        self.signals = signals
    }
}

public struct RadarCheck: Codable, Sendable, Equatable {
    public enum Outcome: String, Codable, Sendable {
        case restored = "常规使用权限已恢复"
        case higher = "实测剩余额度回升"
        case unchanged = "未观察到额度回升"
        case noBaseline = "缺少可比较的前值"
        case unavailable = "无法核实额度"
    }

    public let date: Date
    public var outcomes: [UUID: Outcome]
    public init(date: Date, outcomes: [UUID: Outcome]) {
        self.date = date
        self.outcomes = outcomes
    }
    public static func compare(before: Snapshot?, after: Snapshot?) -> Outcome {
        guard let after else { return .unavailable }
        if before?.allowed == false && after.allowed == true { return .restored }
        let current = after.windows.filter { $0.slot != "spend" && $0.value(at: after.date) != nil }
        guard !current.isEmpty else { return .unavailable }
        guard let before, before.date < after.date, before.plan == after.plan else { return .noBaseline }
        var matched = false
        for window in current {
            guard let old = before.windows.first(where: { $0.id == window.id })?.value(at: before.date),
                  let new = window.value(at: after.date) else { continue }
            if new > old { return .higher }
            matched = true
        }
        return matched ? .unchanged : .noBaseline
    }
}

public struct RadarScan: Sendable {
    public let source: RadarSource
    public let items: [RadarItem]
    public let failed: [RadarSource]

    // The transport only receives a fixed public source, never any account data.
    public static func read(previous: RadarArchive, fetch: @Sendable (RadarSource) async throws -> [RadarPost] = { try await $0.fetch() }) async throws -> Self {
        var failed: [RadarSource] = []
        let known = Set(previous.seen)
        // Rotate two independent primary mirrors. A frozen timeline that
        // still returns HTTP 200 must not monopolize the feed indefinitely.
        let sources: [RadarSource] = previous.source == .tibo ? [.fx, .tibo, .nitter] : [.tibo, .fx, .nitter]
        for source in sources {
            try Task.checkCancellation()
            do {
                let posts = try await fetch(source)
                try Task.checkCancellation()
                guard let latest = posts.map(\.published).max(),
                      latest >= (previous.items.first?.post.published ?? .distantPast) else {
                    throw MonitorError.invalidResponse
                }
                let items = posts.filter { !known.contains($0.id) }.map { post in
                    RadarItem(post, signals: RadarRules.classify(post.text, published: post.published))
                }
                return RadarScan(source: source, items: items, failed: failed)
            } catch {
                try Task.checkCancellation()
                failed.append(source)
            }
        }
        throw MonitorError.connection
    }
}

public struct RadarArchive: Codable, Sendable {
    public private(set) var items: [RadarItem] = []
    public private(set) var lastSuccess: Date?
    public private(set) var lastAttempt: Date?
    public private(set) var source: RadarSource?
    public private(set) var failed: [RadarSource] = []
    public private(set) var failures = 0
    fileprivate var seen: [String] = []
    public var checks: [String: RadarCheck] = [:]
    public init() {}

    public mutating func failure(at date: Date) {
        lastAttempt = date
        failed = RadarSource.allCases
        failures = min(8, failures + 1)
    }

    public func nextDelay(minutes: Int) -> TimeInterval {
        let normal = Double(minutes) * 60
        guard failures > 0 else { return normal }
        return min(normal, 60 * pow(2, Double(failures - 1)), 900)
    }

    /// Keep old posts visible, but only interrupt for new information. A mirror
    /// can return the same post as both a timeline entry and a reply's parent.
    public mutating func ingest(_ scan: RadarScan, at now: Date, minutes: Int) -> [RadarItem] {
        let first = lastSuccess == nil
        let earliest = items.first?.post.published.addingTimeInterval(-900) ?? .distantPast
        var known = Set(seen)
        let arrivals = scan.items.sorted { $0.post.published > $1.post.published }.filter {
            RadarPost.url(for: $0.id) != nil && known.insert($0.id).inserted
        }
        seen = Array((arrivals.map(\.id) + seen).prefix(2048))
        items = Array((arrivals + items).sorted { $0.post.published > $1.post.published }.prefix(200))
        let retained = Set(items.map(\.id))
        checks = checks.filter { retained.contains($0.key) }
        lastSuccess = now
        lastAttempt = now
        source = scan.source
        failed = scan.failed
        failures = 0

        let freshness = first ? 300 : max(7200, Double(minutes) * 60 + 300)
        let messages = arrivals.compactMap { item -> RadarItem? in
            let age = now.timeIntervalSince(item.post.published)
            let fresh = age <= freshness && item.post.published >= earliest
            let relevant = item.signals.filter { signal in
                if signal.kind == .upcoming {
                    guard !superseded(item, signal) else { return false }
                    if let deadline = signal.expected { return deadline > now }
                }
                return fresh
            }
            return relevant.isEmpty ? nil : RadarItem(item.post, signals: relevant)
        }
        return messages.sorted { lhs, rhs in
            lhs.signals.contains { $0.kind == .upcoming } && !rhs.signals.contains { $0.kind == .upcoming }
        }
    }

    private func superseded(_ item: RadarItem, _ signal: RadarSignal) -> Bool {
        items.contains { other in
            other.post.published > item.post.published && other.signals.contains { newer in
                guard newer.kind != .adjustment else { return false }
                let overlaps = newer.plans == nil || newer.plans == signal.plans
                return overlaps && (newer.scope == nil || newer.scope == signal.scope)
            }
        }
    }

    public func forecast(at now: Date) -> (RadarItem, RadarSignal)? {
        for item in items {
            for signal in item.signals where signal.kind == .upcoming {
                guard let time = signal.expected, time > now, !superseded(item, signal) else { continue }
                return (item, signal)
            }
        }
        return nil
    }

    public var latestReset: RadarItem? {
        items.first { item in item.signals.contains { $0.kind != .adjustment } }
    }
}
