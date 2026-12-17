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
