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
