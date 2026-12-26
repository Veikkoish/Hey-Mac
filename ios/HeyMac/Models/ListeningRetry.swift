import Foundation

/// How long to wait before listening again. Never gives up, and never spins.
nonisolated struct ListeningRetry: Equatable, Sendable {
    private(set) var failures = 0
    mutating func failed() { failures = min(failures + 1, 10) }
    var delay: TimeInterval { min(60, pow(2, Double(failures))) }
    /// Worth telling the user.
    var isPersistent: Bool { failures >= 3 }
}
