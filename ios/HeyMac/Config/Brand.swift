import Foundation

/// Everything that changes with the name or the publisher.
nonisolated enum Brand {
    static var name: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "Hey Mac" }
    static let scheme = "heymac"
    static let source = URL(string: "https://github.com/Veikkoish/Hey-Mac")!

    /// Set this once a public relay exists. Until then the desk asks for an address.
    static let relay: URL? = nil
}
