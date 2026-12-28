import Testing
import Foundation
@testable import UsageCore

func quotaJSON(_ json: String, plan: String? = nil) throws -> Snapshot {
    try JSONDecoder().decode(QuotaResponse.self, from: Data(json.utf8))
        .snapshot(plan: plan, now: Date(timeIntervalSince1970: 10))
}

@Test func doesNotAssumePlanRules() throws {
    let single = try quotaJSON(#"{"rateLimits":{"planType":"prolite","primary":{"windowDurationMins":10080,"usedPercent":2.5,"resetsAt":1500},"secondary":null}}"#)
    #expect(single.planTitle == "Pro Lite")
    #expect(single.windows.map(\.label) == ["7 天"])
    #expect(single.windows.first?.remaining == 97.5)
    #expect(single.windows.first?.value(at: Date(timeIntervalSince1970: 1500)) == nil)
    #expect(single.windows.first?.reset?.timeIntervalSince1970 == 1500)
    #expect(single.allowed == nil)
    let unknown = try quotaJSON(#"{"rateLimits":{"primary":{"usedPercent":17,"windowDurationMins":47}}}"#, plan: "future_plan")
    #expect(unknown.planTitle == "Future Plan")
    #expect(unknown.windows.first?.label == "47 分钟")
    #expect(unknown.windows.first?.reset == nil)
    #expect(unknown.windows.first?.remaining == 83)
    let plus = try quotaJSON(#"{"rateLimits":{"planType":"plus","secondary":{"usedPercent":36,"windowDurationMins":10080}}}"#)
    #expect(plus.windows.count == 1)
    #expect(plus.windows.first?.label == "7 天")
}

@Test func multibucketAndChoice() throws {
    let many = try quotaJSON(#"""
    {
        "rateLimits": {"primary":{"usedPercent":91}},
        "rateLimitsByLimitId":{
            "alpha":{"normalModelSlug":"model-a","limitName":"extra","primary":{"windowDurationMins":90,"usedPercent":97}},
            "codex":{"planType":"plus","primary":{"usedPercent":50,"windowDurationMins":300},"secondary":{"usedPercent":75,"windowDurationMins":10080}}
        }
    }
    """#)
    #expect(many.buckets.first?.id == "codex")
    #expect(many.windows.count == 3)
    #expect(many.buckets.last?.name == "extra · model-a")
    #expect(many.windows.last?.label == "1 小时 30 分钟")
    #expect(many.choice(nil, at: .now)?.remaining == 25)
    #expect(many.choice("codex/m300", at: .now)?.remaining == 50)
    #expect(many.choice("alpha/m90", at: .now)?.remaining == 3)
    #expect(many.choice("missing", at: .now) == nil)
    let moved = try quotaJSON(#"{"rateLimits":{"limitId":"codex","primary":{"windowDurationMins":10080,"usedPercent":10}}}"#)
    #expect(moved.windows.first?.id == many.windows[1].id)
}

@Test func unknownIsUnavailable() throws {
    let empty = try quotaJSON(#"{"ordinaryUsageAllowed":false,"rateLimitsByLimitId":{},"rateLimits":{"primary":{"usedPercent":null,"resetsAt":0},"secondary":{"usedPercent":-1,"windowDurationMins":0}}}"#)
    #expect(empty.windows.count == 2)
    #expect(empty.windows.allSatisfy { $0.remaining == nil && $0.reset == nil && $0.duration == nil })
    #expect(empty.allowed == false)
    #expect(Set(empty.windows.map(\.id)).count == 2)
    let invalid = try quotaJSON(#"{"rateLimits":{"primary":{"usedPercent":101,"resetsAt":1700000000000}}}"#)
    #expect(invalid.windows.first?.remaining == nil)
    #expect(invalid.windows.first?.reset == nil)
    #expect(throws: DecodingError.self) { try quotaJSON(#"{"rateLimits":{"primary":{"usedPercent":"none"}}}"#) }
}

@Test func creditsNeverCountAsQuota() throws {
    let data = try quotaJSON(#"""
    {"rateLimitResetCredits":{"availableCount":0},"rateLimitsByLimitId":{
        "codex":{"individualLimit":{"limit":"unlimited","remainingPercent":100},"credits":{"balance":"0","hasCredits":false,"unlimited":false}},
        "extra":{"individualLimit":{"limit":"500","remainingPercent":45,"resetsAt":1000},"spendControlReached":true}}}
    """#)
    #expect(data.buckets.first?.unlimitedSpend == true)
    #expect(data.buckets.first?.credits == "0")
    #expect(data.resetCredits == 0)
    #expect(data.buckets.last?.warning != nil)
    #expect(data.windows.count == 1)
    #expect(data.windows.first?.remaining == 45)
    #expect(data.choice(nil, at: .now) == nil)
}

@Test func bindingCheck() throws {
    let salt = "unit"
    let one = try AccountBinding(principal: "one", workspaceId: "a", salt: salt)
    let weaker = try AccountBinding(principal: "one", workspaceId: nil, salt: salt)
    let stronger = try AccountBinding(principal: "one", workspaceId: "b", salt: salt)
    let other = try AccountBinding(principal: "two", workspaceId: "a", salt: salt)
    try weaker.validate(one)
    #expect(one.sameAccount(as: weaker))
    #expect(!one.sameAccount(as: stronger))
    #expect(!one.sameAccount(as: other))
    #expect(throws: MonitorError.changedIdentity) { try one.validate(other) }
    #expect(throws: MonitorError.changedIdentity) { try one.validate(stronger) }
    #expect(throws: MonitorError.noIdentity) { try one.validate(weaker) }
    #expect(throws: MonitorError.noIdentity) { try AccountBinding(principal: nil, workspaceId: nil, salt: salt) }
    let older = try JSONDecoder().decode(AccountInfo.self, from: Data(#"{"account":{"type":"chatgpt","email":"local@example.invalid"}}"#.utf8))
    let key = try older.principal(salt: salt)
    #expect(key?.contains("local") == false)
    #expect(try key != older.principal(salt: "another-install"))
    let api = try JSONDecoder().decode(AccountInfo.self, from: Data(#"{"account":{"type":"apiKey"}}"#.utf8))
    #expect(throws: MonitorError.unsupported) { try api.principal(salt: "test") }
    let out = try JSONDecoder().decode(AccountInfo.self, from: Data(#"{"account":null}"#.utf8))
    #expect(throws: MonitorError.notSignedIn) { try out.principal(salt: "test") }
}

@Test func whitelistAndRedaction() throws {
    #expect(try RPCSession.loginURL("https://auth.openai.com/oauth/authorize").scheme == "https")
    for invalid in ["http://auth.openai.com", "https://auth.openai.com.example.invalid", "https://user@auth.openai.com", "https://auth.openai.com:444", "file:///tmp/test"] {
        #expect(throws: MonitorError.loginFailed) { try RPCSession.loginURL(invalid) }
    }
    #expect(RPCSession.error(["message": "401"]) == .notSignedIn)
    #expect(RPCSession.error(["message": "429"]) == .busy)
    #expect(RPCSession.error(["message": "keyring failed"]) == .keyring)
    #expect(!RPCSession.error(["message": "sensitive-data"]).localizedDescription.contains("sensitive-data"))
    #expect(!Executable.trusted(URL(fileURLWithPath: "/usr/bin/true")))
}

@Test func menuPinsAndNames() {
    var settings = MonitorSettings()
    let p = Profile(name: "工作账号", isDefault: false)
    let q = Profile(name: "Personal", isDefault: false, pinned: false)
    settings.profiles.append(contentsOf: [p, q])
    #expect(settings.pins.last == p)
    settings.setPin(q.id, to: true)
    #expect(settings.pins.count == 2)
    #expect(settings.pins.last?.id == q.id)
    #expect(p.shortName == "工作")
    #expect(q.shortName == "Pers")
}
