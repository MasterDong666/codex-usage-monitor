import Foundation
import Testing
@testable import UsageCore

func withStore<T>(_ block: (LocalStore) throws -> T) throws -> T {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("usage-tests-" + UUID().uuidString)
    let store = try LocalStore(root: root)
    defer { try? FileManager.default.removeItem(at: root) }
    return try block(store)
}

@Test func isolatedDataAndAccessModes() throws {
    try withStore { store in
        let a = Profile(name: "A", isDefault: false)
        let b = Profile(name: "B", isDefault: false)
        #expect(try store.home(a) != store.home(b))
        var settings = MonitorSettings()
        settings.profiles.append(a)
        try store.saveSettings(settings)
        #expect(try store.settings() == settings)
        var c = CachedAccount()
        c.binding = try AccountBinding(principal: "unit", workspaceId: "test", salt: "unit")
        c.last = try sample(22, at: 50)
        try store.saveCache(c, for: a.id)
        #expect(try store.cached(b.id).last == nil)
        #expect(try store.cached(a.id).last == c.last)
        let history = try History(store: store, id: a.id)
        try history.add(try #require(c.last))
        for url in [store.root, try store.home(a), history.file, store.root.appendingPathComponent("settings.json"), try store.folder(a.id).appendingPathComponent("account.json")] {
            let mode = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
            #expect(((mode ?? 0o777) & 0o077) == 0)
        }
        #expect(try History(store: store, id: b.id).series(since: .distantPast).isEmpty)
        try store.deleteFolder(b.id)
        #expect(try history.series(since: .distantPast).count == 1)
    }
}

@Test func refuseLinkedOrDamagedStorage() throws {
    try withStore { store in
        let id = UUID()
        try FileManager.default.createSymbolicLink(at: store.root.appendingPathComponent(id.uuidString), withDestinationURL: store.root)
        #expect(throws: MonitorError.unsafePath) { try store.folder(id) }
        try Data("unreadable".utf8).write(to: store.root.appendingPathComponent("settings.json"))
        #expect(throws: MonitorError.storage) { try store.settings() }
    }
}

@Test func historyIsObservedAndBounded() throws {
    try withStore { store in
        let history = try History(store: store, id: UUID())
        for (date, value, reset) in [(1, 92, 9), (3, 85, 9), (6, 84, 9), (9, 100, 9), (12, 99, 18), (15, 95, 18)] {
            try history.add(sample(Double(value), at: date, reset: reset))
        }
        try history.add(sample(95, at: 15, reset: 18))
        let data = try #require(history.series(since: .distantPast).first)
        #expect(data.minimum == 84)
        #expect(data.samples.count == 5)
        #expect(data.observedDecline == 12)
        #expect(data.chart(maxPoints: 4).map(\.remaining) == [92, 84, 99, 95])
        try history.add(sample(76, at: 91 * 86400))
        #expect(try history.series(since: .distantPast).first?.samples.count == 1)
        try history.erase()
        #expect(try history.series(since: .distantPast).isEmpty)
    }
}

@Test func cleanInstallAndLinkIsolation() throws {
    try withStore { store in
        let settings = try store.settings()
        #expect(settings.profiles.isEmpty)
        #expect(settings.radarInterval == 0)
        #expect(!settings.alerts)
        try store.saveSettings(settings)
        let file = store.root.appendingPathComponent("settings.json")
        try FileManager.default.linkItem(at: file, to: store.root.appendingPathComponent("alias"))
        #expect(throws: MonitorError.unsafePath) { try store.settings() }
    }
}
