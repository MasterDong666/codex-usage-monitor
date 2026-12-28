import Foundation
import Testing
@testable import UsageCore

@Test func emptyIsNotFull() throws {
    let raw = try JSONDecoder().decode(QuotaResponse.self, from: Data("{}".utf8))
    #expect(raw.snapshot(plan: nil).choice(nil, at: .now) == nil)
}

@Test func upgradeRetainsExistingAccountsAndPreferences() throws {
    var legacy = MonitorSettings()
    legacy.profiles.append(Profile(name: "Secondary", isDefault: false))
    legacy.profiles[0].preference = "example/weekly"
    legacy.refreshMinutes = 15
    legacy.alerts = true
    let bytes = try JSONEncoder().encode(legacy)
    #expect(!String(decoding: bytes, as: UTF8.self).contains("menuLayout"))
    var decoded = try JSONDecoder().decode(MonitorSettings.self, from: bytes)
    #expect(decoded == legacy)
    #expect(decoded.menuLayout == nil)
    for mode in MenuLayout.allCases {
        decoded.menuLayout = mode
        #expect(try JSONDecoder().decode(MonitorSettings.self, from: JSONEncoder().encode(decoded)) == decoded)
        #expect(decoded.pins == legacy.pins)
        #expect(decoded.salt == legacy.salt)
    }
}

@Test func publicExamplesMatchTheWireFormat() throws {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Examples")
    let fixture = try Data(contentsOf: root.appendingPathComponent("quota.demo.json"))
    let account = try JSONDecoder().decode(QuotaResponse.self, from: fixture).snapshot(plan: nil)
    #expect(account.windows.count == 1)
    #expect(account.windows.first?.remaining == 74)
    #expect(account.windows.first?.reset == nil)
    let template = try Data(contentsOf: root.appendingPathComponent("preferences.example.json"))
    var fields = try #require(JSONSerialization.jsonObject(with: template) as? [String: Any])
    #expect(fields["salt"] == nil)
    fields["salt"] = UUID().uuidString
    let settings = try JSONDecoder().decode(MonitorSettings.self, from: JSONSerialization.data(withJSONObject: fields))
    #expect(settings.profiles.isEmpty && settings.radarInterval == 0)
}
