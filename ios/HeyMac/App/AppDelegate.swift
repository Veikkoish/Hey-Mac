import UIKit
import UserNotifications

/// The only place that owns notification callbacks, for both roles.
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    let app = AppModel()

    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        Orientation.mask(app.settings.role)
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken token: Data) {
        #if DEBUG
        let environment = "development"
        #else
        let environment = "production"
        #endif
        Task { await app.link.setPushToken(token.map { String(format: "%02x", $0) }.joined(), environment: environment) }
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        NSLog("[Push] Registration failed: %@", error.localizedDescription)
        app.pushFailed = true
    }

    // The app shows finished timers and new items itself while it is open.
    // Completion handlers, not async: UIKit throws if these end off the main thread.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
        withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) { done([]) }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
        withCompletionHandler done: @escaping () -> Void) {
        if !response.notification.request.identifier.hasPrefix("timer.") { app.tab = .inbox }
        done()
    }
}
