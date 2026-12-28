import Foundation
import Testing
@testable import UsageCore

struct RadarRulesTests {
    private let published = Date(timeIntervalSince1970: 1_798_334_512)

    private func classify(_ text: String, at iso: String = "2026-12-27T01:21:52Z") throws -> [RadarSignal] {
        let date = try Date(iso, strategy: .iso8601)
        return RadarRules.classify(text, published: date)
    }

    @Test func separateSignalsAndLocalDay() throws {
        let result = try classify("Plus reset was stuck, but done now. Tomorrow there is another one. Lands by 4pm PST.")
        #expect(result.map(\.kind) == [.upcoming, .completed])
        let future = try #require(result.first)
        let past = try #require(result.last)
        #expect(future.timing == "最迟")
        #expect(future.expected?.ISO8601Format() == "2026-12-28T00:00:00Z")
        #expect(future.plans == nil)
        #expect(past.plans == "Plus")
        #expect(past.expected == nil)
    }

    @Test func announcementsAndScope() throws {
        let completed = try #require(classify("We’ve just reset everyone's weekly and 5-hour Codex limits!").first)
        #expect(completed.kind == .completed)
        #expect(completed.scope == "全部账号 · 5 小时额度 · 每周额度")
        let future = try #require(classify("We'll reset Codex usage limits for Plus and Pro in 2 hours").first)
        #expect(future.kind == .upcoming)
        #expect(future.plans == "Plus、Pro")
        #expect(future.expected?.ISO8601Format() == "2026-12-27T03:21:52Z")
        #expect(future.timing == "预计")
        let vague = try #require(classify("Tomorrow, we reset again.").first)
        #expect(vague.kind == .upcoming)
        #expect(vague.scope == nil)
        #expect(vague.plans == nil)
        #expect(vague.expected == nil)
        #expect(vague.timing == nil)
        for text in ["Codex rate limits have been reset.", "Reset landed!", "We reset all Codex limits.",
                     "Your weekly Codex quota is now back to 100%."] {
            let signals = try classify(text)
            #expect(signals.map(\.kind) == [.completed], "\(text)")
        }
    }

    @Test func timingIsNotAQuotaWindow() throws {
        let events = try classify("We just reset Pro limits, and we'll reset them again in the next 5 hours.")
        #expect(events.map(\.kind) == [.upcoming, .completed])
        #expect(events.first?.scope == nil)
        #expect(events.first?.timing == "最迟")
        #expect(events.last?.plans == "Pro")
        let gift = try #require(classify("For ChatGPT Business teams. We have a banked reset at no extra cost.").first)
        #expect(gift.kind == .adjustment)
        #expect(gift.plans == "Business")
    }

    @Test func clocksAndOffsets() throws {
        for (text, iso, label) in [
            ("Reset lands before 1pm PST today", "2026-07-02T21:00:00Z", "最迟"),
            ("Second reset landing tomorrow by 4pm PDT.", "2026-07-03T23:00:00Z", "最迟"),
            ("Global reset tomorrow around 4:30 PM PT", "2026-07-03T23:30:00Z", "约"),
            ("Codex reset at 20:15 UTC today", "2026-07-02T20:15:00Z", "预计"),
            ("Reset lands within the next 30 min.", "2026-07-02T18:30:00Z", "最迟"),
            ("Codex reset in about half an hour.", "2026-07-02T18:30:00Z", "约"),
            ("Reset tomorrow at noon UTC", "2026-07-03T12:00:00Z", "预计"),
            ("Reset on 2026-07-10 at 12:30am PT", "2026-07-10T07:30:00Z", "预计"),
        ] {
            let event = try #require(classify(text, at: "2026-07-02T18:00:00Z").first, "\(text)")
            #expect(event.kind == .upcoming)
            #expect(event.expected?.ISO8601Format() == iso, "\(text)")
            #expect(event.timing == label)
        }
    }

    @Test func uncertainClockNeverGuessed() throws {
        for text in [
            "Global reset tomorrow at 4pm.", "Reset tomorrow by EOD.", "Reset tomorrow at 4 PT",
            "Reset tomorrow at 25:00 UTC", "Reset tomorrow by 3-5pm PST", "Reset tomorrow at 9am UTC+8",
            "Reset tomorrow in 10-20 minutes", "Reset tomorrow at 4pm CST",
        ] {
            let signal = try #require(classify(text).first, "\(text)")
            #expect(signal.kind == .upcoming)
            #expect(signal.expected == nil, "\(text)")
            #expect(signal.timing == nil, "\(text)")
        }
        let elapsed = try classify("Reset at 2pm PST today")
        #expect(elapsed.isEmpty)
        for (time, at) in [("1:30am", "2026-11-01T01:21:52Z"), ("2:30am", "2026-03-08T01:21:52Z")] {
            let dst = try #require(classify("Global reset tomorrow at \(time) PT", at: at).first)
            #expect(dst.expected == nil)
        }
    }

    @Test func adjustmentsNeverVerifyRecovery() throws {
        for text in [
            "Banked reset is online.", "A banked reset has been activated and will land by 4pm PT.",
            "You now get extra Codex credits!", "We've raised Codex usage limits for Plus.",
            "We are reducing weekly limits for Free users.", "Codex limits just doubled!",
            "To all ChatGPT Business teams. We have a banked reset for you.",
        ] {
            let events = try classify(text)
            #expect(events.map(\.kind) == [.adjustment], "\(text)")
            #expect(events.first?.expected == nil)
        }
    }

    @Test func noSpeculationOrChatter() throws {
        for text in [
            "We might reset Codex limits tomorrow", "When is the next Codex reset?",
            "How about I reset every day.", "No reset tomorrow.", "I didn't reset any limits.",
            "We reset Codex limits last week.", "Yesterday we increased limits for Plus.",
            "I just reset my password for Codex.", "Reset your API keys in 20 minutes.",
            "At 4pm PST, something was pressed.", "Working on the sound for my reset button",
            "Back to 100%. What's everyone building?", "What if we doubled Codex limits?",
            "3x usage means resets hit harder.", "I wish we had higher usage limits.",
            "A banked reset is a useful tool.", "Can I use Codex after the reset tomorrow?",
            "We'll reset all limits tomorrow, just kidding.", "Plus reset got stuck.",
            "We reset weekly limits every week.", "It's a long way to the next reset.",
            "Codex usage increased after launch.", "We reset Codex limits last Friday!",
            "I just reset my Codex app.", "Limits reset every 5 hours.", "We should reset Plus tomorrow.",
        ] {
            let signals = RadarRules.classify(text, published: published)
            #expect(signals.isEmpty, "\(text)")
        }
    }
}
