import AVFoundation
import CoreImage.CIFilterBuiltins
import Speech
import SwiftUI

struct DeskSetup: View {
    private enum Step { case place, privacy, key, enterKey, pair, microphone, ready }
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var steps: [Step] = [.place]
    @State private var asking = false
    @State private var access = MicrophoneAccess.current

    var body: some View {
        // The phone may already sit in the shell, so setup always fits the opening.
        DeskStage(layout: .shell) {
            switch steps.last! {
            case .place: place
            case .privacy: privacy
            case .key: key
            case .enterKey:
                DeskPage(title: "Claude key", back: back) { DeskKeyEntry { go(.microphone) } }
            case .pair: DeskPairing(cancel: back) { go(.microphone) }
            case .microphone: microphone
            case .ready: ready
            }
        }
    }

    private func go(_ step: Step) { steps.append(step) }
    private func back() { if steps.count > 1 { steps.removeLast() } else { settings.role = nil } }

    private var place: some View {
        DeskPage(title: "Where will it sit?", back: back) {
            HStack(alignment: .top, spacing: 12) {
                option("In the printed iMac", "Keeps everything inside the opening.", .shell)
                option("On a regular stand", "Uses the whole screen, with mute and settings always visible.", .stand)
            }
            .fixedSize(horizontal: false, vertical: true)
            Button("Continue") { go(.privacy) }.buttonStyle(DeskButton(main: true))
        }
    }

    private func option(_ title: String, _ text: String, _ layout: AppSettings.Layout) -> some View {
        let chosen = settings.layout == layout
        return Button { settings.layout = layout } label: {
            VStack(alignment: .leading, spacing: 4) {
                Label(title, systemImage: chosen ? "checkmark.circle.fill" : "circle").font(.headline)
                Text(text).font(.callout).multilineTextAlignment(.leading)
            }
            .padding(14).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(.black.opacity(chosen ? 0.5 : 0.3), in: .rect(cornerRadius: 14))
            .overlay { if chosen { RoundedRectangle(cornerRadius: 14).strokeBorder(.white, lineWidth: 2) } }
        }
        .buttonStyle(.plain).accessibilityAddTraits(chosen ? .isSelected : []).accessibilityIdentifier("layout-\(layout.rawValue)")
    }

