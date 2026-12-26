import Foundation

/// Everything that changes with the name or the publisher.
nonisolated enum Brand {
    static var name: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "Hey Mac" }
    static let scheme = "heymac"
    static let source = URL(string: "https://github.com/Veikkoish/Hey-Mac")!
    static var privacyPolicy: URL { source.appending(path: "blob/main/docs/PRIVACY.md") }
    static var relayGuide: URL { source.appending(path: "blob/main/relay/README.md") }

    /// Set this once a public relay exists. Until then the desk asks for an address.
    static let relay: URL? = nil
}
