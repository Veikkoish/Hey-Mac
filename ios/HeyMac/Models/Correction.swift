import Foundation

/// “Undo that” and “no, fifteen minutes”. Only ever about the latest change.
nonisolated enum Correction: Equatable {
    case undo
    /// “That's wrong.” About the latest change if there is one, else about the answer.
    case wrong
    /// What it should have been. `isExplicit` when the words can only mean a correction.
    case replace(String, isExplicit: Bool)

    init?(_ text: String) {
        let words = text.lowercased().replacingOccurrences(of: "’", with: "'").trimmingCharacters(in: .punctuationCharacters.union(.whitespacesAndNewlines))
        func rest(_ pattern: String) -> String? {
            guard let range = words.range(of: "^(?:\(pattern))[, ]+", options: .regularExpression), range.upperBound < words.endIndex else { return nil }
            return String(words[range.upperBound...])
        }
        if words.range(of: "^(?:no,? |oops,? |wait,? )?(?:please )?undo(?: (?:that|it|this))?$", options: .regularExpression) != nil {
            self = .undo
        } else if words.range(of: "^(?:no,? |oops,? |wait,? )?(?:please )?(?:take (?:that|it) back|scratch that|cancel that|that was wrong|that's wrong)$", options: .regularExpression) != nil {
            self = .wrong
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
    enum Kind { case timer(String), alarm(WakeAlarm), list(String), other }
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
        case .alarm(let alarm):
            // The day and the half of the day stay unless the new words name them.
            var day = alarm.days.isEmpty ? "" : alarm.spokenDays + " "
            let calendar = Calendar.current
            if alarm.days.isEmpty, !calendar.isDateInToday(alarm.next) {
                day = calendar.isDateInTomorrow(alarm.next) ? "tomorrow " : SpokenDays.names[calendar.component(.weekday, from: alarm.next) - 1] + " "
            }
            // “Friday at eight” brings its own day.
            if SpokenDays.names.contains(where: words.contains) || words.contains("week") || words.contains("every") { day = "" }
            let time = words.hasPrefix("at ") ? words : "at " + words
            let isEvening = alarm.hour >= 13 && words.range(of: "\\b[ap]\\.?m\\b|morning|noon|evening|night", options: .regularExpression) == nil
            let tries = (day.isEmpty && isEvening ? ["wake me \(words) pm", "wake me on \(words) pm"] : []) + (day.isEmpty && alarm.next > Date() && words.contains("day") ? ["wake me \(words)", "wake me on \(words)"] : []) + (alarm.hour >= 13 ? ["wake me \(day)\(time) pm"] : []) + ["wake me \(day)\(time)", "wake me \(time)", "wake me \(words)"]
            return tries.first { if case .set? = AlarmCommand($0) { true } else { false } }
        case .list(let name): return isExplicit && SpokenTime.number(words) == nil && !["thanks", "thank you", "stop", "no", "yes"].contains(words) ? "add \(words) to my \(name) list" : nil
        case .other: return nil
        }
    }
}
