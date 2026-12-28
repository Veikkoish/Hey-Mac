import Foundation

/// “on weekdays”, “every Monday and Friday”, “every morning”.
nonisolated enum SpokenDays {
    static let names = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]

    /// Cuts the days out of a text with a space at both ends. Empty if it names none that repeat.
    /// `strict` wants “every” or “on” in front, for texts that are about something else.
    static func take(from rest: inout String, strict: Bool = false) -> Set<Int> {
        let options: String.CompareOptions = [.regularExpression, .caseInsensitive]
        let before = strict ? "(?:every|on|each) " : "(?:every|on|each)? ?"
        for (pattern, set) in [(before + "weekdays?", Set(2...6)), (before + "weekends?", [1, 7]), ("(?:every ?day|each day|daily)", Set(1...7))] {
            guard let range = rest.range(of: " \(pattern)(?= )", options: options) else { continue }
            rest.replaceSubrange(range, with: "")
            return set
        }
        if let range = rest.range(of: " every (?:morning|afternoon|evening)(?= )", options: options) {
            rest.replaceSubrange(range, with: rest[range].replacingOccurrences(of: "every", with: "in the", options: .caseInsensitive))
            return Set(1...7)
        }
        let day = names.joined(separator: "|")
        guard let range = rest.range(of: " (?:every|each) (?:\(day))s?(?:(?:,| and|, and)? (?:every )?(?:\(day))s?)*(?= )|(?: on)? (?:\(day))s(?:(?: and|,) (?:\(day))s)*(?= )", options: options) else { return [] }
        let part = rest[range].lowercased()
        rest.removeSubrange(range)
        return Set(names.indices.filter { part.contains(names[$0]) }.map { $0 + 1 })
    }
}
