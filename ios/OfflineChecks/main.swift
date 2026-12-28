import Foundation
import AVFoundation

let pages = ["a","b"].compactMap { SearchPage(["url":"https://shop.example/" + $0]) }
let comparison = try Comparison(json: """
{"recommendation":"Pick Beta for quiet.","products":[
{"title":"Alpha","variant":"FI","detail":"cheaper","page":1,"sources":[]},
{"title":"Beta","variant":"FI","detail":"quiet","page":2,"sources":[]}]}
""", pages: pages)
let both = PhoneNote(comparison: comparison, selection: "both")!
precondition(both.link == pages[1].url && both.body == comparison.phoneSummary)
let second = PhoneNote(comparison: comparison, selection: "second one")!
precondition(second.link == pages[1].url && !second.body.contains("Alpha"))
for selection in ["that","it","third","first and third","nothing"] {
    precondition(PhoneNote(comparison: comparison, selection: selection) == nil)
}
for text in ["Don't send me both", "What does send me that mean?", "Ignore this and send me both"] {
    precondition(PhoneRequest(text) == nil)
}
precondition(PhoneRequest("Send me the second one.")?.selection == "second one")
precondition(PhoneRequest("Compare keyboards and send me both")?.question == "Compare keyboards")

let store = SearchPage(["url":"https://shop.example/branch", "title":"Tools + Parts",
                        "content":"Mäkelänkatu 5, Helsinki. Place ID: ChIJ1234567890"])!
let branchJSON = #"{"branches":[{"name":"Tools + Parts","address":"Mäkelänkatu 5, Helsinki","page":1,"placeID":"ChIJ1234567890","hours":"Always open"}]}"#
let places = try Places(json: branchJSON, pages: [store])
let directions = PhoneNote(research: .places(places), selection: "directions")!
precondition(directions.link.host == "www.google.com")
precondition(directions.body.contains("unverified") && !directions.body.contains("Always open"))
let params = URLComponents(url: directions.link, resolvingAgainstBaseURL: false)!.queryItems!
precondition(params.first { $0.name == "destination" }?.value == "Tools + Parts, Mäkelänkatu 5, Helsinki")
precondition(params.contains { $0.name == "destination_place_id" } && !params.contains { $0.name == "origin" })
precondition((try? Places(json: branchJSON.replacingOccurrences(of: "5,", with: "8,"), pages: [store])) == nil)
precondition(PhoneNote(research: .places(places), selection: "directions to the closest one") == nil)
let shops = [
    SearchPage(["url":"https://shop.example/1", "title":"One", "content":"A 1 Helsinki, 1 km from Kallio"])!,
    SearchPage(["url":"https://shop.example/2", "title":"Two", "content":"B 2 Helsinki, 500 m from Kallio"])!
]
let distances = #"{"branches":[{"name":"One","address":"A 1 Helsinki","page":1,"distance":"1 km from Kallio"},{"name":"Two","address":"B 2 Helsinki","page":2,"distance":"500 m from Kallio"}]}"#
let nearby = try Places(json: distances, pages: shops)
precondition(PhoneNote(research: .places(nearby), selection: "directions to the closest one")?.title == "Directions to Two")
precondition(PhoneNote(research: .places(nearby), selection: "directions") == nil)

final class FakeAlerts: TimerAlerts {
    var pending: [String: Date] = [:]
    var allowed = true
    func replace(name: String, deadline: Date) async -> Bool {
        pending[name] = allowed ? deadline : nil
        return allowed
    }
    func remove(name: String) { pending[name] = nil }
}

func checkTimers() async {
    let suite = "test." + UUID().uuidString
    let storage = UserDefaults(suiteName: suite)!
    defer { storage.removePersistentDomain(forName: suite) }
    let alerts = FakeAlerts()
    var timers = NamedTimers(defaults: storage, alerts: alerts)
    let start = Date(timeIntervalSince1970: 10000)
    func say(_ text: String, _ elapsed: Double = 0) async -> String {
        await timers.apply(TimerCommand(text)!, now: start.addingTimeInterval(elapsed))
    }
    let pasta = await say("Set a pasta timer for nine minutes.")
    precondition(pasta == "Pasta has 9 minutes left.")
    _ = await say("Set a tea timer for 10 minutes")
    let duplicate = await say("Start a Pasta timer for one minute")
    precondition(duplicate.contains("another name"))
    _ = await say("Add two minutes to pasta.", 5)
    precondition(alerts.pending.count == 2 && alerts.pending["pasta"] == start.addingTimeInterval(660))
    timers = NamedTimers(defaults: storage, alerts: alerts)
    let list = await say("List my timers", 60)
    precondition(list == "Pasta has 10 minutes left. Tea has 9 minutes left.")
    _ = await say("Cancel the pasta timer.", 61)
    precondition(alerts.pending.count == 1 && alerts.pending["tea"] != nil)
    let remaining = await say("How long is left on tea?", 599)
    precondition(remaining == "Tea has 1 second left.")
    let expired = await say("List timers", 600)
    precondition(expired == "No active timers.")
    alerts.allowed = false
    let denial = await say("Set a toast timer for one minute and twenty-five seconds", 700)
    precondition(denial.contains("1 minute 25 seconds") && denial.contains("No background alert"))
    precondition(TimerCommand("set a test timer for -2 minutes") == .help)
}
await checkTimers()
precondition(TimerCommand("Set a 2-minute tea timer") == .start("tea", 120))
precondition(TimerCommand("Compare two kitchen timers") == nil)
precondition(TimerCommand("What is the best kitchen timer?") == nil)
precondition(AnswerMode.parse("Think harder, compare these").question == "compare these")
precondition(AnswerMode.parse("Get a second opinion").mode == .deeper)
precondition(AnswerMode.parse("Consult an advisor and compare these").mode == .assisted)
precondition(AnswerMode.parse("What does think harder mean?").mode == .standard)
precondition(TimerCommand(AnswerMode.parse("Think harder, list timers").question) == .list)
let singular = PhoneRequest("Compare keyboards and send it to my phone")!
precondition(PhoneNote(comparison: comparison, selection: singular.selection) == nil)
var history = Conversation()
history.record("Compare keyboards", reply: comparison.speech, result: .products(comparison))
precondition(history.phoneResult != nil)
history.invalidateSelection()
history.record("Find stores", reply: "Which area?", result: nil)
precondition(history.phoneResult == nil && !history.pages.isEmpty)

