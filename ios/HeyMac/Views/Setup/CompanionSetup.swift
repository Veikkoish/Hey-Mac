import SwiftUI

struct CompanionSetup: View {
    private enum Step: Hashable { case key, second, pair }
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var link: PeerLink
    @State private var path: [Step] = []

    var body: some View {
        NavigationStack(path: $path) {
            PhonePage(title: "Where your words go") {
                Text("You connect these services with your own keys. \(Brand.name) collects nothing.").foregroundStyle(Color.quiet)
                Card { Recipients(role: .companion) }
                Link("Privacy policy", destination: Brand.privacyPolicy).frame(minHeight: 44)
            } actions: {
                Button("Allow sending to Claude") { settings.allowsClaude = true; path = [.key] }
                    .buttonStyle(MainButton()).accessibilityIdentifier("allow")
                Button("Not now") { settings.allowsClaude = false; if link.isPaired { finish() } else { path = [.second] } }.buttonStyle(QuietButton())
            }
            .toolbar { ToolbarItem(placement: .topBarLeading) {
                Button("Back", systemImage: "chevron.left") { settings.role = nil }.labelStyle(.titleAndIcon)
            } }
            .navigationDestination(for: Step.self) { step in
                switch step {
                case .key: keyPage
                case .second: secondPage
                case .pair: PairingFlow(skip: finish, done: finish)
                }
            }
        }
        // A link opened during setup pairs in its own sheet. After the first page, nothing is left to ask.
        .onChange(of: app.offer) { _, offer in if offer == nil && link.isPaired && !path.isEmpty { finish() } }
    }

    private var keyPage: some View {
        PhonePage(title: "Connect Claude") {
            Text("An API key is a password that lets this app ask Claude on your account. You pay Anthropic for what you use. A Claude.ai subscription doesn't cover it.")
                .foregroundStyle(Color.quiet)
            Card {
                Text("1. Create an Anthropic account")
                Text("2. Add a little credit under Billing")
                Text("3. Under API keys, create a key and copy it")
                Link("Open the Anthropic console", destination: AppSettings.Service.claude.keysPage).frame(minHeight: 44)
            }
            if settings.services.contains(.claude) {
                Label("A key is saved", systemImage: "checkmark.circle")
            }
            KeyField(service: .claude) { next() }
            Text("Kept in this iPhone's Keychain. Goes only to Anthropic, and to your paired desk if you choose.").font(.footnote).foregroundStyle(Color.quiet)
        } actions: {
            Button(settings.services.contains(.claude) ? "Continue" : "Continue without a key") { next() }.buttonStyle(QuietButton())
        }
    }

    private var secondPage: some View {
        PhonePage(title: "Do you have a second iPhone for your desk?") {
            Text("An older iPhone can become a talking face that sends links and timers here. Install \(Brand.name) on it too.").foregroundStyle(Color.quiet)
            Card {
                Label("Same Wi-Fi, no server", systemImage: "wifi").font(.headline)
                Text("The two iPhones talk to each other directly. What they send is encrypted.").foregroundStyle(Color.quiet)
            }
        } actions: {
            Button("Yes, pair it") { path.append(.pair) }.buttonStyle(MainButton())
            Button("No, just chat here", action: finish).buttonStyle(QuietButton())
            Text("You can pair later in Settings.").font(.footnote).foregroundStyle(Color.quiet)
        }
    }

    private func next() { if link.isPaired { finish() } else { path.append(.second) } }
    private func finish() { settings.isSetUp = true }
}

/// Scan, share the key, turn on notifications. Used in setup and later.
struct PairingFlow: View {
    var offer: PairingOffer?
    var skipTitle = "Skip"
    let skip: () -> Void
    let done: () -> Void

    private enum Step { case scan, share, notifications }
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var link: PeerLink
    @State private var step = Step.scan

    var body: some View {
        switch step {
        case .scan: ConnectPage(link: offer, skipTitle: skipTitle, skip: skip) { step = .share }
        case .share: ShareKeyPage { if app.notifications == .authorized || link.isDirect { done() } else { step = .notifications } }
        case .notifications: NotificationsPage(done: done)
        }
    }
}

