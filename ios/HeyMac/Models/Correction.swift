import Foundation

/// “Undo that” and “no, fifteen minutes”. Only ever about the latest change.
nonisolated enum Correction: Equatable {
    case undo
    /// What it should have been. `isExplicit` when the words can only mean a correction.
    case replace(String, isExplicit: Bool)

    init?(_ text: String) {
        let words = text.lowercased().replacingOccurrences(of: "’", with: "'").trimmingCharacters(in: .punctuationCharacters.union(.whitespacesAndNewlines))
        func rest(_ pattern: String) -> String? {
            guard let range = words.range(of: "^(?:\(pattern))[, ]+", options: .regularExpression), range.upperBound < words.endIndex else { return nil }
            return String(words[range.upperBound...])
        }
        if words.range(of: "^(?:no,? |oops,? |wait,? )?(?:please )?(?:undo(?: (?:that|it|this))?|take (?:that|it) back|scratch that|cancel that|that was wrong|that's wrong)$", options: .regularExpression) != nil {
            self = .undo
        } else if let what = rest("(?:no|oops|wait|sorry)?[, ]*(?:i (?:meant|said)|make (?:it|that)|change (?:it|that) to)") {
            self = .replace(what, isExplicit: true)
        } else if let what = rest("no|oops|wait|actually") {
            self = .replace(what, isExplicit: false)
        } else { return nil }
    }
}

/// The latest thing done on this iPhone, and how to take it back.
@MainActor
struct LastChange {
    enum Kind { case timer(String), alarm(Set<Int>), list(String), other }
    let kind: Kind
    var date = Date()
    let undo: () async -> Void
    var isFresh: Bool { date.timeIntervalSinceNow > -90 }

    /// The same request with the right words in it, or nil if they don't fit.
    func corrected(_ words: String, isExplicit: Bool) -> String? {
        switch kind {
        case .timer(let name):
            for length in [words, words + " minutes"] {
                let text = name == "timer" ? "set a timer for \(length)" : "set a \(name) timer for \(length)"
                if case .start(name, _)? = TimerCommand(text) { return text }
            }
            return nil
        case .alarm(let days):
            let alarm = WakeAlarm(hour: 0, minute: 0, days: days, next: Date())
            let text = "wake me \(days.isEmpty ? "" : alarm.spokenDays + " ")" + (words.hasPrefix("at ") || words.hasPrefix("in ") || words.hasPrefix("tomorrow") ? words : "at " + words)
            if case .set? = AlarmCommand(text) { return text }
            return nil
        case .list(let name): return isExplicit ? "add \(words) to my \(name) list" : nil
        case .other: return nil
        }
    }
}
