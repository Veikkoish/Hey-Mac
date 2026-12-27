import Foundation

/// The hours when the desk is dim and quiet. May cross midnight.
nonisolated struct NightHours: Equatable, Sendable {
    /// Minutes from midnight.
    var from = 23 * 60, to = 7 * 60
    func contains(_ date: Date, _ calendar: Calendar = .current) -> Bool {
        let minute = calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date)
        return from <= to ? (from..<to).contains(minute) : minute >= from || minute < to
    }
}