/// Finds the desk through a scanned code or an opened link.
private struct ConnectPage: View {
    let link: PairingOffer?
    let skipTitle: String
    let skip: () -> Void
    let paired: () -> Void

    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var peer: PeerLink
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var phase
    @State private var camera = Scanner.access
    @State private var connecting = false
    @State private var problem: String?
    @State private var attempted: PairingOffer?
    /// Where the current code came from. Links need a yes first.
    @State private var confirming: PairingOffer?

    var body: some View {
        Group {
            if let offer = confirming { confirm(offer) } else { scan }
        }
        .onAppear { if confirming == nil, attempted == nil { confirming = link } }
        .onChange(of: phase) { camera = Scanner.access }
        .navigationBarBackButtonHidden(connecting)
    }

    private func confirm(_ offer: PairingOffer) -> some View {
        PhonePage(title: "Pair with “\(offer.name)”?") {
            Text("Only continue if this link came from your own desk iPhone. A paired desk can send things here and can ask to use your Claude key.")
                .foregroundStyle(Color.quiet)
            if let old = peer.peer {
                Card { Text("This replaces \(old.name)").font(.headline); Text("Items it sent stay here.").foregroundStyle(Color.quiet) }
            }
            if let relay = offer.relay { LabeledContent("Relay server", value: relay.hostLabel).foregroundStyle(Color.quiet) } else { sameWiFi }
            status
        } actions: {
            Button { connect(offer) } label: { if connecting { ProgressView().tint(.white) } else { Text(problem == nil ? "Pair" : "Try again") } }
                .buttonStyle(MainButton()).disabled(connecting).accessibilityIdentifier("confirm-pair")
            if problem != nil { Button("Scan a new code") { confirming = nil; problem = nil }.buttonStyle(QuietButton()).disabled(connecting) }
            Button("Cancel", action: skip).buttonStyle(QuietButton()).disabled(connecting)
        }
    }

    private var scan: some View {
        PhonePage(title: connecting ? "Pairing…" : "Scan the desk's code") {
            Text("On the desk iPhone, choose to use the key from your iPhone during setup, or open Settings → Pair iPhone.").foregroundStyle(Color.quiet)
            if problem == nil && !connecting { sameWiFi }
            if problem != nil || connecting { status } else {
                switch camera {
                case .ready: Scanner(found: scanned).frame(height: 300).clipShape(.rect(cornerRadius: 20)).accessibilityLabel("Camera, point it at the code")
                case .ask:
                    Card {
                        Label("The camera only looks for the code", systemImage: "camera").font(.headline)
                        Text("iOS will ask for camera access. No pictures are taken or kept.").foregroundStyle(Color.quiet)
                    }
                case .denied:
                    Card {
                        Text("Camera access is off").font(.headline)
                        Text("Turn it on to scan, or use Share code instead.").foregroundStyle(Color.quiet)
                    }
                case .missing:
                    Card { Text("No camera available").font(.headline); Text("Use Share code instead.").foregroundStyle(Color.quiet) }
                }
            }
            Text("Can't scan? Tap Share code on the desk and send it to this iPhone with AirDrop or Messages. Then open the link here, or copy it and paste.")
                .font(.subheadline).foregroundStyle(Color.quiet)
            PasteButton(payloadType: String.self) { values in
                let text = values.first ?? ""
                Task { @MainActor in pasted(text) }
            }
            .buttonBorderShape(.capsule).tint(Color.brandFill)
        } actions: {
            if problem != nil {
                Button("Scan again") { problem = nil }.buttonStyle(MainButton())
            } else if camera == .ask {
                Button("Use camera") { Task { await Scanner.ask(); camera = Scanner.access } }.buttonStyle(MainButton())
            } else if camera == .denied {
                Button("Open iPhone Settings") { openURL(URL(string: UIApplication.openSettingsURLString)!) }.buttonStyle(MainButton())
            }
            Button(skipTitle, action: skip).buttonStyle(QuietButton()).disabled(connecting)
        }
    }

    private var sameWiFi: some View {
        Text("Keep both iPhones on the same Wi-Fi. iOS will ask about your local network. Choose Allow, or this iPhone can't find the desk.").foregroundStyle(Color.quiet)
    }