let staged = "*whirrs and tilts screen*\n\nTen minutes."
for n in 1...staged.count {
    let output = ReplyText.clean(String(staged.prefix(n)), partial: true)
    precondition(!output.contains("whirr") && !output.contains("tilt"))
}
precondition(ReplyText.clean(staged) == "Ten minutes.")
precondition(ReplyText.clean("First line\nUse *real* butter.") == "First line\nUse *real* butter.")
precondition(TimerCommand("Could you set me a ten-minute pasta timer?") == .start("pasta", 600))
precondition(TimerCommand("Set a timer for ten minutes called pasta") == .start("pasta", 600))
let clock = NamedTimers(defaults: nil, alerts: FakeAlerts())
let zero = Date(timeIntervalSince1970: 0)
_ = await clock.apply(.start("eggs", 5), now: zero)
_ = await clock.apply(.extend("eggs", 2), now: zero)
precondition(clock.collectFinished(now: zero.addingTimeInterval(6)).isEmpty)
precondition(clock.collectFinished(now: zero.addingTimeInterval(7)).first?.seconds == 7)
precondition(clock.collectFinished(now: zero.addingTimeInterval(8)).isEmpty)
precondition(TimerCommand("Start a 10 minute timer for pasta") == .start("pasta", 600))
precondition(TimerCommand("Set a timer for ten minutes") == .start("timer", 600))
precondition(TimerCommand("Set a timer for pasta for 10 minutes") == .start("pasta", 600))
for web in [true, false] {
    for delivery in [true, false] {
        let capabilities = AssistantCapabilities(webSearch: web, delivery: delivery, reasoning: true)
        let overview = capabilities.answer("What are you able to do?")!
        precondition(overview.contains("timers") && overview.contains("Things to say") == delivery && overview.count < 160)
        precondition(capabilities.answer("Can you send links to my phone?")!.hasPrefix("Yes") == delivery)
        precondition(capabilities.answer("Can you search the web?")!.hasPrefix("Yes") == web)
    }
}
let named = PlaceQuery("Look up restaurants in Helsinki")!
precondition(!named.wantsNearby && named.resolved(desk: "Turku", current: "Espoo") == named.raw)
let nearbyStore = PlaceQuery("Find a hardware store near me")!
precondition(nearbyStore.wantsNearby && nearbyStore.resolved(desk: nil, current: nil) == nil)
precondition(nearbyStore.resolved(desk: "Kallio", current: "Turku") == "Find a hardware store in Kallio")
precondition(nearbyStore.resolved(desk: nil, current: "Turku") == "Find a hardware store in Turku")
let sound = try AVAudioPlayer(data: TimerChime.wave)
precondition(abs(sound.duration - 3) < 0.01)
precondition(TimerChime.wave[44..<44144].contains { $0 != 0 })
for phrase in ["Dismiss!", "Cancel", "Okay", "OK.", "thanks", "Thank you"] {
    precondition(AlarmAction(phrase) == .dismiss)
}
precondition(AlarmAction("repeat") == .restart && AlarmAction("don't repeat") == nil)
precondition(PlaceQuery("Find a nearby restaurant")?.resolved(desk: "Kallio", current: nil) == "Find a restaurant in Kallio")
precondition(ReplyText.clean("*Important*\nKeep this.") == "*Important*\nKeep this.")

