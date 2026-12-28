import AVFoundation
import SwiftUI

/// Settings screens used by both roles.
struct ClaudePage: View {
    @EnvironmentObject private var settings: AppSettings
    @State private var replacing = false

    var body: some View {
        Form {
            Section {
                Toggle("Send questions to Claude", isOn: $settings.allowsClaude).accessibilityIdentifier("allow-claude")
            } footer: { Group {
                Text("Your questions, recent messages in the chat and search results go to Anthropic, along with what you asked it to remember and anything it looks up for the answer, such as calendar events. Turn this off to stop.")
            }.foregroundStyle(Color.quiet) }
            Section {
                if settings.services.contains(.claude) && !replacing {
                    LabeledContent("API key", value: "Saved")
                    Button("Replace key") { replacing = true }
                    Button("Remove key", role: .destructive) { settings.setKey(.claude, nil) }
                } else {
                    KeyField(service: .claude) { replacing = false; settings.allowsClaude = true }.padding(.vertical, 6)
                    Link("Open the Anthropic console", destination: AppSettings.Service.claude.keysPage)
                }
            } footer: { Group {
                Text("Create an account, add a little credit under Billing, then create a key. Saving a key turns on sending questions to Claude. You pay Anthropic for what you use. A Claude.ai subscription doesn't cover it. The key stays in this iPhone's Keychain.")
            }.foregroundStyle(Color.quiet) }
        }
        .navigationTitle("Claude").navigationBarTitleDisplayMode(.inline)
    }
}

struct ServicePage: View {
    let service: AppSettings.Service
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        Form {
            Section {
                if settings.services.contains(service) {
                    LabeledContent("API key", value: "Saved")
                    Button("Turn off and remove key", role: .destructive) { settings.setKey(service, nil) }
                } else {
                    KeyField(service: service, saveTitle: "Allow and save") {}.padding(.vertical, 6).listRowSeparator(.hidden)
                    Link("Get a key from \(service.provider)", destination: service.keysPage)
                }
            } footer: { Group {
                Text(service == .tavily
                     ? "With a key, Claude can search the web for current facts and compare products. \(service.sends) go to Tavily, under the terms and prices of your account there. Off without a key."
                     : "A more natural voice. \(service.sends) goes to OpenAI, and you pay them for it. Without a key, this iPhone speaks by itself.")
            }.foregroundStyle(Color.quiet) }
        }
        .navigationTitle(service.title).navigationBarTitleDisplayMode(.inline)
    }
}

struct VoicePage: View {
    @EnvironmentObject private var settings: AppSettings
    @State private var synthesizer = AVSpeechSynthesizer()
    private let voices = AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix("en") && $0.voiceTraits != .isNoveltyVoice }
        .sorted { ($0.quality.rawValue, $1.name) > ($1.quality.rawValue, $0.name) }

    var body: some View {
        Form {
            Section {
                NavigationLink { ServicePage(service: .openai) } label: {
                    LabeledContent("OpenAI voice", value: settings.services.contains(.openai) ? "On" : "Off")
                }
            }
            Section {
                choice("Best available", nil)
                ForEach(voices, id: \.identifier) { voice in
                    choice("\(voice.name), \(Locale.current.localizedString(forIdentifier: voice.language) ?? voice.language)", voice.identifier)
                }
            } header: { Text("On this iPhone") } footer: { Group {
                Text(settings.services.contains(.openai) ? "Used when OpenAI can't be reached." : "Download better voices in iPhone Settings → Accessibility → Read & Speak.")
            }.foregroundStyle(Color.quiet) }
        }
        .navigationTitle("Voice").navigationBarTitleDisplayMode(.inline)
    }

    private func choice(_ title: String, _ id: String?) -> some View {
        Button {
            settings.localVoice = id
            synthesizer.stopSpeaking(at: .immediate)
            let sample = AVSpeechUtterance(string: "Hello from your desk.")
            sample.voice = id.flatMap(AVSpeechSynthesisVoice.init(identifier:)) ?? AVSpeechSynthesisVoice(language: "en-US")
            synthesizer.speak(sample)
        } label: {
            HStack {
                Text(title).foregroundStyle(Color(.label))
                Spacer()
                if settings.localVoice == id { Image(systemName: "checkmark").foregroundStyle(Color.brand) }
            }
        }
        .accessibilityAddTraits(settings.localVoice == id ? .isSelected : [])
    }
}

/// Everything the user asked to keep, each with a way to remove it.
struct MemoryPage: View {
    let keepsakes: Keepsakes
    @ObservedObject private var memories: Saved<Memory>
    @ObservedObject private var lists: Saved<KeptList>
    @State private var confirming = false

    init(keepsakes: Keepsakes) {
        self.keepsakes = keepsakes
        memories = keepsakes.memories
        lists = keepsakes.lists
    }

