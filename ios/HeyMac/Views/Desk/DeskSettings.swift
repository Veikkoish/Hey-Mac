import SwiftUI

struct DeskSettings: View {
    enum Page: Hashable { case claude, search, voice, layout, area, pairing, phone, relay, privacy, role, about, delete }
    let close: () -> Void
    @State private var path: [Page]
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var link: PeerLink

    init(start: Page?, close: @escaping () -> Void) {
        self.close = close
        _path = State(initialValue: start.map { [$0] } ?? [])
    }

    var body: some View {
        NavigationStack(path: $path) {
            Form {
                if let name = link.endedBy {
                    Section { Text("\(name) ended the pairing. If it shared a Claude key, that is gone too."); Button("Pair again") { link.endedBy = nil; path = [.pairing] } }
                }
                Section("Assistant") {
                    row("Claude", settings.claudeReady ? "Connected" : settings.services.contains(.claude) ? "Off" : "No key", .claude)
                    row("Web search", settings.services.contains(.tavily) ? "On" : "Off", .search)
                    row("Voice", settings.services.contains(.openai) ? "OpenAI" : "On this iPhone", .voice)
                }
                Section("Everyday iPhone") {
                    if let peer = link.peer { row(peer.name, link.status == .unreachable ? "Relay not reachable" : "Paired", .phone) } else { row("Pair iPhone", "", .pairing) }
                    row("Relay server", settings.relay?.hostLabel ?? "Not set", .relay)
                }
                Section("This desk") {
                    row("Layout", settings.layout == .shell ? "Printed iMac" : "Stand", .layout)
                    row("Saved area", settings.deskArea ?? "None", .area)
                    row("Role", "Desk", .role)
                }
                Section {
                    row("Privacy", "", .privacy)
                    row("About", "", .about)
                    NavigationLink(value: Page.delete) { Text("Delete my data").foregroundStyle(.red) }.accessibilityIdentifier("row-Delete")
                }
            }
            .navigationTitle("Settings").navigationBarTitleDisplayMode(.inline)
            .toolbar { done }
            .navigationDestination(for: Page.self) { page in destination(page).toolbar { done } }
        }
    }

    private var done: some ToolbarContent {
        ToolbarItem(placement: .confirmationAction) { Button("Done", action: close).accessibilityIdentifier("settings-done") }
    }

    private func row(_ title: String, _ value: String, _ page: Page) -> some View {
        NavigationLink(value: page) { LabeledContent(title, value: value) }.accessibilityIdentifier("row-\(title)")
    }

    @ViewBuilder private func destination(_ page: Page) -> some View {
        switch page {
        case .claude: ClaudePage()
        case .search: ServicePage(service: .tavily)
        case .voice: VoicePage()
        case .layout: LayoutPage()
        case .area: AreaPage()
        case .relay: RelayPage()
        case .privacy: PrivacyPage(role: .desk)
        case .role: RolePage()
        case .about: AboutPage()
        case .delete: DeletePage()
        case .phone: PhonePairPage { path = [] }
        case .pairing:
            DeskPairing(cancel: { path = [] }, done: { path = [] })
                .foregroundStyle(.white).padding(.horizontal, 18).padding(.vertical, 8).frame(maxWidth: .infinity, maxHeight: .infinity)
                .background { Image("G4Background").resizable().scaledToFill().ignoresSafeArea() }
                .navigationBarBackButtonHidden().toolbarVisibility(.hidden, for: .navigationBar)
        }
    }
}

private struct LayoutPage: View {
    @EnvironmentObject private var settings: AppSettings
    var body: some View {
        Form {
            Picker("Layout", selection: $settings.layout) {
                Text("In the printed iMac").tag(AppSettings.Layout.shell)
                Text("On a regular stand").tag(AppSettings.Layout.stand)
            }
            .pickerStyle(.inline).labelsHidden()
            Section {} footer: { Group { Text("The printed iMac covers the edges of the screen, so everything stays inside its opening. A stand uses the whole screen and always shows mute and settings.") }.foregroundStyle(Color.quiet) }
        }
        .navigationTitle("Layout").navigationBarTitleDisplayMode(.inline)
    }
}

private struct AreaPage: View {
    @EnvironmentObject private var settings: AppSettings
    @State private var area = ""
    var body: some View {
        Form {
            Section {
                TextField("Town or neighborhood", text: $area).submitLabel(.done).onSubmit(save).accessibilityIdentifier("area")
                Button("Save", action: save).disabled(area.trimmingCharacters(in: .whitespaces).isEmpty)
                if settings.deskArea != nil { Button("Forget", role: .destructive) { settings.deskArea = nil; area = "" } }
            } footer: { Group {
                Text("Used for “near me” so the desk doesn't need your location. You can also say “Set my desk area to Kallio.”")
            }.foregroundStyle(Color.quiet) }
        }
        .navigationTitle("Saved area").navigationBarTitleDisplayMode(.inline)
        .onAppear { area = settings.deskArea ?? "" }
    }

    private func save() {
        let clean = area.trimmingCharacters(in: .whitespacesAndNewlines)
        if !clean.isEmpty { settings.deskArea = String(clean.prefix(80)) }
    }
}

private struct PhonePairPage: View {
    let gone: () -> Void
    @EnvironmentObject private var link: PeerLink
    @EnvironmentObject private var settings: AppSettings
    @State private var confirming = false

    var body: some View {
        Form {
            Section {
                LabeledContent("Status", value: link.status == .unreachable ? "Relay not reachable" : link.peerOnline ? "Connected" : "Paired. Delivers when it's open")
                LabeledContent("Relay", value: link.peer?.relay.hostLabel ?? "")
            } footer: { Group {
                Text(link.status == .unreachable ? "Trying again by itself. New items wait here and go out when the relay is back." : "Say “Send me that” after a search to send links there.")
            }.foregroundStyle(Color.quiet) }
            Section { Button("Unpair", role: .destructive) { confirming = true } }
        }
        .navigationTitle(link.peer?.name ?? "iPhone").navigationBarTitleDisplayMode(.inline)
        .alert("Unpair this iPhone?", isPresented: $confirming) {
            Button("Unpair", role: .destructive) { Task { await link.unpair(); gone() } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Links and finished timers stop arriving there. A Claude key it shared is removed from this desk.") }
    }
}
