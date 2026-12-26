#if DEBUG
import Foundation

/// Answers without a network, so tests can reach every state of the app,
/// including approvals that the direct API never asks for.
final class ScriptedBrain: Brain {
    static let shared = ScriptedBrain()
    private(set) var asked: [BrainRequest] = []
    private var failed: String?
    let canSearch = true

    func respond(to request: BrainRequest) -> BrainTurn {
        asked.append(request)
        let (events, continuation) = AsyncThrowingStream<BrainEvent, Error>.makeStream()
        let gate = Gate()
        let text = request.text.lowercased()
        let retried = failed == text
        failed = nil
        let failure: BrainError? = text.contains("offline") ? .offline : text.contains("bad key") ? .badKey
            : text.contains("credit") ? .noCredit : text.contains("busy") ? .busy : nil
        if failure != nil && !retried { failed = text }
        let work = Task {
            func say(_ reply: String, result: Research? = nil) async throws {
                for word in reply.split(separator: " ", omittingEmptySubsequences: false) {
                    try await Task.sleep(for: .milliseconds(40))
                    continuation.yield(.text(word + " "))
                }
                for (title, url) in result?.links ?? [] { continuation.yield(.link(title: title, url: url)) }
                continuation.yield(.done(BrainReply(text: reply, result: result)))
            }
            do {
                continuation.yield(.status(.thinking))
                try await Task.sleep(for: .milliseconds(300))
                if let failure, !retried { throw failure }
                if text.contains("tidy") {
                    let request = BrainApproval(title: "Rename 12 files in Notes?", detail: "Adds the date to each name.")
                    continuation.yield(.approval(request))
                    let allowed = await gate.wait(request.id)
                    continuation.yield(.status(.working("Renaming files")))
                    try await say(allowed ? "Done. 12 files renamed." : "Okay, I left them alone.")
                } else if text.contains("compare") {
                    continuation.yield(.status(.searching))
                    try await Task.sleep(for: text.contains("carefully") ? .seconds(6) : .milliseconds(700))
                    let pages = [("Alpha 75", "https://shop.example/alpha"), ("Beta Low", "https://shop.example/beta")]
                        .compactMap { SearchPage(["url": $0.1, "title": $0.0, "content": "Quiet keyboard"]) }
                    let json = #"{"recommendation":"Pick Alpha for quiet.","products":[{"title":"Alpha","variant":"75","detail":"the quieter one","page":1,"sources":[]},{"title":"Beta","variant":"Low","detail":"lasts twice as long on a charge","page":2,"sources":[]}]}"#
                    let comparison = try Comparison(json: json, pages: pages)
                    try await say(comparison.speech, result: .products(comparison))
                } else if text.contains("slow") {
                    try await say(String(repeating: "Still thinking about that one. ", count: 40))
                } else {
                    let turn = request.history.messages.count / 2 + 1
                    try await say(request.style == .chat
                        ? "Shakshuka takes 25 minutes. Soften an onion, add tomatoes and **spinach**, then crack in the eggs and cover.\n\nAnswer \(turn)."
                        : "Shakshuka. Twenty-five minutes, one pan.")
                }
                continuation.finish()
            } catch { continuation.finish(throwing: error) }
        }
        continuation.onTermination = { _ in work.cancel() }
        return BrainTurn(events: events, cancel: { work.cancel() }, decide: { id, allow in Task { await gate.open(id, allow) } })
    }

    private actor Gate {
        private var answers: [UUID: Bool] = [:]
        func open(_ id: UUID, _ allow: Bool) { answers[id] = allow }
        func wait(_ id: UUID) async -> Bool {
            while !Task.isCancelled {
                if let answer = answers[id] { return answer }
                try? await Task.sleep(for: .milliseconds(30))
            }
            return false
        }
    }
}
#endif
