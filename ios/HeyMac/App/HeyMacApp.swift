import SwiftUI

@main
struct HeyMacApp: App {
    @UIApplicationDelegateAdaptor private var delegate: AppDelegate
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(delegate.app)
                .environmentObject(delegate.app.settings)
                .environmentObject(delegate.app.link)
                .onOpenURL { delegate.app.open($0) }
                .onChange(of: phase, initial: true) { _, phase in delegate.app.setActive(phase == .active) }
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        Group {
            switch (settings.isSetUp, settings.role) {
            case (true, .desk): DeskView(app: app)
            case (true, .companion): CompanionView()
            case (_, .desk): DeskSetup()
            case (_, .companion): CompanionSetup()
            case (_, nil): RolePicker()
            }
        }
        .tint(Color.brand)
        .sheet(item: $app.offer) { PairSheet(offer: $0) }
        .onChange(of: settings.role, initial: true) { _, role in Orientation.apply(role) }
        .alert("This link needs your everyday iPhone", isPresented: $app.wrongRoleLink) {} message: {
            Text("A pairing code from a desk opens on the iPhone you use for chat and notifications.")
        }
        .alert("That pairing link isn't complete", isPresented: $app.badLink) {} message: {
            Text("Share the code again from the desk.")
        }
    }
}

/// The desk is landscape, the companion portrait. Before choosing, both work.
enum Orientation {
    static func mask(_ role: PeerRole?) -> UIInterfaceOrientationMask {
        switch role {
        case .desk: .landscape
        case .companion: .portrait
        case nil: .allButUpsideDown
        }
    }

    static func apply(_ role: PeerRole?) {
        // The desk is on all day. Let the everyday phone sleep as usual.
        UIApplication.shared.isIdleTimerDisabled = role == .desk
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            scene.keyWindow?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
            if role != nil { scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask(role))) { _ in } }
        }
    }
}