    var body: some View {
        Form {
            Section {
                if memories.items.isEmpty { Text("Nothing yet").foregroundStyle(Color.quiet) }
                ForEach(memories.items) { memory in
                    row(memory.text) { memories.items.removeAll { $0.id == memory.id } }
                }
            } header: { Text("Remembered") } footer: { Group {
                Text("Say “remember that I'm allergic to nuts”. Only what you ask for is kept, on this iPhone. It goes to Claude with your questions.")
            }.foregroundStyle(Color.quiet) }
            ForEach(lists.items.sorted { $0.name < $1.name }) { list in
                Section("\(list.name) list") {
                    ForEach(list.items, id: \.self) { item in row(item) { _ = keepsakes.remove([item], from: list.name) } }
                }
            }
            if lists.items.isEmpty {
                Section("Lists") { Text("Say “add milk to my shopping list”.").foregroundStyle(Color.quiet) }
            }
            if !memories.items.isEmpty || !lists.items.isEmpty {
                Section { Button("Forget everything", role: .destructive) { confirming = true }.accessibilityIdentifier("forget-everything") }
            }
        }
        .navigationTitle("Memory and lists").navigationBarTitleDisplayMode(.inline)
        .alert("Forget everything here?", isPresented: $confirming) {
            Button("Forget", role: .destructive) { keepsakes.forgetEverything() }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Deletes the memories on this iPhone, and the lists here and on a paired iPhone. This can't be undone.") }
    }

    private func row(_ text: String, remove: @escaping () -> Void) -> some View {
        HStack {
            Text(text)
            Spacer()
            Button("Delete \(text)", systemImage: "trash", role: .destructive, action: remove)
                .labelStyle(.iconOnly).buttonStyle(.borderless).frame(minWidth: 44, minHeight: 44)
        }
    }
}

struct RelayPage: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var link: PeerLink
    @Environment(\.dismiss) private var dismiss
    @State private var confirming = false

    var body: some View {
        Form {
            Section {
                RelayField { change($0) }
                .padding(.vertical, 6)
                if settings.relay != nil {
                    Button("Use the same Wi-Fi instead") { change(nil) }.accessibilityIdentifier("no-relay")
                }
                Link("How to run a relay", destination: Brand.relayGuide)
            } footer: { Group {
                Text("Your iPhones talk directly while they share a Wi-Fi. To also reach the desk from elsewhere and get notifications, use a relay, a small server that passes on encrypted messages it can't read. Changing this ends the current pairing.")
            }.foregroundStyle(Color.quiet) }
        }
        .navigationTitle("Away from home").navigationBarTitleDisplayMode(.inline)
        .alert("Change this and unpair?", isPresented: $confirming) {
            Button("Change", role: .destructive) {
                Task { await link.unpair(); settings.relay = pending; dismiss() }
            }
            Button("Cancel", role: .cancel) {}
        } message: { Text("You will need to pair the iPhones again.") }
    }

    @State private var pending: URL?

    private func change(_ address: URL?) {
        if let peer = link.peer, address != peer.relay { pending = address; confirming = true } else { settings.relay = address; dismiss() }
    }
}

struct RelayField: View {
    var title = "Save"
    let save: (URL) -> Void
    @EnvironmentObject private var settings: AppSettings
    @State private var text = ""
    @State private var bad = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                TextField("relay.example.com", text: $text)
                    .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.done).onSubmit(submit)
                    .foregroundStyle(Color(.label)).padding(12).frame(minHeight: 48)
                    .background(Color(.systemBackground), in: .rect(cornerRadius: 12))
                    .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Color(.separator)) }
                    .accessibilityLabel("Relay address").accessibilityIdentifier("relay-address")
                Button(title, action: submit).font(.headline).frame(minWidth: 44, minHeight: 44).accessibilityIdentifier("save-relay")
            }
            if bad {
                Text("That address won't work. Use one like relay.example.com. Plain http only works for addresses on your own network.")
                    .font(.callout).accessibilityIdentifier("relay-problem")
            }
        }
        .onAppear { text = settings.relay.map { $0.scheme == "https" ? $0.hostLabel : $0.absoluteString } ?? "" }
        .onChange(of: text) { bad = false }
    }

    private func submit() {
        guard let address = RelayAddress.parse(text) else { bad = true; return }
        save(address)
    }
}

struct PrivacyPage: View {
    let role: PeerRole
    var body: some View {
        Form {
            Section { Recipients(role: role).padding(.vertical, 4) } header: { Text("Where your words go") } footer: { Group {
                Text("\(Brand.name) has no account and collects nothing. Chats, items and keys stay on your iPhones.")
            }.foregroundStyle(Color.quiet) }
            Section { Link("Privacy policy", destination: Brand.privacyPolicy) }
        }
        .navigationTitle("Privacy").navigationBarTitleDisplayMode(.inline)
    }
}