    @ViewBuilder private var status: some View {
        if connecting {
            HStack(spacing: 12) { ProgressView(); Text("Connecting to your desk…") }
        } else if let problem {
            Card(tint: Color.red.opacity(0.12)) {
                Text(problem).accessibilityIdentifier("pair-problem")
                if problem == RelayError.localNetworkOff.message { LocalNetworkButton() }
                if let attempted, confirming == nil { Button("Try again") { connect(attempted) }.frame(minHeight: 44) }
            }
        }
    }

    private func scanned(_ text: String) {
        guard !connecting, problem == nil else { return }
        guard let offer = URL(string: text).flatMap(PairingOffer.init) else {
            problem = "That isn't a \(Brand.name) code. Scan the one on your desk iPhone."
            return
        }
        // Pointing the camera at a screen is a choice. Replacing a desk still needs a yes.
        if peer.isPaired { confirming = offer } else { connect(offer) }
    }

    private func pasted(_ text: String) {
        problem = nil
        guard let offer = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap(PairingOffer.init) else {
            problem = "That isn't a pairing link. Copy the whole link the desk shared."
            return
        }
        confirming = offer
    }

    private func connect(_ offer: PairingOffer) {
        attempted = offer
        problem = nil
        connecting = true
        Task {
            defer { connecting = false }
            do {
                try await peer.accept(offer)
                AccessibilityNotification.Announcement("Paired with \(offer.name)").post()
                paired()
            } catch { problem = (error as? RelayError ?? .wrongCode).message }
        }
    }
}

struct ShareKeyPage: View {
    let done: () -> Void
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var link: PeerLink
    @State private var adding = false
    @State private var sharing = false

    var body: some View {
        let hasKey = settings.services.contains(.claude)
        PhonePage(title: "Paired with \(link.peer?.name ?? "your desk")") {
            Text("Links, results and finished timers will arrive under From desk. Your lists stay the same on both.").foregroundStyle(Color.quiet)
            if hasKey {
                Text("Use your Claude key on the desk?").font(.title2.bold()).padding(.top, 8)
                Text("The key travels encrypted, so you don't have to type it there. Both phones will use your account. Unpairing removes it from the desk.")
                    .foregroundStyle(Color.quiet)
            } else {
                Text("This iPhone has no Claude key yet").font(.title2.bold()).padding(.top, 8)
                Text("Add one and it can also answer questions on your desk. We ask again before sharing it.").foregroundStyle(Color.quiet)
            }
        } actions: {
            if hasKey {
                Button("Share key") { answer { _ = await app.shareKey() } }.buttonStyle(MainButton()).disabled(sharing).accessibilityIdentifier("share-key")
            } else {
                Button("Add Claude key") { adding = true }.buttonStyle(MainButton())
            }
            Button("Not now") { answer { await link.send(.noKey(declined: hasKey)) } }.buttonStyle(QuietButton()).disabled(sharing)
        }
        .navigationBarBackButtonHidden()
        .onAppear { if !hasKey { Task { await link.send(.noKey(declined: false)) } } }
        .sheet(isPresented: $adding) {
            NavigationStack {
                PhonePage(title: "Connect Claude") {
                    Text("Create a key in the Anthropic console, then paste it here. Your questions will be sent to Anthropic, and you pay them for what you use.").foregroundStyle(Color.quiet)
                    Link("Open the Anthropic console", destination: AppSettings.Service.claude.keysPage).frame(minHeight: 44)
                    KeyField(service: .claude) { settings.allowsClaude = true; adding = false }
                } actions: { Button("Cancel") { adding = false }.buttonStyle(QuietButton()) }
            }
        }
    }

    private func answer(_ work: @escaping () async -> Void) {
        sharing = true
        Task { await work(); sharing = false; done() }
    }
}

private struct NotificationsPage: View {
    let done: () -> Void
    @EnvironmentObject private var app: AppModel

    var body: some View {
        PhonePage(title: "Know when something arrives") {
            Text("\(Brand.name) can notify you when your desk sends a link or a timer ends. The alert never shows what was sent.").foregroundStyle(Color.quiet)
            Card { Text(Brand.name).font(.headline); Text("Your desk sent something. Open to see it.") }.accessibilityElement(children: .combine)
        } actions: {
            Button("Turn on notifications") { Task { await app.askForNotifications(); done() } }.buttonStyle(MainButton())
            Button("Not now", action: done).buttonStyle(QuietButton())
        }
        .navigationBarBackButtonHidden()
    }
}
