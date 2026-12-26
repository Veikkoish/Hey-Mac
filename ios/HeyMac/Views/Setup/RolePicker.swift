import SwiftUI

/// First screen. The phone may be in a hand or already on a stand.
struct RolePicker: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.verticalSizeClass) private var height

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Welcome to \(Brand.name)").font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                Text("How will you use this iPhone? You can change this later in Settings.").foregroundStyle(Color.quiet)
                let layout = height == .compact ? AnyLayout(HStackLayout(alignment: .top, spacing: 12)) : AnyLayout(VStackLayout(spacing: 12))
                layout {
                    choice("My everyday iPhone", "Chat, see past chats, and get links and timers from your desk.", "iphone", .companion)
                    choice("On my desk", "A face you talk to. Say “Hey Mac” for answers and timers. Works in the printed iMac or on a stand.", "face.smiling", .desk)
                }
            }
            .padding(20)
        }
        .background(Color(.systemGroupedBackground))
    }

    private func choice(_ title: String, _ text: String, _ icon: String, _ role: PeerRole) -> some View {
        Button {
            app.choose(role)
        } label: {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: icon).font(.title2).frame(width: 32).foregroundStyle(Color.brand)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.headline).foregroundStyle(Color(.label))
                    Text(text).font(.subheadline).foregroundStyle(Color.quiet).multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
            }
            .padding(16).frame(maxHeight: .infinity, alignment: .top)
            .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 16))
        }
        .buttonStyle(.plain).accessibilityIdentifier("choose-\(role.rawValue)")
    }
}
