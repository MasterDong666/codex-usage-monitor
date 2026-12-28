// Isolated developer assertions. This executable never starts the scheduler, invokes
// Codex, uses real accounts, or joins the distributed app. Its data is explicitly synthetic.
import AppKit
import SwiftUI
import UserNotifications
import Foundation
@testable import Monitor
@testable import UsageCore

@main
@MainActor
enum Checks {
    static func main() async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("Fixture-" + UUID().uuidString)
        let store = try LocalStore(root: tmp)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let model = try MonitorModel(store: store)
        precondition(model.profiles.isEmpty && model.settings.radarInterval == 0)
        let a = Profile(name: "设计", isDefault: false)
        let b = Profile(name: "开发", isDefault: false)
        let c = Profile(name: "测试重复", isDefault: false, pinned: false)
        model.update { $0.profiles = [a, b, c]; $0.radarMinutes = 5 }
        model.accounts = Dictionary(uniqueKeysWithValues: [a,b,c].map { ($0.id, AccountState(cache: CachedAccount())) })
        let now = Date()
        let future = Int(now.timeIntervalSince1970) + 1800
        func reading(_ who: String, _ json: String) throws -> Reading {
            let raw = try JSONDecoder().decode(QuotaResponse.self, from: Data(json.utf8))
            return try Reading(binding: AccountBinding(principal: who, workspaceId: who, salt: "test"),
                               snapshot: raw.snapshot(plan: who == "unit-a" ? "plus" : "pro", now: now), activity: nil)
        }
        let first = try reading("unit-a", """
            {"rateLimitsByLimitId":{"codex":{"primary":{"windowDurationMins":300,"usedPercent":84,"resetsAt":\(future)},
            "secondary":{"windowDurationMins":10080,"usedPercent":10,"resetsAt":\(future + 30000)}},
            "other":{"normalModelSlug":"Demo","primary":{"windowDurationMins":90,"usedPercent":96}}}}
            """)
        let second = try reading("unit-b", """
            {"rateLimits":{"limitId":"codex","primary":{"usedPercent":26,"windowDurationMins":10080,"resetsAt":\(future + 6000)}}}
            """)
        model.accept(first, for: a, requestedDaily: false)
        model.accept(second, for: b, requestedDaily: false)
        model.accept(first, for: c, requestedDaily: false)
        precondition(model.accounts[c.id]?.problem == .duplicate)
        precondition(model.accounts[c.id]?.snapshot == nil)
        precondition(model.accounts[b.id]?.snapshot?.windows.count == 1)
        model.update { $0.profiles.removeAll { $0.id == c.id } }
        model.accounts[c.id] = nil
        let label = StatusLabel(model: model)
        precondition(label.items.map(\.value) == ["16%", "74%"])
        precondition(label.items.map(\.name) == ["设计", "开发"])
        let image = label.image()
        precondition(image.size.height == 21 && image.size.width < 210 && image.size.width > 90)
        precondition(image.tiffRepresentation != nil)
        let out = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(".build/verification")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let delegate = AppDelegate()
        try await checkStatusLayouts(label, delegate: delegate, output: out)
        try await delegate.render(Panel(model: model), width: 382, height: 500, in: out,
                                  name: "SYNTHETIC-UI-ONLY", dark: false, dynamic: true)
        let demo = RadarPost(id: "2111111111111111111", text: "[Demo] We will reset weekly Codex limits for Plus and Pro in 45 minutes.", published: now, isReply: true)
        let scan = try await RadarScan.read(previous: model.radar) { _ in [demo] }
        model.receive(scan)
        precondition(model.radar.forecast(at: .now) != nil)
        let notice = SystemServices.radarContent(model.radar.items[0], test: false)
        precondition(notice.interruptionLevel == .timeSensitive)
        precondition(notice.body.contains(demo.url.absoluteString) && notice.body.contains("每周额度"))
        precondition(notice.subtitle.contains("发布") && notice.subtitle.contains("重置"))
        precondition(notice.userInfo["radarPost"] as? String == demo.id)
        let iso = try Date("2026-12-28T00:00:00Z", strategy: .iso8601)
        precondition(Format.beijing(iso) == "12/28 08:00")
        model.section = .radar
        for night in [false, true] {
            try await delegate.render(Panel(model: model, maxHeight: 565), width: 382, height: 540, in: out,
                                      name: "forecast-test", dark: night, dynamic: true)
            try await delegate.render(SettingsView(model: model), width: night ? 516 : 552, height: night ? 430 : 552, in: out,
                                      name: "radar-test", dark: night)
        }
        // All chart points come from this temporary store. No account is queried.
        let history = try History(store: store, id: a.id)
        for step in 1...72 {
            let used = 84 - (step / 4) * 4
            let raw = try JSONDecoder().decode(QuotaResponse.self, from: Data("""
                {"rateLimits":{"limitId":"codex","primary":{"windowDurationMins":300,"usedPercent":\(used),"resetsAt":\(future)}}}
                """.utf8))
            try history.add(raw.snapshot(plan: "plus", now: now.addingTimeInterval(Double(-step * 180))))
        }
        model.selectedID = a.id
        model.section = .history
        try await delegate.render(SettingsView(model: model), width: 552, height: 552, in: out,
                                  name: "history-test", dark: true)
        model.section = .radar
        model.radar.failure(at: now)
        try await delegate.render(SettingsView(model: model), width: 516, height: 430, in: out,
                                  name: "offline-test", dark: false)
        model.radarInterval(0)
        precondition(model.radarNext == nil)
        model.update { $0.profiles[0].preference = "other/m90" }
        precondition(StatusLabel(model: model).items.map(\.value) == ["4%", "74%"])
        model.update { $0.profiles[0].preference = "missing" }
        precondition(StatusLabel(model: model).items.first?.value == "—")
        model.update { $0.profiles[0].preference = nil }
        model.now = Date(timeIntervalSince1970: Double(future) + 1)
        precondition(StatusLabel(model: model).items.first?.value == "90%")
        model.failure(.timedOut, id: a.id)
        precondition(model.accounts[a.id]!.nextRefresh.timeIntervalSinceNow > 298)
        model.failure(.timedOut, id: a.id)
        precondition(model.accounts[a.id]!.nextRefresh.timeIntervalSinceNow > 598)
        precondition(StatusLabel(model: model).items.map(\.value) == ["—", "74%"])
        let reloaded = try MonitorModel(store: store)
        precondition(reloaded.accounts[a.id]?.cache.binding != reloaded.accounts[b.id]?.cache.binding)
        let custom = Profile(name: String(repeating: "长名字", count: 10), isDefault: false)
        model.update { $0.profiles[1].name = custom.name }
        precondition(StatusLabel(model: model).items[1].name.count <= 3)
        model.clearHistory(a.id)
        let rowsA = try History(store: store, id: a.id).series(since: .distantPast)
        let rowsB = try History(store: store, id: b.id).series(since: .distantPast)
        precondition(rowsA.isEmpty && rowsB.count == 1)
        print("Isolated synthetic UI and controller checks passed. Label size", image.size)
        let count = 90 * 1440
        let samples = (0..<count).map { n in
            Sample(date: Date(timeIntervalSince1970: Double(n * 60)), remaining: Double(100 - n % 100),
                   reset: Date(timeIntervalSince1970: Double((n / 100 + 1) * 6000)))
        }
        let series = Series(key: "unit", title: "unit", samples: samples)
        let begin = CFAbsoluteTimeGetCurrent()
        let chart = series.chart()
        let decline = series.observedDecline
        let elapsed = CFAbsoluteTimeGetCurrent() - begin
        precondition(chart.count <= 240 && chart.first == samples.first && chart.last == samples.last)
        precondition(decline == Double(1296 * 99))
        print("90-day synthetic stress case", samples.count, "samples to", chart.count, "chart points,", Int(elapsed * 1000), "ms in debug")
        print("NATIVE CHECKS PASSED")
    }
}

