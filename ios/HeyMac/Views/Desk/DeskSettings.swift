import SwiftUI

struct DeskSettings: View {
    enum Page: Hashable { case claude, search, voice, memory, layout, night, alarms, area, pairing, phone, relay, privacy, role, about, delete }
    let assistant: AssistantViewModel
    let close: () -> Void
    @State private var path: [Page]
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var link: PeerLink
    @EnvironmentObject private var app: AppModel

    init(start: Page?, assistant: AssistantViewModel, close: @escaping () -> Void) {
        self.assistant = assistant
        self.close = close
        _path = State(initialValue: start.map { [$0] } ?? [])
    }

    var body: some View {
        NavigationStack(path: $path) {
            Form {
                if let name = link.endedBy {
                    Section { Text("\(name) ended the pairing. If it shared a Claude key, that is gone too."); Button("Pair again") { link.endedBy = nil; path = [.pairing] } }
                }
                if let date = AppExpiry.date, AppExpiry.isSoon(date) { Section { ExpiryNote(whose: "This app", date: date) } }
                Section("Assistant") {
                    row("Claude", settings.claudeReady ? "Connected" : settings.services.contains(.claude) ? "Off" : "No key", .claude)
                    row("Web search", settings.services.contains(.tavily) ? "On" : "Off", .search)
                    row("Voice", settings.services.contains(.openai) ? "OpenAI" : "On this iPhone", .voice)
                    row("Memory and lists", "", .memory)
                }
                Section("Everyday iPhone") {
                    if let peer = link.peer { row(peer.name, link.advice(.desk) == nil ? "Paired" : link.label(.desk), .phone) } else { row("Pair iPhone", "", .pairing) }
                    row("Away from home", settings.relay?.hostLabel ?? "Off", .relay)
                }
                Section("This desk") {
                    row("Layout", settings.layout == .shell ? "Printed iMac" : "Stand", .layout)
                    row("Alarms", "", .alarms)
                    row("Night", settings.dimsAtNight ? "Dim" : "Off", .night)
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
        NavigationLink(value: page) {
            // An empty value leaves VoiceOver with nothing to read.
            if value.isEmpty { Text(title) } else { LabeledContent(title, value: value) }
        }.accessibilityIdentifier("row-\(title)")
    }

    @ViewBuilder private func destination(_ page: Page) -> some View {
        switch page {
        case .claude: ClaudePage()
        case .search: ServicePage(service: .tavily)
        case .voice: VoicePage()
        case .memory: MemoryPage(keepsakes: app.keepsakes)
        case .layout: LayoutPage()
        case .night: NightPage()
        case .alarms: AlarmsPage(assistant: assistant)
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
                .background { Image(decorative: "G4Background").resizable().scaledToFill().ignoresSafeArea() }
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

private struct NightPage: View {
    @EnvironmentObject private var settings: AppSettings
    var body: some View {
        Form {
            Section {
                Toggle("Dim at night", isOn: $settings.dimsAtNight).tint(Color.brandFill)
                if settings.dimsAtNight {
                    DatePicker("From", selection: time(\.from), displayedComponents: .hourAndMinute)
                    DatePicker("To", selection: time(\.to), displayedComponents: .hourAndMinute)
                }
            } footer: { Group {
                Text("The face rests in the dark and speaks softly. It still listens, and wakes up when you talk to it or touch it. Alarms and timers stay loud.")
            }.foregroundStyle(Color.quiet) }
        }
        .navigationTitle("Night").navigationBarTitleDisplayMode(.inline)
    }

    private func time(_ part: WritableKeyPath<NightHours, Int>) -> Binding<Date> {
        let midnight = Calendar.current.startOfDay(for: Date())
        return Binding {
            Calendar.current.date(bySettingHour: settings.night[keyPath: part] / 60, minute: settings.night[keyPath: part] % 60, second: 0, of: midnight) ?? midnight
        } set: {
            let parts = Calendar.current.dateComponents([.hour, .minute], from: $0)
            settings.night[keyPath: part] = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        }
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
                LabeledContent("Status", value: link.label(.desk))
                LabeledContent("Connects by", value: link.peer?.relay?.hostLabel ?? "Wi-Fi")
                if link.status == .blocked { LocalNetworkButton() }
            } footer: { Group {
                Text(link.advice(.desk) ?? "Say “Send me that” after a search to send links there.")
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

private struct AlarmsPage: View {
    @ObservedObject var assistant: AssistantViewModel
    var body: some View {
        Form {
            Section {
                ForEach(assistant.alarmItems.sorted { $0.next < $1.next }) { alarm in
                    HStack {
                        Text(Abilities.clock(alarm.next)).font(.title3.monospacedDigit())
                        Text(alarm.days.isEmpty ? alarm.next.formatted(.relative(presentation: .named)) : alarm.spokenDays).foregroundStyle(Color.quiet)
                        Spacer()
                        Button("Delete", systemImage: "trash", role: .destructive) { assistant.deleteAlarm(alarm) }
                            .labelStyle(.iconOnly).foregroundStyle(.red).frame(minWidth: 44, minHeight: 44)
                            .accessibilityLabel("Delete the \(Abilities.clock(alarm.next)) alarm")
                    }
                }
                if assistant.alarmItems.isEmpty { Text("No alarms.").foregroundStyle(Color.quiet) }
            } footer: { Text("Say “wake me on weekdays at 6:30”. Keep the desk open and plugged in, or you only get a notification.").foregroundStyle(Color.quiet) }
        }
        .buttonStyle(.borderless)
        .navigationTitle("Alarms").navigationBarTitleDisplayMode(.inline)
    }
}
