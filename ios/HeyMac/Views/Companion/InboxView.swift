import SwiftUI

struct InboxView: View {
    @ObservedObject var store: Saved<InboxItem>
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var link: PeerLink
    @Environment(\.openURL) private var openURL
    @State private var pairing = false

    var body: some View {
        NavigationStack {
            Group {
                if store.items.isEmpty && !link.isPaired && link.endedBy == nil {
                    ContentUnavailableView {
                        Label("Nothing paired yet", systemImage: "iphone.and.arrow.forward.inward")
                    } description: {
                        Text("Set up another iPhone as your desk, then ask it to “send me that”. Links and finished timers land here.").foregroundStyle(Color.quiet)
                    } actions: { Button("Pair desk") { pairing = true }.buttonStyle(MainButton()).frame(maxWidth: 280) }
                } else { list }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity).background(Color(.systemGroupedBackground))
            .navigationTitle("From desk")
        }
        .sheet(isPresented: $pairing) { PairSheet() }
        .onAppear { markRead() }
        .onChange(of: store.items.count) { if app.tab == .inbox { markRead() } }
        .onChange(of: app.tab) { if app.tab == .inbox { markRead() } }
    }

    private var list: some View {
        List {
            Section {
                if let peer = link.peer {
                    HStack {
                        Text(peer.name)
                        Spacer()
                        Text(link.status == .unreachable ? "Can't reach the relay" : link.status == .connected ? (link.peerOnline ? "Connected" : "Desk is offline") : "Connecting…").foregroundStyle(Color.quiet)
                    }
                    .accessibilityElement(children: .combine).accessibilityIdentifier("desk-status")
                    if link.status == .unreachable { Text("That's the server that connects your two iPhones. Trying again by itself, and new items arrive when it's back.").font(.subheadline).foregroundStyle(Color.quiet) }
                    switch app.notifications {
                    case .denied:
                        HStack { Text("Notifications are off").foregroundStyle(Color.quiet); Spacer(); Button("Open Settings") { openURL(URL(string: UIApplication.openNotificationSettingsURLString)!) } }
                    case .notDetermined:
                        HStack { Text("Know when something arrives").foregroundStyle(Color.quiet); Spacer(); Button("Turn on") { Task { await app.askForNotifications() } } }
                    default:
                        if link.pushAvailable == false { Text("This relay can't notify you. Items appear when you open the app.").font(.subheadline).foregroundStyle(Color.quiet) }
                    }
                } else if let name = link.endedBy {
                    Text("\(name) ended the pairing").font(.headline)
                    Text("Everything it sent is still here.").foregroundStyle(Color.quiet)
                    Button("Pair again") { pairing = true }
                } else { Button("Pair desk") { pairing = true } }
            }
            if store.items.isEmpty && link.isPaired {
                Text("Nothing yet. After a search on the desk, say “send me that”.").foregroundStyle(Color.quiet)
            }
            ForEach(store.items) { entry in
                Section {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(alignment: .firstTextBaseline) {
                            Label { Text(entry.item.title).font(.headline) } icon: {
                                if entry.item.kind == .timer { Image(systemName: "timer").foregroundStyle(Color.brand) }
                            }
                            .labelStyle(OptionalIcon(show: entry.item.kind == .timer))
                            Spacer()
                            Text(entry.item.date.short).font(.subheadline).foregroundStyle(Color.quiet)
                        }
                        if !entry.item.text.isEmpty { Text(entry.item.text).textSelection(.enabled) }
                        Links(links: entry.item.safeLinks)
                    }
                    .buttonStyle(.borderless)
                }
                .swipeActions { Button("Delete", systemImage: "trash", role: .destructive) { store.items.removeAll { $0.id == entry.id } } }
            }
        }
        .listSectionSpacing(12)
    }

    private func markRead() {
        guard store.items.contains(where: { !$0.isRead }) else { return }
        store.items = store.items.map { InboxItem(item: $0.item, isRead: true) }
    }
}