extension Checks {
    static func checkStatusLayouts(_ input: StatusLabel, delegate: AppDelegate, output: URL) async throws {
        var example = input
        example.items = [
            .init(name: "甲组", value: "100%", fraction: 1, caution: false),
            .init(name: "乙组", value: "100%", fraction: 1, caution: false)
        ]
        let art = MenuArt(example)
        let screen = CGRect(x: 0, y: 0, width: 1470, height: 956)
        func choice(_ x: CGFloat, _ mode: MenuLayout = .automatic) -> MenuPlacement {
            MenuPlacement.choose(preference: mode, widths: art.widths, frame: screen,
                                 cutout: 646...825, anchor: x, chrome: 16)
        }
        precondition(choice(1137).style == .rows && choice(1137).trailingGap == 0)
        precondition(choice(1137, .horizontal).style == .wide)
        precondition(choice(1137, .icon).style == .icon)
        precondition(choice(722).trailingGap >= 76)
        precondition(choice(882).style == .numbers)
        precondition(choice(913, .horizontal).style == .rows)
        precondition(art.widths[.rows]! < 65)
        for mode in MenuLayout.allCases {
            for x in 420...1450 {
                let result = choice(CGFloat(x), mode)
                let far = CGFloat(x) - 8 - result.trailingGap
                let near = far - art.widths[result.style]!
                precondition(far < 646 || near > 825)
            }
        }
        let secondDisplay = CGRect(x: -1470, y: 0, width: 1470, height: 956)
        let second = MenuPlacement.choose(preference: .automatic, widths: art.widths, frame: secondDisplay,
                                          cutout: -824 ... -645, anchor: -748, chrome: 16)
        precondition(second == choice(722))
        let flat = MenuPlacement.choose(preference: .automatic, widths: art.widths, frame: screen,
                                        cutout: nil, anchor: 722, chrome: 16)
        precondition(flat.style == .wide && flat.trailingGap == 0)
        var extremes = input
        extremes.items = [
            .init(name: "一", value: "<0.1%", fraction: 0.0001, caution: false),
            .init(name: "二", value: ">99.9%", fraction: 0.9999, caution: false)
        ]
        let view = VStack(spacing: 1) {
            HStack(spacing: 20) {
                Image(nsImage: art.render(choice(1137)))
                Image(nsImage: art.render(choice(882)))
                Image(nsImage: extremes.compactImage(names: true))
                Image(nsImage: art.render(choice(1137, .icon)))
            }.frame(width: 300, height: 37).foregroundStyle(.white).background(.black)
            HStack(spacing: 20) {
                Image(nsImage: art.render(choice(1137, .horizontal)))
                Image(nsImage: input.compactImage(names: true))
            }.frame(width: 300, height: 37).foregroundStyle(.black).background(.white)
        }
        try await delegate.render(view, width: 300, height: 75, in: output, name: "menu-fixture", dark: false)
        print("Menu geometry passed. Widths:", art.widths)
    }
}
