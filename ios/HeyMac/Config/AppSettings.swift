import Combine
import Foundation

/// The user's choices. Keys live in the vault, everything else in defaults.
@MainActor
final class AppSettings: ObservableObject {
    enum Layout: String { case shell, stand }
    enum Service: String, CaseIterable { case claude, tavily, openai }

    let vault: any Vault
    let defaults: UserDefaults

    @Published var role: PeerRole? { didSet { defaults.set(role?.rawValue, forKey: "role") } }
    @Published var isSetUp: Bool { didSet { defaults.set(isSetUp, forKey: "isSetUp") } }
    @Published var layout: Layout { didSet { defaults.set(layout.rawValue, forKey: "layout") } }
    /// The user agreed to send questions to Anthropic. Without it no brain exists.
    @Published var allowsClaude: Bool { didSet { defaults.set(allowsClaude, forKey: "allowsClaude") } }
    @Published var deskArea: String? { didSet { defaults.set(deskArea, forKey: "deskArea") } }
    @Published var deskName: String { didSet { defaults.set(deskName, forKey: "deskName") } }
    @Published var relay: URL? { didSet { defaults.set(relay?.absoluteString, forKey: "relay") } }
    /// Which of the installed voices to use. Nil picks the best one.
    @Published var localVoice: String? { didSet { defaults.set(localVoice, forKey: "localVoice") } }
    /// Dim and quiet between these hours.
    @Published var dimsAtNight: Bool { didSet { defaults.set(dimsAtNight, forKey: "dimsAtNight") } }
    @Published var night: NightHours { didSet { defaults.set([night.from, night.to], forKey: "night") } }
    var nightHours: NightHours? { dimsAtNight ? night : nil }
    @Published private(set) var services: Set<Service>

    init(vault: any Vault, defaults: UserDefaults) {
        self.vault = vault
        self.defaults = defaults
        role = defaults.string(forKey: "role").flatMap(PeerRole.init)
        isSetUp = defaults.bool(forKey: "isSetUp")
        layout = defaults.string(forKey: "layout").flatMap(Layout.init) ?? .shell
        allowsClaude = defaults.bool(forKey: "allowsClaude")
        deskArea = defaults.string(forKey: "deskArea")
        deskName = defaults.string(forKey: "deskName") ?? "Desk"
        relay = defaults.string(forKey: "relay").flatMap(RelayAddress.parse) ?? Brand.relay
        localVoice = defaults.string(forKey: "localVoice")
        dimsAtNight = defaults.object(forKey: "dimsAtNight") as? Bool ?? true
        night = (defaults.array(forKey: "night") as? [Int]).flatMap { $0.count == 2 ? NightHours(from: $0[0], to: $0[1]) : nil } ?? NightHours()
        services = Set(Service.allCases.filter { vault.read($0.rawValue)?.isEmpty == false })
    }

    func key(_ service: Service) -> String {
        vault.read(service.rawValue).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    /// Pasted keys often bring spaces or a line break along.
    @discardableResult
    func setKey(_ service: Service, _ key: String?) -> Bool {
        let clean = key?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard vault.write(service.rawValue, clean.isEmpty ? nil : Data(clean.utf8)) else { return false }
        if clean.isEmpty { services.remove(service) } else { services.insert(service) }
        // A key typed here belongs to this phone. AppModel marks shared ones.
        if service == .claude { defaults.removeObject(forKey: "borrowedKey") }
        return true
    }

    func setSecretGone(_ name: String) {
        vault.write(name, nil)
        if let service = Service(rawValue: name) { services.remove(service) }
    }

    var claudeReady: Bool { allowsClaude && services.contains(.claude) }

    /// The one place that decides which brain answers.
    func makeBrain() throws(BrainError) -> any Brain {
        #if DEBUG
        if Launch.has("brain") {
            guard allowsClaude else { throw .noConsent }
            return ScriptedBrain.shared
        }
        #endif
        guard services.contains(.claude) else { throw .notSetUp }
        guard allowsClaude else { throw .noConsent }
        return ClaudeBrain(client: ClaudeAPIClient(apiKey: key(.claude)),
                           search: services.contains(.tavily) ? WebSearchService(apiKey: key(.tavily)) : nil)
    }

    func erase() {
        for service in Service.allCases { setKey(service, nil) }
        allowsClaude = false
        for name in ["conversations", "knowsLocalNetwork"] { defaults.removeObject(forKey: name) }
        deskArea = nil
        deskName = "Desk"
        relay = Brand.relay
        localVoice = nil
        dimsAtNight = true
        night = NightHours()
        layout = .shell
        role = nil
        isSetUp = false
    }
}

#if DEBUG
/// Switches for scripted runs. Release builds contain none of this.
nonisolated enum Launch {
    static let environment = ProcessInfo.processInfo.environment
    /// A desk scenario from the UI tests. Keeps everything in memory.
    static let scenario = environment["HEYMAC_UI_TEST"]
    /// fresh: erase first · brain: scripted answers · companion, desk: skip setup
    private static let demo = Set((environment["HEYMAC_DEMO"] ?? "").split(separator: ",").map(String.init))
    static func has(_ option: String) -> Bool { demo.contains(option) }
}
#endif
