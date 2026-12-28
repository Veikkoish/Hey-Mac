import Foundation

/// An app installed with a free Apple account stops opening after seven days.
nonisolated enum AppExpiry {
    /// Nil for App Store builds, the simulator and anything unreadable.
    static let date: Date? = {
        #if DEBUG && os(iOS)
        if Launch.has("expiring") { return Date().addingTimeInterval(30 * 3600) }
        #endif
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"), let data = try? Data(contentsOf: url) else { return nil }
        return read(data)
    }()

    /// The profile is a signed message with a property list inside.
    static func read(_ data: Data) -> Date? {
        guard let start = data.range(of: Data("<?xml".utf8)), let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex),
              let list = try? PropertyListSerialization.propertyList(from: data[start.lowerBound..<end.upperBound], format: nil) as? [String: Any] else { return nil }
        return list["ExpirationDate"] as? Date
    }

    /// Worth mentioning from two days before.
    static func isSoon(_ date: Date?, now: Date = Date()) -> Bool { date.map { $0.timeIntervalSince(now) < 2 * 86400 } ?? false }
}
