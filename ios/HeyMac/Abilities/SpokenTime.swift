import Foundation

/// Splits “to call Mum tomorrow at half past five” into what and when.
/// Reads only what it is sure about. Anything else returns nil and goes to a brain.
nonisolated enum SpokenTime {
    private static let ones = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve", "thirteen",
                               "fourteen", "fifteen", "sixteen", "seventeen", "eighteen", "nineteen"]
    private static let tens = ["twenty": 20, "thirty": 30, "forty": 40, "fifty": 50]
    private static let days = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]

    static func number(_ raw: String) -> Double? {
        let text = raw.lowercased()
        if let value = Double(text) { return value }
        if ["a", "an"].contains(text) { return 1 }
        if ["half an", "half a"].contains(text) { return 0.5 }
        if text.hasSuffix(" and a half"), let whole = number(String(text.dropLast(11))) { return whole + 0.5 }
        let parts = text.split { $0 == " " || $0 == "-" }.map(String.init)
        if parts.count == 1 { return ones.firstIndex(of: parts[0]).map(Double.init) ?? tens[parts[0]].map(Double.init) }
        if parts.count == 2, let ten = tens[parts[0]], let one = ones.firstIndex(of: parts[1]), (1...9).contains(one) { return Double(ten + one) }
        return nil
    }

    private struct When {
        var delay: TimeInterval?
        var dayDelay: Int?
        var day: Int? // from today
        var weekday: Int? // 1 is Sunday
        var part: String?
        var clock: (hour: Int, minute: Int, exact: Bool)?
        var isEmpty: Bool { delay == nil && dayDelay == nil && day == nil && weekday == nil && part == nil && clock == nil }
    }

    static func split(_ text: String, now: Date, calendar: Calendar = .current) -> (String, Date?)? {
        let word = "(?:" + (ones + tens.keys).joined(separator: "|") + ")"
        let amount = #"(?:\d+(?:\.\d+)?|half an?|"# + word + "(?:[ -]" + word + ")?(?: and a half)?|an?)"
        let unit = "(minute|min|hour|day|week)s?"
        let patterns: [(String, ([String], inout When) -> Bool)] = [
            ("in (\(amount)) \(unit)(?: and (a half|\(amount) (?:minute|min)s?))?", { p, when in
                guard when.delay == nil, when.dayDelay == nil, let count = number(p[0]) else { return false }
                if ["day", "week"].contains(p[1]) {
                    guard p[2].isEmpty, count == count.rounded(), count < 400 else { return false }
                    when.dayDelay = Int(count) * (p[1] == "week" ? 7 : 1)
                    return true
                }
                let size = p[1] == "hour" ? 3600.0 : 60
                var total = count * size
                if p[2] == "a half" { total += size / 2 } else if !p[2].isEmpty {
                    guard p[1] == "hour", let more = number(p[2].replacingOccurrences(of: #" min(ute)?s?$"#, with: "", options: .regularExpression)) else { return false }
                    total += more * 60
                }
                when.delay = total
                return total > 0
            }),
            (#"(today|tomorrow)(?: (morning|afternoon|evening|night))?"#, { p, when in
                guard when.day == nil, when.weekday == nil, p[1].isEmpty || when.part == nil else { return false }
                when.day = p[0] == "today" ? 0 : 1
                if !p[1].isEmpty { when.part = p[1] }
                return true
            }),
            (#"(?:on |this )?("# + days.joined(separator: "|") + #")(?: (morning|afternoon|evening|night))?"#, { p, when in
                guard when.day == nil, when.weekday == nil, p[1].isEmpty || when.part == nil else { return false }
                when.weekday = days.firstIndex(of: p[0])! + 1
                if !p[1].isEmpty { when.part = p[1] }
                return true
            }),
            (#"(this|in the) (morning|afternoon|evening)|(tonight)|at (night)"#, { p, when in
                guard when.part == nil else { return false }
                when.part = p[1] + (p[2].isEmpty ? "" : "night") + p[3]
                if p[0] != "in the", p[3].isEmpty, when.day == nil && when.weekday == nil { when.day = 0 }
                return true
            }),
            (#"(?:at|by) (noon|midday|midnight)"#, { p, when in
                guard when.clock == nil else { return false }
                when.clock = (p[0] == "midnight" ? 24 : 12, 0, true)
                return true
            }),
            (#"(?:at|by) (half|(?:a )?quarter|\#(word)(?:[ -]\#(word))?|\d{1,2}) (past|to) (\#(word)|\d{1,2})(?: ?([ap])\.?m\.?)?"#, { p, when in
                guard when.clock == nil, let hour = number(p[2]).map(Int.init), (1...12).contains(hour),
                      let minutes = p[0] == "half" ? 30 : p[0].hasSuffix("quarter") ? 15 : number(p[0]).map(Int.init), (1...30).contains(minutes) else { return false }
                let total = (hour * 60 + (p[1] == "to" ? -minutes : minutes) + 720) % 720
                when.clock = set(total < 60 ? 12 : total / 60, total % 60, p[3], false)
                return true
            }),
            (#"(?:at|by) (\d{1,2}|\#(word))(?:(:| )(\d{2}|\#(word)(?:[ -]\#(word))?))?(?: o'?clock)?(?: ?([ap])\.?m\.?)?"#, { p, when in
                guard when.clock == nil, let hour = number(p[0]).map(Int.init), hour < 24,
                      let minute = p[2].isEmpty ? 0 : number(p[2]).map(Int.init), minute < 60,
                      p[3].isEmpty || (1...12).contains(hour), p[2].isEmpty || minute >= 10 || p[2].hasPrefix("0") else { return false }
                when.clock = set(hour, minute, p[3], p[0].hasPrefix("0"))
                return true
            })
            , (#"(\d{1,2})(?::(\d{2}))? ?([ap])\.?m\.?"#, { p, when in
                guard when.clock == nil, let hour = Int(p[0]), (1...12).contains(hour), let minute = p[1].isEmpty ? 0 : Int(p[1]), minute < 60 else { return false }
                when.clock = set(hour, minute, p[2], false)
                return true
            })
        ]
        func set(_ hour: Int, _ minute: Int, _ half: String, _ padded: Bool) -> (Int, Int, Bool) {
            if half == "p" { return (hour % 12 + 12, minute, true) }
            if half == "a" { return (hour % 12, minute, true) }
            return (hour, minute, padded || hour > 12 || hour == 0)
        }

        // A time belongs at either end of the sentence. “Look at two houses” isn't one.
        var rest = text.replacingOccurrences(of: "’", with: "'").trimmingCharacters(in: .punctuationCharacters.union(.whitespaces)), when = When()
        var found = true
        while found {
            found = false
            for (pattern, read) in patterns {
                for anchored in [#"(?:^|[\s,]+)(?:"# + pattern + #")[\s,.!?]*$"#, "^(?:" + pattern + #")(?=[\s,]|$)[\s,]*"#] where !found {
                    guard let regex = try? NSRegularExpression(pattern: anchored, options: .caseInsensitive),
                          let m = regex.firstMatch(in: rest, range: NSRange(rest.startIndex..., in: rest)), let range = Range(m.range, in: rest) else { continue }
                    let parts = (1..<m.numberOfRanges).map { Range(m.range(at: $0), in: rest).map { rest[$0].lowercased() } ?? "" }
                    var next = when
                    guard read(parts + ["", ""], &next) else { continue }
                    when = next
                    rest.removeSubrange(range)
                    found = true
                }
            }
        }
        rest = rest.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .punctuationCharacters.union(.whitespaces))
            .replacingOccurrences(of: #"(?i)^(?:to|that|about) "#, with: "", options: .regularExpression)
        // A leftover hint of time means it wasn't understood.
        let hints = #"(?i)\b(?:today|tonight|tomorrow|morning|afternoon|evening|noon|midnight|weekend|weekday|o'?clock|minutes?|mins?|hours?|every|each|daily|weekly|monthly|"#
            + days.joined(separator: "|") + #")s?\b|\b(?:next|this|in a|in \w+) (?:week|month|year)s?\b|\bon the \d|\d(?:st|nd|rd|th)\b|\bon (?:january|february|march|april|may|june|july|august|september|october|november|december)\b|\band a half$"#
            // Dates and distances it doesn't read.
            + #"|\bfrom now\b|\bday after\b|\ba week\b|\bweeks? from\b|\bseconds?\b|\b(?:on|in|by|for) (?:january|february|march|april|may|june|july|august|september|october|november|december|christmas|easter|new year)\b"#
            + #"|\b(?:january|february|march|april|may|june|july|august|september|october|november|december) \d|\d (?:of )?(?:january|february|march|april|may|june|july|august|september|october|november|december)\b"#
            + #"|\d ?[ap]\.?m\b|\bat \d|\b(?:around|before|after|past|until|till) (?:a )?(?:\d|(?:half|quarter|"# + word + #")\b)|\b(?:half|quarter|\d+|"# + word + #") (?:past|to) (?:\d|"# + word + #"\b)"#
            + #"|\bat "# + word + #"(?: (?:sharp|oh|"# + word + #")\b|$)|\b(?:by|for|and|or|due|before|after|until|till|around|about|from|at|next|this|the|a)$|^(?:next|and|at|by)\b"#
        guard !rest.isEmpty, rest.count <= 200, rest.range(of: hints, options: .regularExpression) == nil else { return nil }
        if when.isEmpty { return (rest, nil) }
        guard let date = resolve(when, now, calendar), date > now else { return nil }
        return (rest, date)
    }

    private static func resolve(_ when: When, _ now: Date, _ calendar: Calendar) -> Date? {
        if let delay = when.delay {
            guard when.clock == nil, when.day == nil, when.weekday == nil, when.part == nil, when.dayDelay == nil else { return nil }
            return now.addingTimeInterval(delay)
        }
        let today = calendar.startOfDay(for: now)
        func at(_ day: Int, _ hour: Int, _ minute: Int) -> Date? {
            // Setting the clock instead of adding hours keeps daylight saving days right.
            calendar.date(byAdding: .day, value: day + hour / 24, to: today).flatMap { calendar.date(bySettingHour: hour % 24, minute: minute, second: 0, of: $0) }
        }
        var day = when.day ?? when.dayDelay
        if let weekday = when.weekday {
            guard day == nil else { return nil }
            day = (weekday - calendar.component(.weekday, from: now) + 7) % 7
        }
        guard let clock = when.clock else {
            if let part = when.part {
                let hour = ["morning": 9, "afternoon": 15, "evening": 19, "night": 21][part]!
                guard let first = at(day ?? 0, hour, 0) else { return nil }
                if first > now { return first }
                return when.weekday != nil ? at(day! + 7, hour, 0) : day == nil ? at(1, hour, 0) : nil
            }
            if let days = when.dayDelay { return calendar.date(byAdding: .day, value: days, to: now) }
            guard let day else { return nil }
            return day == 0 ? (when.weekday == nil ? nil : at(7, 9, 0)) : at(day, 9, 0)
        }
        var hours: [Int]
        switch (clock.exact, when.part) {
        case (true, _): hours = [clock.hour]
        case (_, "morning"): hours = [clock.hour % 12]
        case (_, "night") where (day ?? 0) == 0 && calendar.component(.hour, from: now) < 5 && (1...4).contains(clock.hour): hours = [clock.hour]
        case (_, "night"): hours = [(1...4).contains(clock.hour) ? clock.hour + 24 : clock.hour == 12 ? 24 : clock.hour + 12]
        case (_, .some): hours = [clock.hour % 12 + 12]
        // At a quarter to midnight, “at one” could be either.
        case (_, nil) where (day ?? 0) == 0 && when.weekday == nil && (clock.hour < 6 || clock.hour == 12)
            && !(5..<22).contains(calendar.component(.hour, from: now)): return nil
        // Nobody means four in the morning without saying so.
        default: hours = (day ?? 0) == 0 && when.weekday == nil ? ((6...11).contains(clock.hour) ? [clock.hour, clock.hour + 12] : [clock.hour % 12 + 12])
            : [(7...11).contains(clock.hour) ? clock.hour : clock.hour % 12 + 12]
        }
        let first = day ?? 0
        if let date = hours.lazy.compactMap({ at(first, $0, clock.minute) }).first(where: { $0 > now }) { return date }
        guard when.weekday != nil || day == nil else { return nil }
        return at(first + (when.weekday != nil ? 7 : 1), hours[0], clock.minute)
    }
}
