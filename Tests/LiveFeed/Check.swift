// Explicit opt-in. Requests the same public feeds as the app. No profiles,
// notification center or Application Support files are accessed.
import Foundation
import UsageCore

@main
struct LiveFeed {
    static func main() async throws {
        let result = await withTaskGroup(of: (RadarSource, [RadarPost]).self) { group in
            for source in RadarSource.allCases {
                group.addTask {
                    do { return (source, try await source.fetch()) }
                    catch { print(source.name, "failed", error); return (source, []) }
                }
            }
            var live = [RadarSource: [RadarPost]]()
            for await (source, posts) in group where !posts.isEmpty { live[source] = posts }
            return live
        }
        var archive = RadarArchive()
        var total = 0
        for source in RadarSource.allCases {
            guard let posts = result[source], let newest = posts.first else { continue }
            let scan = try await RadarScan.read(previous: RadarArchive()) { src in
                guard src == source else { throw MonitorError.connection }
                return posts
            }
            let alerts = archive.ingest(scan, at: .now, minutes: 5)
            let relevant = scan.items.filter { !$0.signals.isEmpty }
            let repeats = archive.ingest(scan, at: .now, minutes: 5)
            guard repeats.isEmpty else { throw MonitorError.duplicate }
            print(source.name, "posts", posts.count, "replies", posts.filter(\.isReply).count,
                  "latest", newest.id, newest.published.ISO8601Format(), "signals in", relevant.count,
                  "currently actionable", alerts.count, "repeated", repeats.count)
            for item in relevant.prefix(8) {
                print(" ", item.id, item.signals.map { [$0.kind.rawValue, $0.plans ?? "?", $0.expected?.ISO8601Format() ?? "?"].joined(separator: "/") })
            }
            total += 1
        }
        guard total > 0 else { throw MonitorError.connection }
        print("Read", total, "live sources,", archive.items.count, "unique posts including replies")
    }
}
