import Foundation

/// Everyday requests that need no brain. Whole sentences only, so anything
/// unusual still goes to Claude, which can call the same abilities.
nonisolated enum AbilityCommand: Equatable, Sendable {
    case time, date
    case weather(place: String?, tomorrow: Bool)
    case events(tomorrow: Bool), nextEvent, reminders
    /// `every`: weekdays it repeats on, 1 is Sunday.
    case remind(String, Date?, every: Set<Int> = [])
    case listAdd(String, [String]), listRead(String), listRemove(String, [String]), listClear(String)
    case remember(String), recall, forget(String)
    case brief
    case shortcut(String)

    /// Answers with what the calendar or reminders say.
    var readsAgenda: Bool { switch self { case .events, .nextEvent, .reminders, .brief: true; default: false } }

    init?(_ text: String, now: Date = Date()) {
        let plain = text.trimmingCharacters(in: .punctuationCharacters.union(.whitespacesAndNewlines))
            .replacingOccurrences(of: "’", with: "'")
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"(?i)^(?:(?:please|can you|could you|would you|will you) )+"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"(?i),? please$"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"(?i)\bto do(?=(?:'s)? list\b)"#, with: "to-do", options: .regularExpression)
        func match(_ pattern: String) -> [String]? {
            guard let regex = try? NSRegularExpression(pattern: "^(?:" + pattern + ")$", options: .caseInsensitive),
                  let m = regex.firstMatch(in: plain, range: NSRange(plain.startIndex..., in: plain)) else { return nil }
            return (1..<max(1, m.numberOfRanges)).map { Range(m.range(at: $0), in: plain).map { String(plain[$0]) } ?? "" }
        }
        let what = "what(?:'s| is| are)", list = #"(?:my |the |our )?(?:(.+?) )?list"#
        let question = "(?:what|when|where|who|whose|which|why|how|if|whether|again|of)\\b"
        let name = Self.listName

        if match("what time is it|\(what) the time|tell me the time") != nil { self = .time }
        else if match("what day is it|\(what) (?:the date|today's date|the day)(?: today)?|what day is it today") != nil { self = .date }
        else if match("(?:good morning|good afternoon|good evening|(?:give me )?(?:my |the |a )?(?:morning |daily |evening )?briefing|brief me|(?:what does|how does) my day look(?: like)?|\(what) my day(?: look)? like)(?:,? hey mac)?") != nil { self = .brief }
        else if let p = match("(?:\(what)|how's|how is) the (?:weather|forecast)(?: like)?(?: (today|tomorrow))?(?: (?:in|for) (?!today|tomorrow)(.+?))?(?: (today|tomorrow)(?: (?:morning|afternoon|evening))?)?(?: right now| now| currently| outside)?") {
            // Only today and tomorrow. The rest of the week is a question for a brain.
            guard p[1].range(of: #"(?i)\b(?:on|this|next|weekend|week|month|morning|afternoon|evening|tonight|\w+day|january|february|march|april|may|june|july|august|september|october|november|december)\b"#, options: .regularExpression) == nil else { return nil }
            self = .weather(place: p[1].isEmpty ? nil : p[1], tomorrow: (p[0] + p[2]).lowercased() == "tomorrow")
        } else if let p = match("(?:do i need|should i (?:take|bring)) (?:an umbrella|a jacket|a coat)(?: (today|tomorrow))?|(?:will|is) it (?:going to )?(?:rain|raining|snow|snowing)(?: (today|tomorrow))?") {
            self = .weather(place: nil, tomorrow: (p[0] + p[1]).lowercased() == "tomorrow")
        } else if let p = match("(?:\(what) (?:on|in) my (?:calendar|schedule|agenda)|\(what) my (?:schedule|agenda)|(?:do i have|have i got) any(?:thing| meetings| events| appointments)(?: on)?)(?: (?:for )?(today|tomorrow))?") {
            self = .events(tomorrow: p[0].lowercased() == "tomorrow")
        } else if match("(?:when is|when's|what is|what's) my next (?:meeting|event|appointment)") != nil { self = .nextEvent }
        else if match("(?:\(what)|show|list|read|check|do i have any) (?:my |on my )?(?:open )?reminders?(?: (?:for )?today)?") != nil { self = .reminders }
        else if let p = match("(?:remind me|set a reminder|add a reminder|create a reminder) (?!\(question))(.+)") {
            var rest = " " + p[0] + " "
            let days = SpokenDays.take(from: &rest, strict: true)
            // “Every other week” or “every month” takes a brain.
            guard rest.range(of: #"(?i)\b(?:every|each|weekly|monthly|yearly)\b"#, options: .regularExpression) == nil,
                  days.isEmpty || rest.range(of: #"(?i)\bin .+ (?:min|minute|hour|day|week)s?\b|\b(?:except|starting|until|half|twice|but not)\b|\b(?:to|through) $"#, options: .regularExpression) == nil else { return nil }
            // A bare “nine” that repeats is nine in the morning and “five” is in the afternoon, whenever it is said.
            let start = days.isEmpty ? now : Calendar.current.date(bySettingHour: 6, minute: 59, second: 0, of: now) ?? now
            guard let (what, when) = SpokenTime.split(rest.trimmingCharacters(in: .whitespaces), now: start) else { return nil }
            guard !days.isEmpty else { self = .remind(what, when); return }
            // Without a time, nine in the morning. The question on screen says so.
            let time = when.map { Calendar.current.dateComponents([.hour, .minute], from: $0) }
            self = .remind(what, WakeAlarm.next(time?.hour ?? 9, time?.minute ?? 0, days, after: now), every: days)
        } else if let p = match("(?:add|put) (.+) (?:to|on) " + list) {
            // “Add ten minutes to the pasta list” is somebody else's problem.
            self = .listAdd(name(p[1]), Self.items(p[0]))
        } else if let p = match("(?:remove|delete|take|cross|tick|check) (?:everything|it all) (?:from|off of|off) " + list) { self = .listClear(name(p[0])) }
        else if let p = match("(?:remove|delete|take|(?:cross|tick|check)(?: off)?) (.+?) (?:from|off of|off) " + list) { self = .listRemove(name(p[1]), Self.items(p[0])) }
        else if let p = match("(?:\(what) (?:on|in)|read(?: me)?|show(?: me)?|check) " + list) { self = .listRead(name(p[0])) }
        else if let p = match("(?:clear|empty|delete) " + list) { self = .listClear(name(p[0])) }
        else if match("what do you (?:remember|know)(?: about me)?|what have you remembered") != nil { self = .recall }
        else if let p = match("remember(?: that)? (?!\(question)|the time|to |this$|that$|it$)(.+)") { self = .remember(p[0]) }
        else if let p = match("forget (?:that |about )?(?!\(question)|it$|that$|this$|all |about it$|my desk)(.+)") { self = .forget(p[0]) }
        else if let p = match("(?:run|start|do) (?:the |my )?shortcut (.+)") ?? match("(?:run|start) (?:the |my )?(.+) shortcut") { self = .shortcut(p[0]) }
        else { return nil }
    }

    static func listName(_ raw: String) -> String {
        let name = raw.lowercased().trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: "^(?:my|the|our) ", with: "", options: .regularExpression).replacingOccurrences(of: " ?list$", with: "", options: .regularExpression)
        return ["", "to do", "todo", "to-do"].contains(name) ? "to-do" : name
    }

    /// “milk, eggs and dark bread” → three things. “Mac and cheese” is a loss we accept.
    static func items(_ text: String) -> [String] {
        text.replacingOccurrences(of: #"(?i),? and "#, with: ",", options: .regularExpression).split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: #"(?i)^(?:some|a|an|the) "#, with: "", options: .regularExpression) }
            .filter { !$0.isEmpty }
    }
}
