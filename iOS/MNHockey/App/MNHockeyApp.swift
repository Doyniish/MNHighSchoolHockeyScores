import SwiftUI
import UIKit
import UserNotifications

@main
struct MNHockeyApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var appState = AppState.shared
    @State private var liveActivities = LiveActivityManager.shared

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(appState)
                .environment(liveActivities)
                .preferredColorScheme(.dark)
                .tint(Theme.ice)
                .onOpenURL { appState.handle(url: $0) }
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        Task { @MainActor in
            AppState.shared.syncDevice()
            await Self.requestPushIfAuthorized()
        }
        return true
    }

    /// Asks for notification permission once the user has a favorite (so the prompt has context).
    @MainActor
    static func requestPushIfAuthorized(prompt: Bool = false) async {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            UIApplication.shared.registerForRemoteNotifications()
        case .notDetermined where prompt:
            if (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) == true {
                UIApplication.shared.registerForRemoteNotifications()
            }
        default:
            break
        }
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        let hex = deviceToken.hexString
        Task { @MainActor in AppState.shared.deviceToken = hex }
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: any Error) {
        print("Push registration failed: \(error.localizedDescription)")
    }

    // Show goal alerts as banners even while the app is open.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification)
        async -> UNNotificationPresentationOptions {
        [.banner, .sound, .list]
    }

    // Tapping a goal/final alert opens that game.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        if let gameId = response.notification.request.content.userInfo["gameId"] as? String {
            await MainActor.run {
                AppState.shared.selectedTab = .scores
                AppState.shared.pendingGameId = gameId
            }
        }
    }
}
