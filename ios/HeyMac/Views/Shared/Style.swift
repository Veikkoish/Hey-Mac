import SwiftUI

extension Color {
    /// Deep enough for white text on it, light enough to read on black.
    static let brand = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark
        ? UIColor(red: 0.45, green: 0.66, blue: 1, alpha: 1) : UIColor(red: 0.10, green: 0.36, blue: 0.74, alpha: 1) })
    /// Secondary text with more contrast than the system grey. People read costs and privacy in it.
    static let quiet = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 0.74, alpha: 1) : UIColor(white: 0.34, alpha: 1) })
    static let warning = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 1, green: 0.6, blue: 0.57, alpha: 1) : UIColor(red: 0.7, green: 0.05, blue: 0.05, alpha: 1) })
    static let brandFill = Color(red: 0.11, green: 0.37, blue: 0.75)
}

/// Full-width main action.
struct MainButton: ButtonStyle {
    var tint = Color.brandFill
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.headline).multilineTextAlignment(.center).foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: 50).padding(.horizontal, 12)
            .background(tint.opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.45), in: .rect(cornerRadius: 14))
    }
}

struct QuietButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.body.weight(.medium)).foregroundStyle(Color.brand)
            .frame(maxWidth: .infinity, minHeight: 44).contentShape(.rect).opacity(configuration.isPressed ? 0.6 : 1)
    }
}

/// Buttons on the blue desk background. White stands for the main action.
struct DeskButton: ButtonStyle {
    var main = false
    var wide = true
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        // Beyond this size a button's words would break in the middle. They are large already.
        configuration.label.font(.headline).multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.8)
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .foregroundStyle(main ? Color(red: 0.05, green: 0.2, blue: 0.45) : .white)
            .padding(.horizontal, wide ? 8 : 16).padding(.vertical, 6)
            .frame(maxWidth: wide ? .infinity : nil, minHeight: 48)
            .background(main ? AnyShapeStyle(.white) : AnyShapeStyle(.black.opacity(0.45)), in: .rect(cornerRadius: 14))
            .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.5)
    }
}

/// One screen of setup on the everyday iPhone. Actions sit within thumb reach.
struct PhonePage<Content: View, Actions: View>: View {
    let title: String
    @ViewBuilder let content: Content
    @ViewBuilder let actions: Actions
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        // Large text needs the whole screen, so the buttons follow what they are about.
        let inline = textSize.isAccessibilitySize
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(title).font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                content
                if inline { VStack(spacing: 8) { actions } }
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 16)
        }
        .background(Color(.systemGroupedBackground))
        .safeAreaInset(edge: .bottom) {
            if !inline {
                VStack(spacing: 4) { actions }
                    .padding(.horizontal, 20).padding(.vertical, 10).background(Color(.systemGroupedBackground))
            }
        }
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct Card<Content: View>: View {
    var tint: Color = Color(.secondarySystemGroupedBackground)
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 8) { content }
            .frame(maxWidth: .infinity, alignment: .leading).padding(16).background(tint, in: .rect(cornerRadius: 16))
    }
}

/// The G4 desktop behind everything on the desk. Content stays inside the
/// printed opening, or clear of the notch on a stand.
struct DeskStage<Content: View>: View {
    let layout: AppSettings.Layout
    @ViewBuilder let content: Content

    static func inset(_ size: CGSize, _ layout: AppSettings.Layout) -> EdgeInsets {
        // Disp-front.stl has a 123.6 × 59.2 mm opening. Leave additional
        // clearance for rounded corners, the notch and mounting tolerance.
        let x = layout == .shell ? size.width * 0.09 : 62, y = layout == .shell ? size.height * 0.09 : 22
        return EdgeInsets(top: y, leading: x, bottom: y, trailing: x)
    }

