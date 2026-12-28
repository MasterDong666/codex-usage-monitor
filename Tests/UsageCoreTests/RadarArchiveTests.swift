import Foundation
import Testing
@testable import UsageCore

struct RadarArchiveTests {
    let now = Date(timeIntervalSince1970: 1_798_334_512)
    func post(_ n: Int, seconds: TimeInterval = 0, text: String = "We have reset Codex limits.") -> RadarPost {
        RadarPost(id: String(2_110_000_000_000_000_000 + n), text: text, published: now.addingTimeInterval(seconds), isReply: false)
    }

    @Test func switchSourceAfterInvalidOrLaggingData() async throws {
        let first = post(1, seconds: -500)
        let old = post(2, seconds: -2000)
        let new = post(3)
        var archive = RadarArchive()
        let initial = try await RadarScan.read(previous: archive) { _ in [first] }
        #expect(archive.ingest(initial, at: now, minutes: 5).isEmpty)
        let failover = try await RadarScan.read(previous: archive) { source in
            switch source {
            case .fx: throw MonitorError.timedOut
            case .tibo: return [old]
            case .nitter: return [first, new, new, old]
            }
        }
        #expect(failover.failed.count == 2)
        #expect(failover.source == .nitter)
        #expect(archive.ingest(failover, at: now, minutes: 5).map(\.id) == [new.id])
        #expect(archive.items.count == 3)
        #expect(archive.items.first?.confirmsReset == true)

        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = try LocalStore(root: tmp)
        defer { try? FileManager.default.removeItem(at: tmp) }
        try store.saveRadar(archive)
        var restored = try store.radarArchive()
        let repeatRead = try await RadarScan.read(previous: restored) { _ in [first, new] }
        #expect(restored.ingest(repeatRead, at: now, minutes: 5).isEmpty)
        #expect(restored.items == archive.items)
        let file = tmp.appendingPathComponent("radar.json")
        let mode = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
        try Data("{".utf8).write(to: file)
        #expect(throws: MonitorError.storage) { try store.radarArchive() }
    }

    @Test func errorBackoffAndRecovery() async throws {
        var archive = RadarArchive()
        let good = post(10, seconds: -1000)
        let initial = try await RadarScan.read(previous: archive) { _ in [good] }
        _ = archive.ingest(initial, at: now, minutes: 5)
        do {
            _ = try await RadarScan.read(previous: archive) { _ in [] }
            Issue.record("An empty feed must fail")
        } catch { #expect(error as? MonitorError == .connection) }
        for n in [60, 120, 240, 300, 300] {
            archive.failure(at: now.addingTimeInterval(60))
            #expect(archive.nextDelay(minutes: 5) == Double(n))
            #expect(archive.lastSuccess == now)
            #expect(archive.items.count == 1)
        }
        #expect(archive.ingest(initial, at: now.addingTimeInterval(3600), minutes: 5).isEmpty)
        #expect(archive.failures == 0)
        #expect(archive.failed.isEmpty)
    }

    @Test func dontReplayOldHalfOfMixedPosts() async throws {
        let old = post(4, seconds: -3600, text: "Codex limits have been reset. Next reset in 2 hours.")
        let missed = post(5, seconds: -4000, text: "Next reset in 15 minutes.")
        var archive = RadarArchive()
        let scan = try await RadarScan.read(previous: archive) { _ in [missed, old] }
        let messages = archive.ingest(scan, at: now, minutes: 5)
        #expect(messages.count == 1)
        #expect(messages.first?.signals.map(\.kind) == [.upcoming])
        #expect(archive.latestReset?.confirmsReset == true)
        #expect(archive.forecast(at: now)?.1.expected == now.addingTimeInterval(3600))
        #expect(archive.forecast(at: now.addingTimeInterval(3601)) == nil)
        let confirmation = post(6, seconds: 1)
        let newer = try await RadarScan.read(previous: archive) { _ in [confirmation] }
        #expect(archive.ingest(newer, at: now.addingTimeInterval(1), minutes: 5).first?.confirmsReset == true)
        #expect(archive.forecast(at: now.addingTimeInterval(1)) == nil)
    }

    @Test func identifiersAndTimeOrderSurviveTrimming() async throws {
        let posts = (0..<220).map { post($0, seconds: Double(-800 - $0), text: "Hello") }
        var archive = RadarArchive()
        let scan = try await RadarScan.read(previous: archive) { _ in posts.reversed() }
        _ = archive.ingest(scan, at: now, minutes: 10)
        #expect(archive.items.count == 200)
        #expect(archive.items.first?.id == posts.first?.id)
        let repeated = try await RadarScan.read(previous: archive) { _ in posts }
        #expect(repeated.items.isEmpty)
    }

    @Test func confirmationRequiresComparableFreshObservations() throws {
        let a = try sample(15, at: 100, allowed: false)
        let b = try sample(15, at: 101, allowed: true)
        let c = try sample(100, at: 102)
        #expect(RadarCheck.compare(before: a, after: b) == .restored)
        #expect(RadarCheck.compare(before: b, after: c) == .higher)
        #expect(try RadarCheck.compare(before: c, after: sample(100, at: 103)) == .unchanged)
        #expect(RadarCheck.compare(before: c, after: nil) == .unavailable)
        #expect(RadarCheck.compare(before: nil, after: c) == .noBaseline)
        #expect(try RadarCheck.compare(before: b, after: sample(100, at: 102, mins: 60)) == .noBaseline)
    }
}