struct RolePage: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var link: PeerLink
    @State private var next: PeerRole?

    var body: some View {
        Form {
            Section {
                row("My everyday iPhone", .companion)
                row("On my desk", .desk)
            } footer: { Group { Text("Tap the other role to see what changes. Nothing switches until you confirm.") }.foregroundStyle(Color.quiet) }
        }
        .navigationTitle("Role").navigationBarTitleDisplayMode(.inline)
        .alert(next == .desk ? "Switch to desk?" : "Switch to everyday iPhone?", isPresented: .init(get: { next != nil }, set: { if !$0 { next = nil } })) {
            Button("Switch") { if let next { Task { await app.switchRole(to: next) } } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text((next == .desk ? "This iPhone becomes the face." : "This iPhone stops listening and shows your chats.")
                 + (link.peer.map { " Pairing with \($0.name) ends." } ?? "") + " Keys you entered and chats stay.")
        }
    }

    private func row(_ title: String, _ role: PeerRole) -> some View {
        Button { if settings.role != role { next = role } } label: {
            HStack {
                Text(title).foregroundStyle(Color(.label))
                Spacer()
                if settings.role == role { Image(systemName: "checkmark").foregroundStyle(Color.brand) }
            }
        }
        .accessibilityAddTraits(settings.role == role ? .isSelected : []).accessibilityIdentifier("role-\(role.rawValue)")
    }
}

struct DeletePage: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var link: PeerLink
    @State private var confirming = false
    @State private var unreachable = false
    @State private var working = false

    var body: some View {
        Form {
            Section("Deleted from this iPhone") {
                Text("API keys")
                Text("What it remembers, and your lists")
                if settings.role == .companion {
                    Text("\(app.chats.items.count) chats, \(app.inbox.items.count) items from your desk")
                } else { Text("Timers and the saved area") }
                if link.isPaired { Text(link.isDirect ? "The pairing, and anything not delivered yet" : "The pairing, and anything waiting on the relay") }
                Text("Settings and your permission to use Claude")
            }
            Section {
                Button("Delete everything", role: .destructive) { confirming = true }.disabled(working).accessibilityIdentifier("delete-everything")
            } footer: { Group {
                Text((link.peer.map { settings.role == .companion
                    ? "\($0.name) removes a shared key when it is next online, and keeps its timers. If it stays offline, delete the key at Anthropic. "
                    : "\($0.name) keeps its chats and what this desk sent. " } ?? "")
                     + "Anthropic keeps what it received under its own policy. Turn off microphone, camera or notifications in iPhone Settings.")
            }.foregroundStyle(Color.quiet) }
        }
        .navigationTitle("Delete my data").navigationBarTitleDisplayMode(.inline)
        .alert("Delete everything?", isPresented: $confirming) {
            Button("Delete", role: .destructive) { erase(false) }
            Button("Cancel", role: .cancel) {}
        } message: { Text("This can't be undone. The app starts over.") }
        .alert(link.isDirect ? "Couldn't reach your other iPhone" : "Couldn't reach the relay", isPresented: $unreachable) {
            Button("Try again") { erase(false) }
            Button("Delete anyway", role: .destructive) { erase(true) }
            Button("Cancel", role: .cancel) {}
        } message: { Text(link.isDirect ? "Open \(Brand.name) on both, on the same Wi-Fi, and try again. If you delete anyway, the other iPhone is told the next time both are open."
            : "Encrypted messages waiting there expire within 7 days. You can try again, or finish deleting from this iPhone.") }
    }

    private func erase(_ evenOffline: Bool) {
        working = true
        Task {
            unreachable = !(await app.erase(evenOffline: evenOffline))
            working = false
        }
    }
}

/// Apps installed from Xcode with a free account last a week.
struct ExpiryNote: View {
    let whose: String
    let date: Date
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("\(whose) \(date > Date() ? "stops" : "stopped") opening \(date.formatted(.dateTime.weekday(.wide).hour().minute()))").font(.headline)
            Text("Ask whoever installed it to install it again from their Mac. Nothing is lost.").font(.subheadline).foregroundStyle(Color.quiet)
            Text("In Xcode: connect \(whose == "This app" ? "this" : "that") iPhone and press Run. A paid developer account makes it last a year.").font(.footnote).foregroundStyle(Color.quiet)
        }
        .accessibilityElement(children: .combine).accessibilityIdentifier("expiry")
    }
}

struct AboutPage: View {
    var body: some View {
        Form {
            Section {
                LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
                if let date = AppExpiry.date { LabeledContent("Works until", value: date.formatted(date: .abbreviated, time: .shortened)) }
                Link("Source code", destination: Brand.source)
                Link("Run your own relay", destination: Brand.relayGuide)
            } footer: { Group { Text("\(Brand.name) is open source and not affiliated with Apple, Anthropic, OpenAI or Tavily.") }.foregroundStyle(Color.quiet) }
        }
        .navigationTitle("About").navigationBarTitleDisplayMode(.inline)
    }
}