    var body: some View {
        GeometryReader { area in
            content.padding(Self.inset(area.size, layout)).frame(width: area.size.width, height: area.size.height)
        }
        .ignoresSafeArea(.container)
        .background { Image(decorative: "G4Background").resizable().scaledToFill().overlay(.black.opacity(0.3)).ignoresSafeArea() }
        .foregroundStyle(.white)
        .persistentSystemOverlays(.hidden)
        .statusBarHidden()
        .environment(\.colorScheme, .dark)
    }
}

/// A desk screen with a heading, scrolling only when large text needs it.
struct DeskPage<Content: View>: View {
    let title: String
    var back: (() -> Void)?
    @ViewBuilder let content: Content

    var body: some View {
        // One view either way: swapping it when the keyboard opens would drop the text being typed.
        ScrollView { page }
            .scrollBounceBehavior(.basedOnSize)
            .defaultScrollAnchor(.center, for: .alignment)
    }

    private var page: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                if let back {
                    Button("Back", systemImage: "chevron.left", action: back)
                        .buttonStyle(DeskButton(wide: false)).accessibilityIdentifier("back")
                }
                Text(title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
            }
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension RelayError {
    var message: String {
        switch self {
        case .expiredCode: "That code has expired. Tap New code on the desk, then scan again."
        case .usedCode: "Another iPhone already used that code. Make a new one on the desk."
        case .wrongCode: "That code isn't valid. Make a new one on the desk."
        case .ended: "That code is no longer valid. Make a new one on the desk."
        case .noDesk: "Can't find your desk. Keep its code on screen. Codes stop working after ten minutes, so tap New code there if yours is older. Both iPhones also need the same Wi-Fi, not a guest network."
        case .localNetworkOff: "iOS keeps \(Brand.name) off your local network, so it can't find the desk. Turn on Local Network for it in iPhone Settings."
        case .busy: "The relay is busy. Try again in a minute."
        case .notPaired, .unreachable: "Can't reach the relay, the server that connects your two iPhones. Check this iPhone's internet, that the server is running, and its address on the desk."
        }
    }
}

/// One wording for the state of the pairing, wherever it is shown.
extension PeerLink {
    var isDirect: Bool { peer != nil && peer?.relay == nil }

    func label(_ role: PeerRole) -> String {
        switch status {
        case .blocked: "Local network is off"
        case .unreachable: isDirect ? "Not nearby" : "Relay not reachable"
        case .idle, .connecting: "Connecting…"
        case .connected: peerOnline ? "Connected" : role == .companion ? "Desk is offline" : "Paired. Delivers when it's open"
        }
    }

    /// What to do about it, or nil when nothing is wrong.
    func advice(_ role: PeerRole) -> String? {
        switch status {
        case .blocked: "Turn on Local Network for \(Brand.name) in iPhone Settings, so your iPhones can find each other."
        case .unreachable where isDirect: "Your desk answers on the same Wi-Fi, while \(Brand.name) is open there. It keeps looking, and new items arrive when it's found."
        case .unreachable: role == .companion ? "The relay is the server that connects your two iPhones. Trying again by itself, and new items arrive when it's back."
            : "Trying again by itself. New items wait here and go out when the relay is back."
        default: nil
        }
    }
}

extension URL {
    /// host, and port if unusual. Enough to recognize a relay.
    var hostLabel: String { (host ?? absoluteString) + (port.map { ":\($0)" } ?? "") }
}

extension View {
    /// Fields and small print on the blue desktop.
    func deskCard() -> some View {
        padding(14).foregroundStyle(Color.black).environment(\.colorScheme, .light)
            .background(.white.opacity(0.93), in: .rect(cornerRadius: 14))
    }
}

/// Keeps white text readable where the wallpaper is light.
extension View {
    func deskShade() -> some View { padding(14).background(.black.opacity(0.35), in: .rect(cornerRadius: 18)) }
}

/// Animated only to show that something is happening.
struct DeskFace: View {
    var body: some View { ExpressiveFace(mouth: SpeechMouth(), pose: .smile, idleAmount: 0).blendMode(.screen).accessibilityHidden(true) }
}