private struct OptionalIcon: LabelStyle {
    let show: Bool
    func makeBody(configuration: Configuration) -> some View { HStack(spacing: 8) { if show { configuration.icon }; configuration.title } }
}

struct PairSheet: View {
    var offer: PairingOffer?
    @EnvironmentObject private var link: PeerLink
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack { PairingFlow(offer: offer, skipTitle: "Cancel", skip: close, done: close).safeAreaPadding(.top, 12) }
            .interactiveDismissDisabled()
    }
    private func close() { if link.isPaired { link.endedBy = nil }; dismiss() }
}

struct CompanionSettings: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var link: PeerLink
    @Environment(\.openURL) private var openURL
    @State private var pairing = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Assistant") {
                    NavigationLink { ClaudePage() } label: { LabeledContent("Claude", value: settings.claudeReady ? "Connected" : settings.services.contains(.claude) ? "Off" : "No key") }
                    NavigationLink { ServicePage(service: .tavily) } label: { LabeledContent("Web search", value: settings.services.contains(.tavily) ? "On" : "Off") }
                }
                Section("Desk") {
                    if let peer = link.peer {
                        NavigationLink { DeskPairPage() } label: { LabeledContent(peer.name, value: link.status == .unreachable ? "Relay not reachable" : "Paired") }
                        Button {
                            if app.notifications == .notDetermined { Task { await app.askForNotifications() } } else { openURL(URL(string: UIApplication.openNotificationSettingsURLString)!) }
                        } label: { LabeledContent("Notifications") {
                            HStack { Text(app.notifications == .authorized ? "On" : "Off"); Image(systemName: "arrow.up.right").font(.footnote) }
                        }
                        .foregroundStyle(Color(.label)) }
                    } else { Button("Pair desk") { pairing = true } }
                }
                Section("This iPhone") {
                    NavigationLink { RolePage() } label: { LabeledContent("Role", value: "Everyday iPhone") }
                    NavigationLink("Privacy") { PrivacyPage(role: .companion) }
                    NavigationLink("About") { AboutPage() }
                }
                Section { NavigationLink { DeletePage() } label: { Text("Delete my data").foregroundStyle(.red) } }
            }
            .navigationTitle("Settings")
        }
        .sheet(isPresented: $pairing) { PairSheet() }
    }
}

private struct DeskPairPage: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var link: PeerLink
    @Environment(\.dismiss) private var dismiss
    @State private var confirming = false
    @State private var sharing = false
    @State private var shared: String?

    var body: some View {
        Form {
            Section {
                LabeledContent("Status", value: link.status == .unreachable ? "Relay not reachable" : link.peerOnline ? "Connected" : "Desk is offline")
                LabeledContent("Relay", value: link.peer?.relay.hostLabel ?? "")
            }
            Section {
                Button("Share Claude key") { sharing = true }.disabled(!settings.services.contains(.claude))
                if let shared { Text(shared).foregroundStyle(Color.quiet) }
            } footer: { Group { Text(settings.services.contains(.claude) ? "Lets the desk use your Claude account." : "Add a key under Claude first.") }.foregroundStyle(Color.quiet) }
            Section { Button("Unpair", role: .destructive) { confirming = true } } footer: { Group {
                Text("Stops new items on both iPhones and removes a key you shared from the desk. Items already here stay.")
            }.foregroundStyle(Color.quiet) }
        }
        .navigationTitle(link.peer?.name ?? "Desk").navigationBarTitleDisplayMode(.inline)
        .alert("Share your Claude key with \(link.peer?.name ?? "the desk")?", isPresented: $sharing) {
            Button("Share key") { Task { shared = await app.shareKey() == .sent ? "Key sent." : "The key will be sent when the relay is reachable." } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("It travels encrypted. Both phones will use your account.") }
        .alert("Unpair this desk?", isPresented: $confirming) {
            Button("Unpair", role: .destructive) { Task { await link.unpair(); dismiss() } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("A key you shared is removed when the desk is next online. If you no longer have the desk, delete the key in the Anthropic console.") }
    }
}
