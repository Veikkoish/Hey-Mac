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
        precondition(overview.contains("timers") && overview.contains("compare products") == web)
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
func run(_ script: String, _ question: String, _ mode: AnswerMode = .standard, place: Bool = false) async throws -> (text: String, shown: String) {
    let fixture = ServiceFixture(name: script)
    await fixture.release()
    let brain = ClaudeBrain(client: ClaudeAPIClient(fixture: fixture), search: WebSearchService(fixture: fixture))
    var shown = ""
    for try await event in brain.respond(to: BrainRequest(text: question, mode: mode, placeRequest: place)).events {
        switch event {
        case .text(let piece): shown += piece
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
