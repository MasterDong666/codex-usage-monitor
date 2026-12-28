import Foundation

public enum AlertEvent: Equatable, Sendable {
    case low(window: String, remaining: Double, threshold: Int)
    case increased(window: String, remaining: Double)
    case accessRestored
}

public struct AlertState: Codable, Sendable {
    private struct Point: Codable, Sendable {
        var value: Double
        var reset: Date?
        var threshold: Int?
        var observed: Date
    }
    private var points: [String: Point] = [:]
    private var lastAccess: Bool?
    private var lastDate: Date?
    public init() {}

    // Learn only from successful, identity-checked responses. A scheduled reset time
    // by itself cannot restore a window or the server's permission for ordinary usage.
    public mutating func observe(_ snapshot: Snapshot) -> [AlertEvent] {
        if let lastDate, snapshot.date <= lastDate { return [] }
        lastDate = snapshot.date
        var alerts: [AlertEvent] = []
        let accessRestored = lastAccess == false && snapshot.allowed == true
        if accessRestored { alerts.append(.accessRestored) }
        if let allowed = snapshot.allowed { lastAccess = allowed }
        points = points.filter { snapshot.date.timeIntervalSince($0.value.observed) < 90 * 86400 }
        for window in snapshot.windows {
            guard let value = window.value(at: snapshot.date) else { continue }
            let old = points[window.id]
            let threshold = [5, 10, 20].first { value < Double($0) }
            let newPeriod = old?.reset.map { $0 <= snapshot.date } ?? false
            let rising = old.map { value > $0.value && ($0.value == 0 || ($0.value < 20 && value >= 20) || newPeriod) } ?? false
            let name = snapshot.title(for: window)
            var notified = newPeriod || value >= 20 ? nil : old?.threshold
            if let threshold, threshold < (notified ?? 101) {
                alerts.append(.low(window: name, remaining: value, threshold: threshold))
                notified = threshold
            } else if rising && !accessRestored {
                alerts.append(.increased(window: name, remaining: value))
            }
            points[window.id] = Point(value: value, reset: window.reset, threshold: notified, observed: snapshot.date)
        }
        return alerts
    }
}