    @ViewBuilder private var privacy: some View {
        if textSize.isAccessibilitySize {
            // Too tall for a card with fixed buttons, so the whole page scrolls.
            DeskPage(title: "Where your words go", back: back) {
                DeskRecipients().deskCard()
                policyLink
                consentButtons
            }
        } else {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    DeskHeading("Where your words go", back)
                    Spacer()
                    policyLink
                }
                ScrollView { DeskRecipients() }
                    .scrollBounceBehavior(.basedOnSize).deskCard().scrollIndicators(.visible)
                consentButtons
            }
        }
    }

    private var policyLink: some View {
        Link("Privacy policy", destination: Brand.privacyPolicy).font(.callout.bold()).foregroundStyle(.white).underline().frame(minHeight: 44)
    }

    private var consentButtons: some View {
        HStack(spacing: 12) {
            Button("Not now") { settings.allowsClaude = false; go(.microphone) }.buttonStyle(DeskButton())
            Button("Allow sending to Claude") { settings.allowsClaude = true; go(settings.services.contains(.claude) ? .microphone : .key) }
                .buttonStyle(DeskButton(main: true)).accessibilityIdentifier("allow")
        }
    }

    private var key: some View {
        DeskPage(title: "Connect Claude", back: back) {
            Text("Answers need an API key, a password for your own Anthropic account. You pay Anthropic for what you use. Timers and places work without one.").font(.body)
            // Pairing comes first only when there is a relay to pair through.
            if settings.relay != nil {
                Button("Use the key from my iPhone") { go(.pair) }.buttonStyle(DeskButton(main: true))
                HStack(spacing: 12) {
                    Button("Enter a key here") { go(.enterKey) }.buttonStyle(DeskButton())
                    Button("Later") { go(.microphone) }.buttonStyle(DeskButton())
                }
            } else {
                HStack(spacing: 12) {
                    Button("Enter a key here") { go(.enterKey) }.buttonStyle(DeskButton(main: true))
                    Button("Later") { go(.microphone) }.buttonStyle(DeskButton())
                }
                Button("Use the key from my iPhone (needs a relay server)") { go(.pair) }.buttonStyle(DeskButton())
            }
        }
    }

    private var microphone: some View {
        DeskPage(title: "Let \(Brand.name) hear you", back: back) {
            Text("iOS will ask twice: for the microphone, and for speech recognition to turn your words into text.").font(.title3)
            Text("It listens for “\(Brand.name)” while the app is open. Only what follows is sent for an answer. If this iPhone can't recognize speech by itself, Apple receives the audio, also while it waits.").font(.body)
            HStack(spacing: 12) {
                Button("Not now") { go(.ready) }.buttonStyle(DeskButton())
                Button("Continue") {
                    asking = true
                    Task { access = await MicrophoneAccess.ask(); asking = false; go(.ready) }
                }
                .buttonStyle(DeskButton(main: true)).disabled(asking)
            }
        }
    }

    private var ready: some View {
        HStack(spacing: 20) {
            DeskFace().frame(width: 190, height: 190)
            DeskPage(title: access == .granted ? "Ready" : "\(Brand.name) can't hear you yet") {
                if access == .granted {
                    Text("Say “\(Brand.name)”, or tap the face.\nTry “Set a pasta timer for nine minutes.”\n"
                         + (settings.layout == .shell ? "Tap beside the face for mute and settings." : "Mute and settings are on the right."))
                        .font(.title3)
                    if !settings.claudeReady { Text("Claude isn't connected. Timers and places work.").font(.title3) }
                    Button("Start") { settings.isSetUp = true }.buttonStyle(DeskButton(main: true)).accessibilityIdentifier("start")
                } else {
                    Text(access == .unasked ? "It needs the microphone and speech recognition to answer or set timers." : "Turn on Microphone and Speech Recognition for \(Brand.name) in iPhone Settings.").font(.title3)
                    if access == .unasked {
                        Button("Turn on") { Task { access = await MicrophoneAccess.ask() } }.buttonStyle(DeskButton(main: true))
                    } else { SystemSettingsButton() }
                    Button("Continue anyway") { settings.isSetUp = true }.buttonStyle(DeskButton()).accessibilityIdentifier("start")
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in access = .current }
    }
}

struct SystemSettingsButton: View {
    @Environment(\.openURL) private var openURL
    var body: some View {
        Button("Open iPhone Settings") { openURL(URL(string: UIApplication.openSettingsURLString)!) }.buttonStyle(DeskButton(main: true))
    }
}

struct DeskHeading: View {
    let title: String
    let back: () -> Void
    init(_ title: String, _ back: @escaping () -> Void) { (self.title, self.back) = (title, back) }
    var body: some View {
        HStack(spacing: 12) {
            Button("Back", systemImage: "chevron.left", action: back).buttonStyle(DeskButton(wide: false)).accessibilityIdentifier("back")
            Text(title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
        }
    }
}

enum MicrophoneAccess {
    case granted, unasked, noMicrophone, noSpeech

    static var current: MicrophoneAccess {
        #if DEBUG
        if Launch.has("hears") { return .granted }
        if Launch.has("deaf") { return .noMicrophone }
        #endif
        let microphone = AVAudioApplication.shared.recordPermission, speech = SFSpeechRecognizer.authorizationStatus()
        if microphone == .denied { return .noMicrophone }
        if speech == .denied || speech == .restricted { return .noSpeech }
        return microphone == .granted && speech == .authorized ? .granted : .unasked
    }

    static func ask() async -> MicrophoneAccess {
        #if DEBUG
        if Launch.has("deaf") { return current }
        #endif
        guard await AVAudioApplication.requestRecordPermission() else { return current }
        await withCheckedContinuation { done in SFSpeechRecognizer.requestAuthorization { _ in done.resume() } }
        return current
    }
}

/// Shows a code, waits for the phone, then for its answer about the key.
struct DeskPairing: View {
    let cancel: () -> Void
    let done: () -> Void
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var link: PeerLink
    @State private var unreachable = false
    @State private var changingRelay = false
    @State private var enteringKey = false
    @State private var attempt = 0

    var body: some View {
        Group {
            if link.isPaired { paired } else if changingRelay || settings.relay == nil { relay } else if unreachable { problem } else { code }
        }
        .task(id: attempt) { await makeCode() }
        .onDisappear { if !link.isPaired { link.cancelCode() } }
    }

    private func makeCode() async {
        guard !link.isPaired, let relay = settings.relay else { return }
        app.keyAnswer = .waiting
        unreachable = false
        do { try await link.makeCode(relay: relay) } catch { if !Task.isCancelled { unreachable = true } }
    }

    private var relay: some View {
        DeskPage(title: "Relay server", back: { if changingRelay { changingRelay = false } else { cancel() } }) {
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 10) {
                    RelayField { settings.relay = $0; changingRelay = false; attempt += 1 }.deskCard()
                    Text("Your two iPhones reach each other through a relay, a small server you or a friend runs. It can't read the messages.").font(.callout)
                }
                GuideCode(url: Brand.relayGuide, text: "How to set one up")
            }
            if !changingRelay { Button("Continue without pairing", action: cancel).buttonStyle(DeskButton()) }
        }
    }

    private var problem: some View {
        DeskPage(title: "Can't reach the relay") {
            Text("\(settings.relay?.hostLabel ?? "") didn't answer. Pairing needs it. Timers and answers don't.").font(.title3).accessibilityIdentifier("relay-down")
            HStack(spacing: 12) {
                Button("Cancel", action: cancel).buttonStyle(DeskButton())
                Button("Change relay") { changingRelay = true }.buttonStyle(DeskButton())
                Button("Try again") { attempt += 1 }.buttonStyle(DeskButton(main: true))
            }
        }
    }

    private var code: some View {
        TimelineView(.periodic(from: .now, by: 1)) { time in
            let left = remaining(time.date)
            HStack(spacing: 22) {
                ZStack {
                    RoundedRectangle(cornerRadius: 16).fill(.white)
                    if let code = link.code, left > 0 {
                        QRCode(text: code.offer.url.absoluteString).padding(12)
                            .accessibilityElement().accessibilityLabel("Pairing code").accessibilityIdentifier("pairing-code")
                            #if DEBUG
                            .accessibilityValue(code.offer.url.absoluteString)
                            #endif
                    } else if link.code == nil { ProgressView().tint(.black) } else {
                        Image(systemName: "qrcode").font(.system(size: 90)).foregroundStyle(.gray)
                    }
                }
                .aspectRatio(1, contentMode: .fit).frame(maxHeight: 250)
                VStack(alignment: .leading, spacing: 10) {
                    if link.code != nil && left <= 0 {
                        Text("This code expired").font(.title2.bold())
                        Text("Codes last ten minutes so nobody else can use them.").font(.callout)
                        Button("New code") { attempt += 1 }.buttonStyle(DeskButton(main: true))
                    } else {
                        Text("Scan with your everyday iPhone").font(.title3.bold())
                        Text("Open \(Brand.name) there and pair your desk." + (left > 0 ? " Works for \(left / 60):\(String(format: "%02d", left % 60))." : ""))
                            .font(.callout.monospacedDigit())
                        HStack(spacing: 4) {
                            Text("Relay: \(settings.relay?.hostLabel ?? "")").font(.callout).lineLimit(1).truncationMode(.middle)
                            Button("Change") { link.cancelCode(); changingRelay = true }.font(.callout.bold()).underline()
                                .frame(minWidth: 44, minHeight: 44).contentShape(.rect)
                        }
                        if let code = link.code {
                            ShareLink(item: code.offer.url) { Text("Share code") }.buttonStyle(DeskButton())
                        }
                    }
                    Button("Cancel", action: cancel).buttonStyle(DeskButton())
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    private func remaining(_ now: Date) -> Int {
        #if DEBUG
        if Launch.has("expired") { return 0 }
        #endif
        return link.code.map { Int($0.expires.timeIntervalSince(now)) } ?? 0
    }

    private var paired: some View {
        HStack(spacing: 20) {
            DeskFace().frame(width: 180, height: 180)
            if enteringKey {
                DeskPage(title: "Claude key", back: { enteringKey = false }) { DeskKeyEntry(done: done) }
            } else {
                let connected = settings.claudeReady, received = settings.services.contains(.claude)
                DeskPage(title: connected ? "Claude is connected" : "Paired with \(link.peer?.name ?? "iPhone")") {
                    if connected {
                        Text("Paired with \(link.peer?.name ?? "iPhone").").font(.title3)
                        Button("Continue", action: done).buttonStyle(DeskButton(main: true)).accessibilityIdentifier("pairing-done")
                    } else {
                        Text(received ? "The key is saved. Turn on Claude in Settings to use it."
                             : app.keyAnswer == .missing ? "That iPhone has no Claude key yet. Add one there or here."
                             : app.keyAnswer == .declined ? "The key was not shared."
                             : "Answer the question about your Claude key on the iPhone.").font(.title3).accessibilityIdentifier("key-answer")
                        if !received && app.keyAnswer == .waiting {
                            HStack(spacing: 10) { ProgressView().tint(.white); Text("Waiting for your iPhone…").font(.headline) }
                        }
                        HStack(spacing: 12) {
                            if !received { Button("Enter a key here") { enteringKey = true }.buttonStyle(DeskButton()) }
                            Button(received ? "Continue" : "Continue without", action: done)
                                .buttonStyle(DeskButton(main: received || app.keyAnswer != .waiting)).accessibilityIdentifier("pairing-done")
                        }
                    }
                }
            }
        }
    }
}

/// Typing a key on the desk, with a way to make one on a better screen.
private struct DeskKeyEntry: View {
    let done: () -> Void
    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                KeyField(service: .claude, saved: done).deskCard()
                Text("Scan to make a key on another device, or tap the code to do it here. Copying across needs the same Apple Account on both. Add credit first, a Claude.ai plan doesn't count. The key stays in this iPhone's Keychain.")
                    .font(.callout)
            }
            GuideCode(url: AppSettings.Service.claude.keysPage, text: "Scan, or tap to open")
        }
    }
}

/// A page better read on another screen. Opens here when tapped.
private struct GuideCode: View {
    let url: URL
    let text: String
    var body: some View {
        Link(destination: url) {
            VStack(spacing: 6) {
                QRCode(text: url.absoluteString).frame(width: 96, height: 96).padding(8).background(.white, in: .rect(cornerRadius: 12))
                Text(text).font(.footnote.bold()).foregroundStyle(.white).multilineTextAlignment(.center).frame(width: 112)
            }
        }
        .accessibilityLabel(text)
    }
}

struct QRCode: View {
    let text: String
    var body: some View {
        if let image = Self.image(text) { Image(uiImage: image).interpolation(.none).resizable().scaledToFit() }
    }

    private static func image(_ text: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "L"
        guard let output = filter.outputImage, let image = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return UIImage(cgImage: image)
    }
}
