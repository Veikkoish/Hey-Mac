import Foundation

// Standalone checks compile the pure app models without provider clients.
enum ClaudeError: Error { case invalidResponse }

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
    precondition(denial.contains("1 minute 25 seconds") && denial.contains("No alert"))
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
