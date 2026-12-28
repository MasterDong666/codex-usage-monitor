import Foundation

public enum RadarKind: String, Codable, Sendable, Equatable {
    case upcoming, completed, adjustment
}

public struct RadarSignal: Codable, Equatable, Sendable {
    public let kind: RadarKind
    public let summary: String
    public let plans: String?
    public let scope: String?
    public let expected: Date?
    public let timing: String?

    public init(kind: RadarKind, summary: String, plans: String? = nil, scope: String? = nil,
                expected: Date? = nil, timing: String? = nil) {
        self.kind = kind
        self.summary = summary
        self.plans = plans
        self.scope = scope
        self.expected = expected
        self.timing = timing
    }
}

private extension String {
    func has(_ pattern: String) -> Bool {
        range(of: pattern, options: .regularExpression) != nil
    }

    func groups(_ pattern: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: self, range: NSRange(startIndex..., in: self)) else { return nil }
        return (0..<match.numberOfRanges).map {
            guard let range = Range(match.range(at: $0), in: self) else { return "" }
            return String(self[range])
        }
    }

    func substituting(_ pattern: String, with replacement: String) -> String {
        replacingOccurrences(of: pattern, with: replacement, options: .regularExpression)
    }
}

/// Rules for announcements by the monitored account. A post never proves that a
/// particular account recovered. That requires a new, independent usage snapshot.
public enum RadarRules {
    public static func classify(_ text: String, published: Date) -> [RadarSignal] {
        let normalized = String(text.prefix(4096)).lowercased()
            .substituting(#"https?://\S+|@\w+"#, with: " ")
            .substituting("[‘’]", with: "'")
            .substituting("[‐‑–—]", with: "-")
            .substituting(#"([ap])\.m\."#, with: "$1m")
            .substituting(#"\bat no extra (?:charge|cost)\b"#, with: "for free")
            .substituting(#",? (?:and|then) (?=(?:we'll|we will|i'll|i will) reset\b)"#, with: "|")
            .substituting(#"(\?\s*|[!;\n]+|\.(?!\d))"#, with: "$1|")
            .substituting(#"\s+"#, with: " ")
        let sentences = normalized.split(separator: "|").map {
            $0.trimmingCharacters(in: CharacterSet(charactersIn: " .!,;\n"))
        }.filter { !$0.isEmpty }
        var results = [RadarSignal]()
        var priorReset = false

        for (index, sentence) in sentences.enumerated() {
            var clause = sentence
            let followsReset = priorReset
            priorReset = false
            guard !excluded(clause) else { continue }
            // A second announcement often uses "another one" and puts the
            // time in a short follow-up sentence. Never inherit the first ETA.
            if followsReset && clause.has(#"\b(?:another|second|next) one\b"#) {
                clause = clause.substituting(#"\b(another|second|next) one\b"#, with: "$1 reset")
            }
            if index + 1 < sentences.count {
                let next = sentences[index + 1]
                if next.has(#"^(?:it |this one )?(?:lands?|landing|arrives?|arriving|at|by|before|around) "#),
                   !next.has(#"\breset"#), !excluded(next) {
                    clause += " " + next
                }
            }
            guard let (kind, summary) = detect(clause) else { continue }
            let time = kind == .upcoming ? eta(clause, published: published) : nil
            if let date = time?.date, date <= published { continue }
            var plans = plans(in: clause)
            if plans == nil, index > 0, sentences[index - 1].has(#"^(?:to |for |hey )"#) {
                plans = self.plans(in: sentences[index - 1])
            }
            let signal = RadarSignal(kind: kind, summary: summary, plans: plans, scope: scope(in: clause),
                                     expected: time?.date, timing: time?.timing)
            if !results.contains(signal) { results.append(signal) }
            priorReset = kind == .completed || kind == .upcoming
        }
        return results.sorted { $0.kind == .upcoming && $1.kind != .upcoming }
    }

    private static func excluded(_ s: String) -> Bool {
        s.contains("?") ||
        s.has(#"\b(?:no|not|never|without|wasn't|hasn't|haven't|didn't|don't|can't|won't|isn't|wouldn't|aren't|couldn't|shouldn't|cancelled|canceled|delayed|postponed)\b"#) ||
        s.has(#"\b(?:if|unless|maybe|perhaps|might|could|would|should we|we should|wish|hope|hoping|i think|thinking about|considering|joke|kidding|jk|rumou?rs?|imagine|how about|what if)\b"#) ||
        s.has(#"\b(?:remember|previously|yesterday|ago|last (?:time|night|week|month|year|\w+day)|used to|daily at|every (?:single |[0-9]+ )?(?:hours?|days?|weeks?|months?))\b"#) ||
        s.has(#"\b(?:passwords?|api keys?|api rate limits?|git|hard reset|factory reset|reset button|caches?|billing cycle|context window|settings|sessions?|servers?)\b"#) ||
        s.has(#"\b(?:my|his|her|your own) (?:codex |chatgpt )?(?:accounts?|app|usage|credits?|limits?|quota)\b"#)
    }

    private static func detect(_ s: String) -> (RadarKind, String)? {
        if s.has(#"\b(?:banked|on-demand|redeemable|bonus|extra) (?:codex )?resets?\b"#) {
            guard s.has(#"\b(?:online|live|activated|available|landed|landing|loaded|added|adding|giving|granted|shipped|credited|gets?|receive|arriv\w+|rolling out|we have|you have)\b"#) else { return nil }
            return (.adjustment, "公布额外的额度重置机会")
        }

        let quota = s.has(#"\b(?:codex|limits?|usage|quotas?|credits?|allowance)\b"#)
        if quota && s.has(#"\b(?:limits?|quota|credits?) (?:are |is )?(?:now )?(?:back to 100%|fully restored|fully replenished)"#) {
            return (.completed, "已宣布恢复使用额度")
        }
        if s.has(#"\breset(?:s|ting)?\b"#) {
            let target = quota || s.has(#"\b(?:global|everyone|all users|all accounts|plus|pro|weekly|5[- ]hour)\b"#)
            let announcement = target ||
                s.has(#"^(?:tomorrow,? )?(?:there is )?(?:(?:the|a|another|second|next|first|full|one more) )?reset\b"#) ||
                s.has(#"\b(?:we|i)(?:'ll| will)? reset (?:them |it )?(?:again|tomorrow|tonight)\b"#)
            let future = s.has(#"\b(?:tomorrow|tonight|later today|soon|(?:in|within) (?:the next |about |around )?(?:\d+|an? |one |two |three |half )|(?:at|by|before|around) (?:\d|noon|midnight))"#) ||
                s.has(#"\breset (?:lands? |landing )?(?:today|this (?:evening|afternoon)|next week)$"#)
            let plan = s.has(#"\b(?:(?:will|going to|we'll|i'll|scheduled to) (?:be )?reset|(?:we're|i'm|we are|i am) resetting)\b"#) ||
                s.has(#"\breset (?:will (?:land|happen|roll)|is (?:scheduled|coming)|coming|planned|scheduled)\b"#)
            let landed = s.has(#"\b(?:reset (?:has |just |is |was |is now )?(?:landed|done|completed?|live|finished|rolled out)|done now|reset successful|successfully reset|just reset|reset (?:is )?now live)\b"#)
            let past = s.has(#"\b(?:(?:we've|i've|we have|i have|we|i) (?:now |also |just )?reset|(?:have been|has been|were|was|are|is) (?:just |now |fully )?reset)\b"#) ||
                s.has(#"\b(?:limits?|quota) reset(?: now| just now)?$|\breset for everyone$"#)
            if announcement && landed { return (.completed, "已宣布完成额度重置") }
            if announcement && (plan || future) {
                return (.upcoming, "即将重置使用额度")
            }
            if target && past { return (.completed, "已宣布完成额度重置") }
        }
        guard quota else { return nil }
        if s.has(#"\b(?:extra|additional|bonus|free|more) (?:codex )?(?:usage|credits?|quota|tokens?)\b"#),
           s.has(#"\b(?:gets?|getting|giving|granted|added|adding|available|receive|included|offering|now|live|giving away)\b"#) {
            return (.adjustment, "公布额外使用额度")
        }
        let cap = s.has(#"\b(?:limits?|quotas?|allowances?|credits?)\b"#)
        if (cap && s.has(#"\b(?:increas(?:ed|ing)|rais(?:ed|ing)|boost(?:ed|ing)|doubl(?:ed|ing)|tripl(?:ed|ing)|lifted|upped)\b"#))
            || s.has(#"\b(?:now|giving|gets?|getting|announcing|enjoy)\b.*\b\d+x (?:codex )?(?:usage|limits?|quota)\b"#) {
            return (.adjustment, "宣布提高使用额度")
        }
        if cap && s.has(#"\b(?:adjusted|adjusting|lowered|lowering|reduced|reducing|changed|changing|removed|removing|unlimited)\b"#) {
            return (.adjustment, "宣布调整使用限制")
        }
        return nil
    }

    private static func plans(in text: String) -> String? {
        let names = ["Plus", "Pro", "Business", "Enterprise", "Edu"]
        var plans = names.filter { text.has(#"\b"# + $0.lowercased() + #"\b"#) }
        for tier in ["Free", "Go", "Team"] where text.has(#"\b(?:chatgpt "# + tier.lowercased() + #"\b|"# + tier.lowercased() + #" (?:tier|plan|users?|accounts?))\b"#) {
            plans.append(tier)
        }
        return plans.isEmpty ? nil : plans.joined(separator: "、")
    }

    private static func scope(in text: String) -> String? {
        var values = [String]()
        if text.has(#"\b(?:all|every) paid\b"#) { values.append("所有付费账号") }
        else if text.has(#"\b(?:global|everyone|everybody|(?:all|every) (?:codex |chatgpt )?(?:users?|accounts?|plans?))\b"#) {
            values.append("全部账号")
        }
        let scope = text.substituting(#"\b(?:in|within|for) (?:the next |about |around )?(?:5|five|7|seven)[- ]?(?:hours?|hrs?|h|days?)\b"#, with: "")
        if scope.has(#"\b(?:5|five)[- ]?(?:hours?|hrs?|h)\b"#) { values.append("5 小时额度") }
        if scope.has(#"\bdaily\b"#) { values.append("每日额度") }
        if scope.has(#"\b(?:weekly|(?:7|seven)[- ]?days?)\b"#) { values.append("每周额度") }
        if text.has(#"\bmonthly\b"#) { values.append("每月额度") }
        return values.isEmpty ? nil : values.joined(separator: " · ")
    }
}

private extension RadarRules {
    /// Resolve against publication time, never against the polling time or the
    /// viewer's time zone. Ambiguous or unzoned wall times have no countdown.
    static func eta(_ s: String, published: Date) -> (date: Date, timing: String)? {
        let relative = #"\b(in|within)(?: the next)?(?: (about|around|roughly|approximately))? (\d+(?:\.\d+)?|an?|one|two|three|half an?) ?(minutes?|mins?|m|hours?|hrs?|h)\b"#
        if let match = s.groups(relative), !s.has(#"\b(?:minutes?|hours?) (?:and )?\d"#) {
            let words = ["a": 1.0, "an": 1, "one": 1, "two": 2, "three": 3, "half an": 0.5]
            guard let value = Double(match[3]) ?? words[match[3]], value > 0, value.isFinite else { return nil }
            let seconds = value * (match[4].hasPrefix("h") ? 3600 : 60)
            guard seconds <= 31 * 86400 else { return nil }
            let deadline = match[1] == "within" || match[0].hasPrefix("in the next")
            let label = deadline ? "最迟" : (match[2].isEmpty ? "预计" : "约")
            return (published.addingTimeInterval(seconds), label)
        }

        let clock = #"\b(?:(by|before|around|about|at|approximately) )?(?:(noon|midnight)|(\d{1,2})(?::(\d{2}))? ?([ap]m)?) ?(utc|gmt|pst|pdt|pt|pacific time|est|edt|et)\b(?! *[+-]\d)"#
        guard let match = s.groups(clock), let zone = timeZone(match[6]),
              !s.has(#"\b(?:mon|tues|wednes|thurs|fri|satur|sun)day\b|\bnext (?:month|week)\b|\d+ ?(?:[ap]m)? ?(?:-|to|or) ?\d+[: ]?(?:\d\d)? ?(?:[ap]m|utc|gmt|pst|pdt|pt)\b"#)
        else { return nil }
        var hour = Int(match[3]) ?? (match[2] == "noon" ? 12 : 0)
        let minute = Int(match[4]) ?? 0
        if !match[5].isEmpty {
            guard (1...12).contains(hour) else { return nil }
            hour = hour % 12 + (match[5] == "pm" ? 12 : 0)
        } else if match[2].isEmpty && match[4].isEmpty && (1...12).contains(hour) {
            return nil
        }
        guard hour < 24, minute < 60 else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        var day = calendar.startOfDay(for: published)
        if let date = s.groups(#"\b(\d{4})-(\d\d)-(\d\d)\b"#) {
            guard let year = Int(date[1]), let month = Int(date[2]), let num = Int(date[3]),
                  let explicit = calendar.date(from: DateComponents(year: year, month: month, day: num)),
                  calendar.component(.month, from: explicit) == month,
                  calendar.component(.day, from: explicit) == num else { return nil }
            day = explicit
        } else if s.has(#"\b(?:jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]* \d|\d{1,2}/\d{1,2}|day after tomorrow"#) {
            return nil
        } else if s.has(#"\btomorrow\b"#) || (match[2] == "midnight" && s.has(#"\btonight\b"#)) {
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { return nil }
            day = next
        }
        let wallTime = DateComponents(hour: hour, minute: minute, second: 0)
        let start = day.addingTimeInterval(-1)
        guard let date = calendar.nextDate(after: start, matching: wallTime, matchingPolicy: .strict, repeatedTimePolicy: .first),
              calendar.isDate(date, inSameDayAs: day),
              date == calendar.nextDate(after: start, matching: wallTime, matchingPolicy: .strict, repeatedTimePolicy: .last)
        else { return nil }
        switch match[1] {
        case "before", "by": return (date, "最迟")
        case "around", "about", "approximately": return (date, "约")
        default: return (date, "预计")
        }
    }

    static func timeZone(_ name: String) -> TimeZone? {
        switch name {
        case "pt", "pacific time": return TimeZone(identifier: "America/Los_Angeles")
        case "et": return TimeZone(identifier: "America/New_York")
        case "pst": return TimeZone(secondsFromGMT: -8 * 3600)
        case "pdt": return TimeZone(secondsFromGMT: -7 * 3600)
        case "est": return TimeZone(secondsFromGMT: -5 * 3600)
        case "edt": return TimeZone(secondsFromGMT: -4 * 3600)
        case "utc", "gmt": return TimeZone(secondsFromGMT: 0)
        default: return nil
        }
    }
}
