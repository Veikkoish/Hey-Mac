import Foundation

/// Whatever does the thinking. Views and view models know only this file.
///
/// A direct API, a remote agent or another provider each implement `Brain`.
/// They own their prompts, tools, credentials and retries.
@MainActor
protocol Brain: AnyObject {
    /// Lets the app offer research without knowing how it is done.
    var canSearch: Bool { get }
    func respond(to request: BrainRequest) -> BrainTurn
}

nonisolated struct BrainRequest: Sendable {
    enum Style: Sendable { case spoken, chat }

    let text: String
    var history = Conversation()
    var style = Style.spoken
    var mode = AnswerMode.standard
    /// The text names a place and an area. Answer with addresses.
    var placeRequest = false
    /// The desk can pass results to a paired phone.
    var canDeliver = false
    /// What this iPhone can do. A remote agent may offer the same tools.
    var abilities: Abilities?
}

/// One answer in progress. Events end with `done` or a `BrainError`.
nonisolated struct BrainTurn: Sendable {
    let events: AsyncThrowingStream<BrainEvent, Error>
    /// Stops work and any request in flight.
    let cancel: @Sendable () -> Void
    /// Answers an approval request. Unanswered requests must count as declined.
    var decide: @Sendable (_ approval: UUID, _ allow: Bool) -> Void = { _, _ in }
}

nonisolated enum BrainEvent: Sendable {
    case status(BrainStatus)
    /// More of the visible answer. A new status starts it over.
    case text(String)
    case link(title: String, url: URL)
    case approval(BrainApproval)
    /// The finished answer, replacing any text so far.
    case done(BrainReply)
}

nonisolated enum BrainStatus: Sendable, Equatable {
    case thinking, searching
    /// Free text from an agent, such as “Running tests”.
    case working(String)
}

nonisolated struct BrainApproval: Sendable, Identifiable, Equatable {
    var id = UUID()
    let title: String
    var detail = ""
    var yes = "Allow once"
    var no = "Don't allow"
}

/// Holds a turn until the user has decided. Closing counts as no.
actor Gate {
    private var answers: [UUID: Bool] = [:]
    private var isClosed = false
    func open(_ id: UUID, _ allow: Bool) { answers[id] = allow }
    func close() { isClosed = true }
    func wait(_ id: UUID) async -> Bool {
        while !Task.isCancelled, !isClosed {
            if let answer = answers[id] { return answer }
            try? await Task.sleep(for: .milliseconds(30))
        }
        return false
    }
}

nonisolated struct BrainReply: Sendable {
    let text: String
    var result: Research? = nil
}

nonisolated enum BrainError: Error, Equatable, Sendable {
    case notSetUp, noConsent
    case offline, unreachable, busy
    case badKey, noCredit
    case unverified, declined

    enum Fix: Sendable { case retry, setUp, updateKey, addCredit }

    var message: String {
        switch self {
        case .notSetUp, .noConsent: "I need a Claude key to answer that. Timers and places work without one."
        case .offline: "Offline. Timers still work."
        case .unreachable: "Couldn't reach Claude. Try again."
        case .busy: "Claude is busy. Try again soon."
        case .badKey: "Claude rejected the key. It may have been deleted or mistyped."
        case .noCredit: "Your Claude account is out of credit."
        case .unverified: "I couldn’t verify that answer. Try again."
        case .declined: "Claude declined to answer that."
        }
    }

    var fix: Fix {
        switch self {
        case .notSetUp, .noConsent: .setUp
        case .badKey: .updateKey
        case .noCredit: .addCredit
        default: .retry
        }
    }
}
