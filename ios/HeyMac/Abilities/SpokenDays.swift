import Foundation

/// “on weekdays”, “every Monday and Friday”, “every morning”.
nonisolated enum SpokenDays {
    static let names = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]

    /// Cuts the days out of a text with a space at both ends. Empty if it names none that repeat.
    /// `strict` wants “every” or “on” in front, for texts that are about something else.
    static func take(from rest: inout String, strict: Bool = false) -> Set<Int> {
        let options: String.CompareOptions = [.regularExpression, .caseInsensitive]
        let before = strict ? "(?:every|on|each) " : "(?:every|on|each)? ?"
        let day = names.joined(separator: "|")
        // “Monday to Friday”, round the end of the week if need be.
        // “The Friday to Monday trip” is a thing, too.
        let span = "(?:\(day))s? ?(?:to|through|thru|until|till|-|–) ?(?:\(day))s?"
        let spans = strict ? " (?:every|from|on|each) \(span)(?= )| \(span)(?= (?:at|by) | $)" : " (?:(?:every|from|on|each) )?\(span)(?= )"
        if let range = rest.range(of: spans, options: options) {
            let part = rest[range].lowercased()
            let ends = names.indices.compactMap { index in part.range(of: names[index]).map { (index, $0.lowerBound) } }.sorted { $0.1 < $1.1 }.map(\.0)
            guard ends.count == 2 else { return [] }
            rest.removeSubrange(range)
            var days: Set<Int> = [ends[0] + 1], next = ends[0]
            while next != ends[1] { next = (next + 1) % 7; days.insert(next + 1) }
            return days
        }
        // “The daily report” is a thing, “daily at nine” is a plan.
        let daily = strict ? "daily(?= (?:at|by) | $)" : "daily"
        for (pattern, set) in [(before + "weekdays?", Set(2...6)), (before + "weekends?", [1, 7]), ("(?:every ?day|each day|\(daily))", Set(1...7))] {
            guard let range = rest.range(of: " \(pattern)(?= )", options: options) else { continue }
            rest.removeSubrange(range)
            return set
        }
        if let range = rest.range(of: " every (?:morning|afternoon|evening|night)(?= )", options: options) {
            let part = String(rest[range].dropFirst(7)).lowercased()
            rest.replaceSubrange(range, with: part == "night" ? " tonight" : " in the " + part)
            return Set(1...7)
        }
        let plural = strict ? " on" : "(?: on)?"
        guard let range = rest.range(of: " (?:every|each) (?:\(day))s?(?:(?:,| and|, and)? (?:every )?(?:\(day))s?)*(?= )|\(plural) (?:\(day))s(?:(?: and|,) (?:\(day))s)*(?= )", options: options) else { return [] }
        let part = rest[range].lowercased()
        rest.removeSubrange(range)
        // “Every Sunday night”
        if let half = rest.range(of: "^ (?:morning|afternoon|evening|night)(?= )", options: options, range: range.lowerBound..<rest.endIndex) {
            let word = rest[half].dropFirst().lowercased()
            rest.replaceSubrange(half, with: word == "night" ? " tonight" : " in the " + word)
        }
        return Set(names.indices.filter { part.contains(names[$0]) }.map { $0 + 1 })
    }
}
