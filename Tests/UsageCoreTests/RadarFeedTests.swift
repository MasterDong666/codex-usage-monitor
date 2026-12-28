import Foundation
import Testing
@testable import UsageCore

struct RadarFeedTests {
    private let now = Date(timeIntervalSince1970: 1_700_000_000)
    private let stamp = "Tue, 14 Nov 2023 22:13:20 GMT"
    private let id = "1800000000000000001"

    private func rss(_ items: String, build: String = "") -> Data {
        Data("""
        <rss xmlns:dc="http://purl.org/dc/elements/1.1/"><channel>
        \(build)\(items)
        </channel></rss>
        """.utf8)
    }

    @Test func safeDestinations() {
        #expect(RadarPost.url(for: id)?.absoluteString == "https://x.com/thsottiaux/status/\(id)")
        for bad in ["", "123", "0\(id)", "\(id)000", "\(id)\n", "\(id)?a", "７\(id)", "../\(id)", "\(id)@other"] {
            #expect(RadarPost.url(for: bad) == nil)
        }
    }

    @Test func fxRejectsParentsRepostsQuotesDuplicatesAndFutureDates() throws {
        var rows: [[String: Any]] = []
        let base: [String: Any] = [
            "id": id, "type": "status", "created_timestamp": 1_700_000_000,
            "author": ["screen_name": "thsottiaux"], "text": "Thanks!", "reposted_by": NSNull(),
            "replying_to": ["screen_name": "someone"], "quote": ["text": "Codex limits will reset."]
        ]
        for diff: [String: Any] in [
            ["id": "1800000000000000002", "author": ["screen_name": "other"]],
            ["id": "1800000000000000003", "reposted_by": ["screen_name": "thsottiaux"]],
            ["id": "1800000000000000004", "created_timestamp": 1_700_000_800],
            ["id": "1800000000000000005", "text": "RT @other: Codex reset!"],
            ["id": "1800000000000000006", "created_timestamp": 1_699_999_000, "replying_to": NSNull()],
            [:], [:]
        ] {
            rows.append(base.merging(diff) { _, replacement in replacement })
        }
        let data = try JSONSerialization.data(withJSONObject: ["code": 200, "results": rows])
        let posts = try RadarSource.fx.decode(data, now: now)
        #expect(posts.map(\.id) == [id, "1800000000000000006"])
        #expect(posts.map(\.isReply) == [true, false])
        #expect(posts.first?.published == now)
        #expect(posts.first?.text == "Thanks!")
    }

    @Test func tiboReadsOnlyTheAuthorsBody() throws {
        let data = rss("""
        <item><title>Codex limit reset!</title><link>https://x.com/thsottiaux/status/\(id)</link>
        <pubDate>\(stamp)</pubDate><description><![CDATA[Thank you!

        💬 Replying to: "Will Codex reset in an hour?"

        📊 Live Dashboard: https://tibosay.com]]></description></item>
        <item><link>https://x.com/thsottiaux/status/1800000000000000002</link>
        <pubDate>\(stamp)</pubDate><description>News &amp; notes

        📊 Live Dashboard: https://tibosay.com</description></item>
        """, build: "<lastBuildDate>\(stamp)</lastBuildDate>")
        let posts = try RadarSource.tibo.decode(data, now: now)
        #expect(posts.count == 2)
        #expect(posts.first { $0.id == id } == RadarPost(id: id, text: "Thank you!", published: now, isReply: true))
        #expect(posts.first { $0.id != id }?.text == "News & notes")
        #expect(throws: (any Error).self) {
            try RadarSource.tibo.decode(data, now: now.addingTimeInterval(3601))
        }
    }

    @Test func nitterUsesOriginalTitleAndRejectsUntrustedItems() throws {
        func entry(_ n: Int, title: String = "R to @reader_1: Thanks!", author: String = "@thsottiaux",
                   host: String = "nitter.mizuki.st", handle: String = "thsottiaux") -> String {
            """
            <item><title>\(title)</title><dc:creator>\(author)</dc:creator>
            <description><![CDATA[<p>Thanks!</p><blockquote>Codex will reset today</blockquote>]]></description>
            <link>http://\(host)/\(handle)/status/180000000000000000\(n)#m</link>
            <pubDate>Tue, 14 Nov 2023 22:13:20 +0000</pubDate></item>
            """
        }
        let data = rss([entry(1), entry(2, title: "RT by @thsottiaux: Other"),
                        entry(3, author: "@other"), entry(4, host: "x.com.example.org"),
                        entry(5, handle: "other"), entry(6, host: "recipient@x.com")].joined())
        let posts = try RadarSource.nitter.decode(data, now: now.addingTimeInterval(864000))
        #expect(posts == [RadarPost(id: id, text: "Thanks!", published: now, isReply: true)])
    }

    @Test func brokenOrUnsafeFeedsCannotAppearSuccessful() {
        let xml = """
        <!DOCTYPE rss [<!ENTITY ext SYSTEM "file:///not-a-resource">]>
        <rss><channel><item><description>&ext;</description></item></channel></rss>
        """
        for data in [Data(xml.utf8), Data("<html>login</html>".utf8), rss(""), Data(repeating: 1, count: 1_048_577)] {
            #expect(throws: (any Error).self) { try RadarSource.tibo.decode(data, now: now) }
        }
        for invalid in [#"{"code":404,"results":[]}"#, #"{"code":200,"results":[]}"#, ""] {
            #expect(throws: (any Error).self) { try RadarSource.fx.decode(Data(invalid.utf8), now: now) }
        }
    }
}
