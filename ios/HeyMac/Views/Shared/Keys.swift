import SwiftUI

extension AppSettings.Service {
    var title: String {
        switch self { case .claude: "Claude"; case .tavily: "Web search"; case .openai: "OpenAI voice" }
    }
    var provider: String {
        switch self { case .claude: "Anthropic"; case .tavily: "Tavily"; case .openai: "OpenAI" }
    }
    var keysPage: URL {
        switch self {
        case .claude: URL(string: "https://platform.claude.com/settings/keys")!
        case .tavily: URL(string: "https://app.tavily.com/home")!
        case .openai: URL(string: "https://platform.openai.com/api-keys")!
        }
    }
    /// What leaves the phone once the key is saved.
    var sends: String {
        switch self {
        case .claude: "Your questions, recent messages in the chat and search results"
        case .tavily: "The search terms Claude writes for your question"
        case .openai: "The text of each spoken reply"
        }
    }
}

/// Paste, check, save. The same fields on both phones.
struct KeyField: View {
    let service: AppSettings.Service
    var saveTitle = "Check and save"
    let saved: () -> Void

    @EnvironmentObject private var settings: AppSettings
    @Environment(\.verticalSizeClass) private var height
    @State private var key = ""
    @State private var problem: String?
    @State private var checking = false
    @State private var canSaveAnyway = false
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                SecureField("Paste key here", text: $key)
                    .textContentType(.oneTimeCode).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .focused($focused).submitLabel(.done).onSubmit(check)
                    .foregroundStyle(Color(.label))
                    .padding(12).frame(minHeight: 48)
                    .background(Color(.systemBackground), in: .rect(cornerRadius: 12))
                    .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Color(.separator)) }
                    .accessibilityIdentifier("key-\(service.rawValue)")
                PasteButton(payloadType: String.self) { values in
                    guard let text = values.first else { return }
                    Task { @MainActor in key = text.trimmingCharacters(in: .whitespacesAndNewlines) }
                }
                .labelStyle(.titleOnly).buttonBorderShape(.roundedRectangle(radius: 12)).tint(Color.brandFill)
            }
            if let problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(Color.warning).accessibilityIdentifier("key-problem")
                if canSaveAnyway { Button("Save without checking") { store() }.frame(minHeight: 44) }
            }
            Button(action: check) {
                if checking { ProgressView().tint(.white) } else { Text(saveTitle) }
            }
            .buttonStyle(MainButton()).disabled(key.isEmpty || checking).accessibilityIdentifier("save-key")
        }
        .environment(\.colorScheme, height == .compact ? .light : colorScheme)
        .onChange(of: key) { problem = nil; canSaveAnyway = false }
    }

    @Environment(\.colorScheme) private var colorScheme

    private func check() {
        guard !key.isEmpty, !checking else { return }
        focused = false
        #if DEBUG
        if Launch.has("brain") {
            if key.contains("wrong") { problem = "\(service.provider) rejected this key. Copy it again." } else { store() }
            return
        }
        #endif
        guard service == .claude else { store(); return }
        checking = true
        Task {
            defer { checking = false }
            do {
                try await ClaudeAPIClient.check(key: key)
                store()
            } catch {
                switch ClaudeBrain.explain(error) as? BrainError {
                case .badKey: problem = "Anthropic rejected this key. Copy it again, or create a new one."
                case .noCredit: store() // The key works. The first question explains the rest.
                default:
                    problem = "Couldn't reach Anthropic to check the key."
                    canSaveAnyway = true
                }
            }
        }
    }

    private func store() {
        guard settings.setKey(service, key) else { problem = "iOS couldn't save the key. Restart the iPhone and try again."; return }
        key = ""
        AccessibilityNotification.Announcement("Key saved").post()
        saved()
    }
}

/// The same list for the small landscape screen, all visible at once.
struct DeskRecipients: View {
    @Environment(\.dynamicTypeSize) private var textSize
    var body: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 18, alignment: .topLeading), count: textSize.isAccessibilitySize ? 1 : 2)
        LazyVGrid(columns: columns, alignment: .leading, spacing: 9) {
            cell("Claude by Anthropic", "Questions, search results, memories, saved area, and calendar or lists if needed")
            cell("Apple speech recognition", "On this iPhone when it can, else at Apple")
            cell("Tavily search, optional", "Search terms, once you add a key")
            cell("OpenAI voice, optional", "Spoken replies, once you add a key")
            cell("Apple Maps, Open-Meteo weather", "The place or town you ask about")
            cell("Your other iPhone", "Directly over Wi-Fi, or by a relay you set")
        }
    }

    private func cell(_ name: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(name).font(.subheadline.bold())
            Text(text).font(.subheadline).foregroundStyle(Color.quiet)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Everyone who can receive something, in one list, on both phones.
struct Recipients: View {
    let role: PeerRole
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            row("Claude by Anthropic", "", "Your questions, recent messages in the chat and search results. Also what you asked it to remember, and your calendar, reminders or lists when a question needs them.")
            Divider()
            row("Tavily web search", "Optional", "Search terms. Asks you when you add a key.")
            if role == .desk {
                Divider()
                row("OpenAI voice", "Optional", "The reply it reads aloud. Asks you when you add a key.")
                Divider()
                row("Apple speech recognition", "", "Listens on this iPhone when it can. For some models or languages, Apple's servers turn speech into text.")
            }
            Divider()
            row("Apple Maps", "", "The place and area you search for.")
            Divider()
            row("Open-Meteo weather", "", "The town you ask about, or your saved area.")
            Divider()
            row("Your shortcuts", "When you run one", "The name of the shortcut, to Apple's Shortcuts app. It does what you built it to do.")
            Divider()
            row("Your other iPhone", "When paired", "What one sends the other goes directly over your Wi-Fi, encrypted. If you set up a relay server, it passes the messages on and can't read them.")
        }
    }

    private func row(_ name: String, _ note: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(Text(name).font(.headline)) \(Text(note).font(.subheadline).foregroundStyle(Color.quiet))")
            Text(text).font(.subheadline).foregroundStyle(Color.quiet)
        }
        .accessibilityElement(children: .combine)
    }
}