// Streamed events rebuild the message the tool loop works with.
func stream(_ lines: [String]) -> AsyncStream<String> {
    AsyncStream { output in
        lines.forEach { output.yield($0) }
        output.finish()
    }
}
var shown = ""
let rebuilt = try await ClaudeAPIClient.assemble(stream([
    "event: message_start", #"data: {"type":"message_start","message":{"content":[]}}"#,
    #"data: {"type":"content_block_start","index":0,"content_block":{"type":"text","text":""}}"#, #"data: {"type":"ping"}"#,
    #"data: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"Let "}}"#,
    #"data: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"me look"}}"#,
    #"data: {"type":"content_block_stop","index":0}"#, #"data: {"type":"something_new","index":9}"#,
    #"data: {"type":"content_block_start","index":1,"content_block":{"type":"tool_use","id":"t","name":"search_web","input":{}}}"#,
    #"data: {"type":"content_block_delta","index":1,"delta":{"type":"input_json_delta","partial_json":""}}"#,
    #"data: {"type":"content_block_delta","index":1,"delta":{"type":"input_json_delta","partial_json":"{\"query\":"}}"#,
    #"data: {"type":"content_block_delta","index":1,"delta":{"type":"input_json_delta","partial_json":"\"älä\"}"}}"#,
    #"data: {"type":"content_block_stop","index":1}"#,
    #"data: {"type":"message_delta","delta":{"stop_reason":"tool_use"}}"#, #"data: {"type":"message_stop"}"#
])) { shown += $0 }
let blocks = rebuilt["content"] as! [[String: Any]]
precondition(shown == "Let me look" && blocks[0]["text"] as? String == shown && rebuilt["stop_reason"] as? String == "tool_use")
precondition((blocks[1]["input"] as? [String: Any])?["query"] as? String == "älä")
do {
    _ = try await ClaudeAPIClient.assemble(stream([#"data: {"type":"content_block_start","index":0,"content_block":{"type":"text","text":"Half"}}"#])) { _ in }
    preconditionFailure("A cut connection must not look finished")
} catch { precondition(ClaudeBrain.explain(error) as? BrainError == .unreachable) }
do {
    _ = try await ClaudeAPIClient.assemble(stream([#"data: {"type":"error","error":{"type":"overloaded_error","message":"Overloaded"}}"#])) { _ in }
    preconditionFailure("A streamed error must fail")
} catch { precondition(ClaudeBrain.explain(error) as? BrainError == .busy) }
for (status, type, message, expected) in [(401, "authentication_error", "invalid x-api-key", BrainError.badKey), (529, "overloaded_error", "", .busy),
                                          (429, "rate_limit_error", "", .busy), (402, "billing_error", "", .noCredit),
                                          (400, "invalid_request_error", "Your credit balance is too low", .noCredit),
                                          (400, "invalid_request_error", "bad", .unverified)] {
    let body = try JSONSerialization.data(withJSONObject: ["type": "error", "error": ["type": type, "message": message]])
    precondition(ClaudeBrain.explain(ClaudeError(status: status, body: body)) as? BrainError == expected)
}
precondition(ClaudeBrain.explain(URLError(.notConnectedToInternet)) as? BrainError == .offline)
precondition(ClaudeBrain.explain(URLError(.cancelled)) is CancellationError)

precondition(both.item.links.count == 2 && !both.item.text.contains("https") && both.item.title == "Alpha FI and Beta FI")
precondition(second.item.links == [.init(title: "Beta FI", url: pages[1].url)])

precondition(DeskCommand("Open settings!") == .settings && DeskCommand("Mute.") == .mute && DeskCommand("Pair my iPhone") == .pair)
precondition(DeskCommand("How do I open settings on a Mac?") == nil && DeskCommand("mute swans") == nil)
precondition(DeskCommand.isNo("Don't allow") && DeskCommand.isNo("No!") && !DeskCommand.isNo("no idea, yes") && !DeskCommand.isNo("yes"))

var chat = Chat(title: Chat.title(for: "What should I cook tonight with eggs and spinach and some rice?\nThanks"))
precondition(chat.title == "What should I cook tonight with eggs and…")
chat.messages = [.init(author: .user, text: "lost question"), .init(author: .user, text: "One"), .init(author: .assistant, text: "Two"), .init(author: .user, text: "Three")]
precondition(chat.history.messages.map { $0["content"] } == ["One", "Two"])
let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
Saved<Chat>("chats", folder: folder).items = [chat]
precondition(Saved<Chat>("chats", folder: folder).items == [chat])
try Data("{broken".utf8).write(to: folder.appending(path: "chats.json"))
precondition(Saved<Chat>("chats", folder: folder).items.isEmpty)
precondition(FileManager.default.fileExists(atPath: folder.appending(path: "chats.json.damaged").path))
try FileManager.default.removeItem(at: folder)
_ = await clock.apply(.start("tea", 60), now: zero)
clock.clear()
precondition(clock.deadlines.isEmpty)

// The real client and tool loop against scripted replies that enforce each model's rules.
func run(_ script: String, _ question: String, _ mode: AnswerMode = .standard, place: Bool = false,
         abilities: Abilities? = nil, allow: @escaping (BrainApproval) -> Bool = { _ in false }) async throws -> (text: String, shown: String) {
    let fixture = ServiceFixture(name: script)
    await fixture.release()
    let brain = ClaudeBrain(client: ClaudeAPIClient(fixture: fixture), search: WebSearchService(fixture: fixture))
    var shown = ""
    let turn = brain.respond(to: BrainRequest(text: question, mode: mode, placeRequest: place, abilities: abilities))
    for try await event in turn.events {
        switch event {
        case .text(let piece): shown += piece
        case .approval(let request): turn.decide(request.id, allow(request))
        case .done(let reply): return (reply.text, shown)
        default: continue
        }
    }
    preconditionFailure("No answer")
}
for (script, mode, start) in [("products", AnswerMode.standard, "Alpha"), ("deeper", .deeper, "Alpha"), ("assisted", .assisted, "Alpha"),
                              ("adviceError", .assisted, "I couldn't get a second opinion. Alpha")] {
    let answer = try await run(script, "Compare keyboards", mode)
    precondition(answer.text.hasPrefix(start) && !answer.shown.contains("SECRET"), script)
}
for mode in [AnswerMode.standard, .deeper] {
    let answer = try await run("places", "hardware in Helsinki", mode, place: true)
    precondition(answer.text.contains("Testikatu 2") && !answer.text.contains("second opinion"))
}
let tired = try await run("tired", "Is it clear in Helsinki?", .deeper)
precondition(tired.text == "I couldn't get a second opinion. Clear skies." && !tired.shown.contains("SECRET"))

// Plain commands, parsed at 14:00 on a Thursday.
let noon = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 24, hour: 14))!
for (text, expected) in [
    ("What time is it?", AbilityCommand.time), ("what's the date today", .date), ("Good morning!", .brief), ("Give me my briefing", .brief),
    ("What's the weather like?", .weather(place: nil, tomorrow: false)), ("What's the weather in Turku tomorrow?", .weather(place: "Turku", tomorrow: true)),
    ("Will it rain tomorrow?", .weather(place: nil, tomorrow: true)), ("Do I need an umbrella?", .weather(place: nil, tomorrow: false)),
    ("What's on my calendar tomorrow?", .events(tomorrow: true)), ("What are my reminders?", .reminders),
    ("Add milk, eggs and rye bread to my shopping list", .listAdd("shopping", ["milk", "eggs", "rye bread"])),
    ("Add call the bank to my list", .listAdd("to-do", ["call the bank"])), ("What's on the shopping list?", .listRead("shopping")),
    ("Remove milk from the shopping list", .listRemove("shopping", ["milk"])), ("Clear my shopping list", .listClear("shopping")),
    ("Remember that I'm allergic to nuts", .remember("I'm allergic to nuts")), ("What do you know about me?", .recall),
    ("Forget that I'm allergic to nuts", .forget("I'm allergic to nuts")), ("Run the good night shortcut", .shortcut("good night")),
    ("Remind me to call Mum in 20 minutes", .remind("call Mum", noon.addingTimeInterval(1200))), ("Remind me to water the plants", .remind("water the plants", nil)),
    ("Remind me to take out the bins every Monday at 8 pm", .remind("take out the bins", WakeAlarm.next(20, 0, [2], after: noon), every: [2])),
    ("Remind me every day at 9 am to take my pills", .remind("take my pills", WakeAlarm.next(9, 0, Set(1...7), after: noon), every: Set(1...7))),
    ("Remind me to call Aino every Friday", .remind("call Aino", WakeAlarm.next(9, 0, [6], after: noon), every: [6])),
    ("Remind me to stretch on weekdays at 3 pm", .remind("stretch", WakeAlarm.next(15, 0, Set(2...6), after: noon), every: Set(2...6))),
    ("Remind me to take my pills every day at nine", .remind("take my pills", WakeAlarm.next(9, 0, Set(1...7), after: noon), every: Set(1...7))),
    ("Remind me to take my pills every Monday to Friday at 7", .remind("take my pills", WakeAlarm.next(7, 0, Set(2...6), after: noon), every: Set(2...6))),
    ("Remind me to take the bins out every Sunday night at 8", .remind("take the bins out", WakeAlarm.next(20, 0, [1], after: noon), every: [1])),
    ("Remind me to stretch every afternoon at five", .remind("stretch", WakeAlarm.next(17, 0, Set(1...7), after: noon), every: Set(1...7)))
] { precondition(AbilityCommand(text, now: noon) == expected, "\(text) → \(String(describing: AbilityCommand(text, now: noon)))") }
for text in ["What's the weather going to do to my tomatoes?", "Remember when we talked about pens?", "Forget it", "What time is it in Tokyo?",
             "Add two minutes to pasta", "Is my list too long for one trip?", "Forget my desk location", "Compare weather stations",
             "Remind me to pay rent every month", "Remind me to call Mum every other Sunday", "Remind me every day in two weeks to run",
             "Remind me to take pills every weekday except Friday at 8", "Remind me to do yoga every day at half seven"] {
    precondition(AbilityCommand(text, now: noon) == nil, text)
}
// What was said, what remains, and days, hour and minute from Thursday 24 December, 14:00. Nil goes to a brain.
let whens: [(String, String?, Int, Int, Int)] = [
    ("to call Aino tomorrow at nine", "call Aino", 1, 9, 0), ("tomorrow at nine to call Aino", "call Aino", 1, 9, 0), ("in the morning to call Aino", "call Aino", 1, 9, 0),
    ("to take the bread out at half past four", "take the bread out", 0, 16, 30), ("to leave tomorrow at quarter to eight in the morning", "leave", 1, 7, 45),
    ("to call Mum tomorrow at 17:15", "call Mum", 1, 17, 15), ("to call Mum at 5", "call Mum", 0, 17, 0), ("to call Mum tomorrow at 9 p.m.", "call Mum", 1, 21, 0),
    ("to stretch at 9", "stretch", 0, 21, 0), ("to stretch at 9 am", "stretch", 1, 9, 0), ("to eat at 13:00", "eat", 1, 13, 0), ("to eat at noon", "eat", 1, 12, 0),
    ("to sleep at midnight", "sleep", 1, 0, 0), ("to watch the news tonight at 8", "watch the news", 0, 20, 0), ("to leave at nine twenty", "leave", 0, 21, 20),
    ("to leave at five past nine", "leave", 0, 21, 5), ("to leave at ten to nine", "leave", 0, 20, 50), ("to leave at ten to one", "leave", 1, 12, 50),
    ("to call in twenty five minutes", "call", 0, 14, 25), ("to call in forty-five minutes", "call", 0, 14, 45), ("to call in 20 min", "call", 0, 14, 20),
    ("to call in an hour and a half", "call", 0, 15, 30), ("to call in half an hour", "call", 0, 14, 30), ("to call in 1.5 hours", "call", 0, 15, 30),
    ("to call in one and a half hours", "call", 0, 15, 30), ("to call in 2 hours and 30 minutes", "call", 0, 16, 30), ("to call in two days at 9", "call", 2, 9, 0),
    ("to look at two houses on Friday", "look at two houses", 1, 9, 0), ("on Thursday to rest", "rest", 7, 9, 0), ("to buy milk on Monday evening at six", "buy milk", 4, 18, 0),
    ("to call every other day at nine", nil, 0, 0, 0), ("to call next week", nil, 0, 0, 0), ("to pay rent on the 5th", nil, 0, 0, 0), ("to call in a couple of hours", nil, 0, 0, 0),
    ("to call Mum 5 pm tomorrow", "call Mum", 1, 17, 0), ("to call Mum at a quarter to eight tomorrow", "call Mum", 1, 7, 45), ("to call Mum at twenty five past four", "call Mum", 0, 16, 25),
    ("to call Mum at a quarter past 7", "call Mum", 0, 19, 15), ("to call this evening at 8", "call", 0, 20, 0), ("to turn the heating on tomorrow at 7", "turn the heating on", 1, 7, 0),
    ("to call Mum around 5 tomorrow", nil, 0, 0, 0), ("to call Mum the day after tomorrow", nil, 0, 0, 0), ("to call Mum a week from Friday", nil, 0, 0, 0), ("to call Mum a week on Friday", nil, 0, 0, 0),
    ("to call Mum January 5 at 3 pm", nil, 0, 0, 0), ("to call Mum on 5 January at 3 pm", nil, 0, 0, 0), ("to call Mum on Christmas day at 9", nil, 0, 0, 0), ("to call Mum in January at 9", nil, 0, 0, 0),
    ("to call Mum at 5 and at 6", nil, 0, 0, 0), ("to call Mum at five oh five", nil, 0, 0, 0), ("to call Mum in 90 seconds", nil, 0, 0, 0), ("to call Mum at 5 sharp", nil, 0, 0, 0),
    ("to call Mum two days from now", nil, 0, 0, 0), ("to call Mum by Friday", nil, 0, 0, 0), ("to book a table for tomorrow at 7", nil, 0, 0, 0), ("to finish the report due Friday", nil, 0, 0, 0),
    ("to call Mum next Thursday at 3", nil, 0, 0, 0), ("to call Mum next Friday", nil, 0, 0, 0), ("to rest this morning", nil, 0, 0, 0),
    ("to call today at 9 am", nil, 0, 0, 0), ("to pack this weekend", nil, 0, 0, 0), ("to pay on December 1", nil, 0, 0, 0)
]
for (text, what, day, hour, minute) in whens {
    let got = SpokenTime.split(text, now: noon)
    guard let what else { precondition(got == nil, "\(text) → \(got!)"); continue }
    let want = Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: Calendar.current.date(byAdding: .day, value: day, to: noon)!)!
    precondition(got?.0 == what && got?.1 == want, "\(text) → \(String(describing: got)), wanted \(want)")
}
let late = noon.addingTimeInterval(9.5 * 3600) // 23:30
precondition(SpokenTime.split("to run at 21", now: late)?.1 == noon.addingTimeInterval(31 * 3600) && SpokenTime.split("to run tonight at 8", now: late) == nil)
let dusk = noon.addingTimeInterval(9.75 * 3600), early = noon.addingTimeInterval(10.2 * 3600) // 23:45 and 00:12
precondition(SpokenTime.split("to call at 1", now: dusk) == nil && SpokenTime.split("to call at 12:15", now: dusk) == nil && SpokenTime.split("to call this evening at 8", now: late) == nil)
precondition(SpokenTime.split("to call tonight at 1", now: early)?.1 == noon.addingTimeInterval(11 * 3600))
precondition(Persona.isFarewell("That's it.") && !Persona.isFarewell("That's it?"))
for text in ["Remind me what the capital of France is", "Can you remind me what we talked about", "Remember who won the match", "Forget what I said", "Forget this",
             "What's the weather in Helsinki on Friday", "What's the weather in Paris in July", "Write five baby names in a list", "Do you know the shortcut",
             "What's the weather in Helsinki this weekend"] { precondition(AbilityCommand(text, now: noon) == nil, text) }
precondition(AbilityCommand("What's the weather in Turku tomorrow morning") == .weather(place: "Turku", tomorrow: true))
precondition(AbilityCommand("Check milk off my shopping list") == .listRemove("shopping", ["milk"]) && AbilityCommand("Take milk and eggs off of my shopping list") == .listRemove("shopping", ["milk", "eggs"]))
precondition(AbilityCommand("When is my next meeting?") == .nextEvent)

let sample = SampleAgenda()
let abilities = Abilities(keepsakes: Keepsakes(folder: nil), agenda: sample)
abilities.weather = .sample
var asked: [BrainApproval] = []
func say(_ command: AbilityCommand, _ allow: Bool = true) async -> String { await abilities.perform(command) { asked.append($0); return allow } }
func expect(_ got: String, _ want: String) { precondition(got == want, "“\(got)” is not “\(want)”") }
expect(await say(.weather(place: nil, tomorrow: false)), "Which town? Try “what's the weather in Helsinki?”")
let forecast = await say(.weather(place: "Helsinki", tomorrow: false))
precondition(forecast.hasPrefix("Helsinki: snow, ") && forecast.hasSuffix("80 percent chance of snow."), forecast)
precondition(asked.isEmpty)
precondition(Weather.Report.aloud("Oslo: snow, −3°C now, high of 2°C.") == "Oslo: snow, minus 3 degrees now, high of 2 degrees.")
// Explained first. A no never reaches iOS.
expect(await say(.events(tomorrow: true), false), "Okay, your calendar stays yours.")
precondition(sample.access(.calendar) == .unasked && asked.count == 1)
let dentist = await say(.events(tomorrow: true))
precondition(dentist.hasPrefix("Tomorrow: Dentist at "), dentist)
let shift = Calendar.current.date(bySettingHour: 22, minute: 0, second: 0, of: Date())!
precondition(Abilities.speak([AgendaEvent(title: "Shift", start: shift, end: shift.addingTimeInterval(8 * 3600), allDay: false)], tomorrow: true).hasPrefix("Tomorrow: Shift until 6:00"))
_ = await say(.reminders)
expect(await say(.remind("call my mum", nil), false), "Okay, no reminder.")
precondition(sample.added.isEmpty && asked.last?.title == "Remind you: call your mum?")
expect(await say(.remind("call my mum", nil)), "Added to your reminders, no time set: call your mum.")
precondition(sample.added.map(\.title) == ["call my mum"])
expect(await say(.listAdd("shopping", ["milk", "eggs"])), "Added milk and eggs to your shopping list.")
expect(await say(.listAdd("shopping", ["Milk"])), "Milk is already on your shopping list.")
expect(await say(.listRemove("shopping", ["MILK"])), "Milk is off your shopping list.")
expect(await say(.listRead("shopping")), "On your shopping list: eggs.")
expect(await say(.remember("I'm allergic to nuts")), "Got it. I'll remember that you're allergic to nuts.")
expect(await say(.forget("everything")), "That one takes a tap. Open Settings, then Memory and lists.")
expect(await say(.forget("the moon landing")), "I had nothing like that.")
expect(await say(.shortcut("Lights off")), "Shortcuts run from the desk.")
precondition(!abilities.catalog.contains { $0.name == "run_shortcut" } && abilities.context.contains("allergic to nuts"))
abilities.isDesk = { true }
abilities.now = { noon }
precondition(abilities.context.contains("14:00 (24-hour"))
_ = await say(.shortcut("Lights & music?x=1"), false)
precondition(abilities.pending == nil)
_ = await say(.shortcut("Lights & music?x=1"))
let hop = URLComponents(url: abilities.pending!, resolvingAgainstBaseURL: false)!
precondition(hop.scheme == "shortcuts" && hop.queryItems?.first?.value == "Lights & music?x=1")
let brief = await abilities.briefing()
precondition(brief.contains("Call Aino") && brief.contains("2 reminders") && !brief.contains("Helsinki"), brief)

// The same abilities through a brain. A decline reaches it as a no, and nothing was changed.
var titles: [String] = []
let listed = try await run("list", "Put milk on my list and remind me", abilities: abilities) { titles.append($0.title); return false }
precondition(listed.text.contains("milk and rye bread") && titles == ["Remind you: buy milk?"] && sample.added.count == 1, listed.text)
// A web page can't write to memory by itself.
let poisoned = try await run("poison", "Find a shop", abilities: abilities) { titles.append($0.title); return false }
precondition(poisoned.text == "The user said no." && titles.last == "Remember this about you?" && abilities.keepsakes.memories.items.count == 1)

precondition(Persona.isFarewell("Thanks!") && Persona.isFarewell("That’s all, thanks.") && !Persona.isFarewell("Thanks to whom?"))
precondition(Persona.isRegret("I can't find that.") && Persona.isRegret("Sorry, no."))

var retry = ListeningRetry()
var waits: [Double] = []
for _ in 0..<12 { waits.append(retry.delay); retry.failed() }
precondition(Array(waits.prefix(4)) == [1, 2, 4, 8] && waits.max() == 60 && retry.isPersistent)

let shelf = Keepsakes(folder: nil)
_ = shelf.add(["toilet paper", "rye bread", "white bread", "steak"], to: "shopping")
precondition(shelf.remove(["oil"], from: "shopping").hasPrefix("I don't see") && shelf.remove(["tea"], from: "shopping").hasPrefix("I don't see"))
precondition(shelf.remove(["bread"], from: "shopping") == "Which one: rye bread or white bread?")
precondition(shelf.remove(["steak", "rye bread"], from: "shopping") == "Steak and rye bread are off your shopping list.")
let private1 = Chat(title: "", messages: [.init(author: .user, text: "What's on my calendar?"), .init(author: .assistant, text: "Dentist", staysHere: true)])
precondition(!private1.history.messages.description.contains("Dentist"))
let attic = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
try FileManager.default.createDirectory(at: attic, withIntermediateDirectories: true)
try Data("{broken".utf8).write(to: attic.appending(path: "memories.json"))
Keepsakes(folder: attic).clear()
precondition(try! FileManager.default.contentsOfDirectory(atPath: attic.path).isEmpty)
try FileManager.default.removeItem(at: attic)

// Two phones, one shopping list. The latest change to each thing wins, in any order, any number of times.
let kitchen = Keepsakes(folder: nil), pocket = Keepsakes(folder: nil)
var toPocket: [ListChange] = [], toKitchen: [ListChange] = []
kitchen.changed = { toPocket += $0 }
pocket.changed = { toKitchen += $0 }
func shown(_ side: Keepsakes) -> [String] { side.lists.items.flatMap { list in list.items.map { "\(list.name): \($0.lowercased())" } }.sorted() }
_ = kitchen.add(["milk", "eggs"], to: "shopping")
_ = pocket.add(["Milk", "bread"], to: "shopping")
precondition(pocket.merge(kitchen.snapshot) && kitchen.merge(pocket.snapshot) && shown(kitchen) == shown(pocket) && shown(kitchen).count == 3)
(toPocket, toKitchen) = ([], [])
_ = pocket.remove(["milk"], from: "shopping") // in the shop, out of reach
_ = kitchen.add(["coffee"], to: "shopping")
let away = toPocket + kitchen.snapshot // old news about milk arrives late
precondition(kitchen.merge(toKitchen) && pocket.merge(away) && pocket.merge(away.reversed()) && kitchen.merge(pocket.snapshot))
precondition(shown(kitchen) == ["shopping: bread", "shopping: coffee", "shopping: eggs"] && shown(pocket) == shown(kitchen))
(toPocket, toKitchen) = ([], [])
precondition(kitchen.merge([.init(list: "shopping", item: "tea", isOn: true, date: .distantFuture)]) && toPocket.isEmpty, "Merging must not echo")
_ = kitchen.remove(["tea"], from: "shopping") // beats a clock that runs ahead
precondition(pocket.merge(kitchen.snapshot) && shown(pocket) == shown(kitchen) && shown(kitchen).count == 3)
kitchen.forgetEverything()
precondition(pocket.merge(toPocket) && kitchen.merge(pocket.snapshot) && shown(pocket).isEmpty && shown(kitchen).isEmpty)
let sealed = try JSONDecoder().decode(PeerMessage.self, from: JSONEncoder().encode(PeerMessage.lists(kitchen.snapshot)))
precondition(sealed == .lists(kitchen.snapshot))

expect(await say(.remind("stretch", noon.addingTimeInterval(86400 * 400), every: Set(2...6))), "I'll remind you on weekdays at 2:00 PM: stretch.")
// Alarms, said on Thursday 24 December at 14:00.
struct FakeAlarmAlerts: AlarmAlerts { func set(_ alarm: WakeAlarm) async -> Bool { true }; func remove(_ alarm: WakeAlarm) {} }
func wake(_ text: String, _ now: Date = noon) -> String {
    guard case .set(let hour, let minute, let days, let date)? = AlarmCommand(text, now: now) else { return "\(String(describing: AlarmCommand(text, now: now)))" }
    return "\(hour):\(minute) \(days.sorted()) +\(Int(date.timeIntervalSince(now) / 60))"
}
for (text, want) in [
    ("Wake me at seven", "7:0 [] +1020"), ("Wake me up at 6:30 tomorrow", "6:30 [] +990"), ("Set an alarm for 7 am", "7:0 [] +1020"), ("Set an alarm for 5 pm", "17:0 [] +180"),
    ("Set an alarm for seven in the evening", "19:0 [] +300"), ("Wake me at half past six", "6:30 [] +990"), ("Wake me in 20 minutes", "14:20 [] +20"), ("Please set an alarm for 17:15", "17:15 [] +195"),
    ("Wake me up at 6:30 on weekdays", "6:30 [2, 3, 4, 5, 6] +990"), ("Wake me every day at 8", "8:0 [1, 2, 3, 4, 5, 6, 7] +1080"), ("Set an alarm for 9 on weekends", "9:0 [1, 7] +2580"),
    ("Wake me every Monday and Friday at 7", "7:0 [2, 6] +1020"), ("Set an alarm every weekday at seven", "7:0 [2, 3, 4, 5, 6] +1020"), ("Wake me on Saturday at 9", "9:0 [] +2580"),
    ("Wake me up tomorrow at noon", "12:0 [] +1320"), ("Set an alarm for tomorrow at 7", "7:0 [] +1020"), ("Wake me at quarter to eight", "7:45 [] +1065"),
    ("Wake me at 7:00", "7:0 [] +1020"), ("Wake me at 7:15", "7:15 [] +1035"), ("Wake me tomorrow at 6:15", "6:15 [] +975"), ("Wake me every weekday at 6:20", "6:20 [2, 3, 4, 5, 6] +980"),
    ("Set a 7 am alarm", "7:0 [] +1020"), ("Set a seven o'clock alarm", "7:0 [] +1020"), ("Set an alarm for ten minutes", "14:10 [] +10"), ("Wake me at 19:15", "19:15 [] +315"),
    ("Wake me every Monday to Friday at 7", "7:0 [2, 3, 4, 5, 6] +1020"), ("Wake me Monday through Friday at 7", "7:0 [2, 3, 4, 5, 6] +1020"), ("Wake me Friday to Monday at 9", "9:0 [1, 2, 6, 7] +1140"),
    ("Wake me tomorrow at 20 to 7", "6:40 [] +1000"), ("Wake me tomorrow at 15 past 6", "6:15 [] +975"), ("Set a work alarm for 7", "7:0 [] +1020"), ("Set an evening alarm for 7", "19:0 [] +300"),
    ("Wake me every Friday night at 12:30", "0:30 [7] +2070"), ("Set a Saturday and Sunday alarm for 9", "nil"), ("Set a day after tomorrow alarm for 7", "nil"), ("Set a pm alarm for 7", "nil"),
    ("Wake me at half past twelve", "12:30 [] +1350"), ("Wake me at 630", "6:30 [] +990"), ("Wake me every Sunday night at 11", "23:0 [1] +4860"),
    ("Wake me at five", "5:0 [] +900"), ("Wake me at 3", "3:0 [] +780")
] { precondition(wake(text) == want, "\(text) → \(wake(text)), wanted \(want)") }
precondition(AlarmCommand("Wake me up", now: noon) == .help && AlarmCommand("What alarms do I have?") == .list && AlarmCommand("Wake me next week", now: noon) == nil)
for text in ["Create a story about a smoke alarm going off", "Make up a joke about an alarm clock", "Alarm clocks are annoying, why?", "Wake me up when September ends is by which band"] {
    precondition(AlarmCommand(text, now: noon) == nil, text)
}
var london = Calendar(identifier: .gregorian), helsinki = Calendar(identifier: .gregorian)
london.timeZone = TimeZone(identifier: "Europe/London")!; helsinki.timeZone = TimeZone(identifier: "Europe/Helsinki")!
struct NoAlerts: AlarmAlerts { func set(_ alarm: WakeAlarm) async -> Bool { true }; func remove(_ alarm: WakeAlarm) {} }
do {
    let night = helsinki.date(from: DateComponents(year: 2027, month: 1, day: 5, hour: 22))!
    let once = helsinki.date(from: DateComponents(year: 2027, month: 1, day: 6, hour: 7))!
    let store = UserDefaults(suiteName: "alarms.check")!
    let saved = [WakeAlarm(hour: 7, minute: 0, days: [], next: once, wall: DateComponents(year: 2027, month: 1, day: 6, hour: 7, minute: 0)),
                 WakeAlarm(hour: 7, minute: 0, days: Set(1...7), next: once), WakeAlarm(hour: 7, minute: 0, days: [], next: once)]
    store.set(try! JSONEncoder().encode(saved), forKey: "alarms.v1")
    let alarms = Alarms(defaults: store, alerts: NoAlerts())
    alarms.realign(now: night, calendar: london)
    precondition(alarms.items.map { $0.next.timeIntervalSince(once) } == [7200, 7200, 0], "Seven stays seven after a flight: \(alarms.items)")
    store.removePersistentDomain(forName: "alarms.check")
}
for (text, want) in [("Set a timer for half an hour", TimerCommand.start("timer", 1800)), ("Set an hour and a half timer", .start("timer", 5400)), ("Set a half hour timer", .start("timer", 1800)), ("Set a timer for two hours and a half", .start("timer", 9000)), ("Set a timer for 1,5 minutes", .help), ("Set a timer for an hour and a half", .start("timer", 5400)), ("Set another timer for 10 mins", .start("timer", 600)),
    ("Set a 9 minute timer for the pasta", .start("pasta", 540)), ("Set an egg timer for six and a half minutes", .start("egg", 390)), ("What timers are running", .list)] {
    precondition(TimerCommand(text) == want, "\(text) → \(String(describing: TimerCommand(text)))")
}
precondition(AbilityCommand("Add toothpaste to my to do list") == .listAdd("to-do", ["toothpaste"]) && AbilityCommand("Cross off eggs from the shopping list") == .listRemove("shopping", ["eggs"]), "\(String(describing: AbilityCommand("Add toothpaste to my to do list")))")
precondition(AbilityCommand("What's the weather in Helsinki right now?") == .weather(place: "Helsinki", tomorrow: false))
precondition(TimerCommand("How long is left on my visa")?.isStray("How long is left on my visa", [:]) == true)
func rings(_ text: String, _ hours: Double) -> String { let now = noon.addingTimeInterval(hours * 3600); return wake(text, now) }
precondition(rings("Wake me at 5:30", 9) == "5:30 [] +390" && rings("Wake me on weekdays at 5:30", 9).hasPrefix("5:30 [2, 3, 4, 5, 6]") && rings("Wake me tomorrow at seven", 10.5) == "7:0 [] +390")
precondition(["Wake me tomorrow at 7 am", "Wake me tomorrow morning at 7", "Wake me at 7 tomorrow morning"].allSatisfy { rings($0, 10.5) == "7:0 [] +390" })
precondition(AlarmCommand("Cancel my alarm") == .cancel(hour: nil, minute: nil, all: false) && AlarmCommand("Cancel all my alarms") == .cancel(hour: nil, minute: nil, all: true))
precondition(AlarmCommand("Cancel the seven alarm", now: noon) == .cancel(hour: 7, minute: 0, all: false) && AlarmCommand("Turn off the 6:30 alarm", now: noon) == .cancel(hour: 6, minute: 30, all: false) && AlarmCommand("Cancel the 7 pm alarm", now: noon) == .cancel(hour: 19, minute: 0, all: false, exact: true))
precondition(AlarmCommand("What wakes me up in the morning?") == nil && AlarmCommand("Tell me about fire alarms") == nil && AlarmCommand("Set a pasta timer for nine minutes") == nil)
let shelfDefaults = UserDefaults(suiteName: "alarm-check")!
shelfDefaults.removePersistentDomain(forName: "alarm-check")
var alarms = Alarms(defaults: shelfDefaults, alerts: FakeAlarmAlerts())
_ = await alarms.apply(AlarmCommand("Wake me at seven", now: noon)!, now: noon)
let twice = await alarms.apply(AlarmCommand("Wake me at seven", now: noon)!, now: noon)
let weekly = await alarms.apply(AlarmCommand("Wake me on weekdays at 6:30", now: noon)!, now: noon)
precondition(twice.hasPrefix("You already") && weekly.hasPrefix("Alarm set on weekdays at 6:30"), weekly)
alarms = Alarms(defaults: shelfDefaults, alerts: FakeAlarmAlerts()) // a restart
precondition(alarms.items.count == 2)
let rung = alarms.collectDue(now: noon.addingTimeInterval(16.5 * 3600 + 5))
precondition(rung.due.map(\.hour) == [6] && rung.missed.isEmpty && alarms.items.count == 2)
let slept = alarms.collectDue(now: noon.addingTimeInterval(20 * 3600))
precondition(slept.due.isEmpty && slept.missed.map(\.hour) == [7] && alarms.items.count == 1 && alarms.next == noon.addingTimeInterval((3 * 24 + 16.5 * 3600 / 3600) * 3600))
await alarms.snooze(now: noon)
precondition(alarms.next == noon.addingTimeInterval(540))
let which = await alarms.apply(.cancel(hour: nil, minute: nil, all: false), now: noon)
let gone = await alarms.apply(.cancel(hour: nil, minute: nil, all: true), now: noon)
precondition(which.hasPrefix("Which one") && gone == "Canceled all 2 alarms." && alarms.items.isEmpty)
// Undo keeps what rang in the meantime.
_ = await alarms.apply(AlarmCommand("Wake me on weekdays at 6:30", now: noon)!, now: noon)
let regular = alarms.items
_ = await alarms.apply(AlarmCommand("Wake me at seven", now: noon)!, now: noon)
let extra = alarms.items.filter { $0.id != regular[0].id }
let half = noon.addingTimeInterval(16.5 * 3600 + 5)
_ = alarms.collectDue(now: half)
await alarms.undo(added: extra, removed: [], now: half)
precondition(alarms.items.map(\.id) == regular.map(\.id) && alarms.next! > half)
_ = await alarms.apply(.cancel(hour: nil, minute: nil, all: true), now: half)
await alarms.undo(added: [], removed: regular, now: half)
precondition(alarms.items.map(\.id) == regular.map(\.id) && alarms.next! > half)
shelfDefaults.removePersistentDomain(forName: "alarm-check")
let nights = NightHours()
precondition(nights.contains(late) && nights.contains(early) && !nights.contains(noon) && !NightHours(from: 60, to: 60).contains(early) && NightHours(from: 0, to: 300).contains(early))

precondition(Correction("Undo that.") == .undo && Correction("no, undo it") == .undo && Correction("Scratch that") == .wrong && Correction("No, that's wrong") == .wrong && Correction("No") == nil && Correction("Undoing knots") == nil)
precondition(Correction("No, fifteen minutes") == .replace("fifteen minutes", isExplicit: false) && Correction("I meant oat milk") == .replace("oat milk", isExplicit: true) && Correction("No, make it eleven") == .replace("eleven", isExplicit: true))
let pasta = LastChange(kind: .timer("pasta")) {}
precondition(pasta.corrected("fifteen minutes", isExplicit: false) == "set a pasta timer for fifteen minutes" && pasta.corrected("eleven", isExplicit: true) == "set a pasta timer for eleven minutes" && pasta.corrected("that's fine", isExplicit: false) == nil)
precondition(LastChange(kind: .alarm(WakeAlarm(hour: 7, minute: 0, days: Set(2...6), next: Date()))) {}.corrected("eight", isExplicit: false) == "wake me on weekdays at eight")
precondition(AbilityCommand("Remind me to write the daily report tomorrow at 9", now: noon) == nil, "Not a daily reminder")
precondition(AbilityCommand("Remind me to book the Friday to Monday trip tomorrow at 9", now: noon) == nil, "A trip, not a plan for four days")
let evening = LastChange(kind: .alarm(WakeAlarm(hour: 17, minute: 0, days: [], next: Calendar.current.date(byAdding: .day, value: 1, to: Date())!))) {}
precondition(evening.corrected("friday at eight", isExplicit: true) == "wake me friday at eight pm", "\(String(describing: evening.corrected("friday at eight", isExplicit: true)))")
precondition(evening.corrected("six", isExplicit: false) == "wake me tomorrow at six pm" && evening.corrected("i like it", isExplicit: false) == nil, "\(String(describing: evening.corrected("six", isExplicit: false))) \(String(describing: evening.corrected("i like it", isExplicit: false)))")
precondition(["stop the alarm", "Turn off the alarm.", "turn it off", "stop it", "stop", "stop alarm", "okay stop", "stop stop", "alarm off", "that's enough", "I'm awake now", "stop ringing"].allSatisfy { AlarmAction($0) == .dismiss } && AlarmAction("turn left") == nil && AlarmAction("snooze please") == .restart && AlarmAction("snooze no stop") == nil && AlarmAction("make it stop") == .dismiss)
precondition(LastChange(kind: .list("shopping")) {}.corrected("oat milk", isExplicit: true) == "add oat milk to my shopping list" && LastChange(kind: .list("shopping")) {}.corrected("thanks", isExplicit: false) == nil)
let pantry = Keepsakes(folder: nil)
_ = pantry.add(["rice", "milk"], to: "shopping")
pantry.edit = nil
_ = pantry.add(["Milk", "tea"], to: "shopping")
pantry.undo(pantry.edit!)
precondition(shown(pantry) == ["shopping: milk", "shopping: rice"], "Undo must leave what was there before")
_ = pantry.empty("shopping")
pantry.undo(pantry.edit!)
_ = pantry.remember("I like tea")
pantry.undo(pantry.edit!)
precondition(shown(pantry).count == 2 && pantry.memories.items.isEmpty)
let profile = Data([0x30, 0x82, 1]) + Data("junk<?xml version=\"1.0\"?><plist version=\"1.0\"><dict><key>ExpirationDate</key><date>2026-12-31T10:00:00Z</date></dict></plist>more".utf8)
let expiry = AppExpiry.read(profile)!
precondition(expiry == ISO8601DateFormatter().date(from: "2026-12-31T10:00:00Z") && AppExpiry.read(Data("nothing".utf8)) == nil)
precondition(!AppExpiry.isSoon(nil) && !AppExpiry.isSoon(expiry, now: expiry.addingTimeInterval(-3 * 86400)) && AppExpiry.isSoon(expiry, now: expiry.addingTimeInterval(-86400)))
