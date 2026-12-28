import Foundation
import Testing
@testable import UsageCore

// Synthetic inputs live only in the test target. They are separate from all live checks.
func sample(_ value: Double?, at: Int, reset: Int? = nil, allowed: Bool? = nil, mins: Int = 480) throws -> Snapshot {
    var data: [String: Any] = [:]
    if let value {
        var primary: [String: Any] = ["usedPercent": 100 - value, "windowDurationMins": mins]
        primary["resetsAt"] = reset
        data["rateLimits"] = ["primary": primary]
    }
    data["ordinaryUsageAllowed"] = allowed
    return try JSONDecoder().decode(QuotaResponse.self, from: JSONSerialization.data(withJSONObject: data))
        .snapshot(plan: "test", now: Date(timeIntervalSince1970: Double(at)))
}

@Test func thresholdsAndPersistence() throws {
    var state = AlertState()
    let title = "Codex · 8 小时"
    for (i, v) in [30, 20, 19, 19, 10, 9, 5, 4, 4, 6, 3, 0, 78].enumerated() {
        let produced = state.observe(try sample(Double(v), at: i))
        switch i {
        case 2, 5, 7:
            let threshold = [2:20, 5:10, 7:5][i]!
            #expect(produced == [.low(window: title, remaining: Double(v), threshold: threshold)])
        case 12: #expect(produced == [.increased(window: title, remaining: 78)])
        default: #expect(produced.isEmpty)
        }
        state = try JSONDecoder().decode(AlertState.self, from: JSONEncoder().encode(state))
    }
    #expect(try state.observe(sample(4, at: 14)).count == 1)
}

@Test func expiredAndSparseCannotRestore() throws {
    var state = AlertState()
    _ = state.observe(try sample(0, at: 10, reset: 12, allowed: false))
    #expect(try state.observe(sample(100, at: 12, reset: 12)).isEmpty)
    #expect(try state.observe(sample(nil, at: 13)).isEmpty)
    #expect(try state.observe(sample(80, at: 14, reset: 20, allowed: true)) == [.accessRestored])
    #expect(try state.observe(sample(97, at: 15, allowed: true)).isEmpty)
    #expect(try state.observe(sample(1, at: 12)).isEmpty)
}

@Test func separatePeriodsAndWindows() throws {
    var a = AlertState()
    var b = AlertState()
    let initial = try sample(2, at: 1, reset: 10)
    #expect(a.observe(initial).count == 1)
    #expect(b.observe(initial).count == 1)
    #expect(try a.observe(sample(3, at: 2, mins: 15)).count == 1)
    #expect(try a.observe(sample(2, at: 3, reset: 10)).isEmpty)
    #expect(try a.observe(sample(96, at: 11, reset: 22)) == [.increased(window: "Codex · 8 小时", remaining: 96)])
    #expect(try a.observe(sample(18, at: 12, reset: 22)).count == 1)
}
