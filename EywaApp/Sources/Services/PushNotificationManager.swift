import Foundation
import Observation
import UserNotifications

#if os(macOS)
import AppKit
#else
import UIKit
#endif

@Observable
final class PushNotificationManager: NSObject, UNUserNotificationCenterDelegate {
    static let shared = PushNotificationManager()

    var authorizationStatus: UNAuthorizationStatus = .notDetermined
    var pushTokenBase64: String?
    var isPusherRegisteredOnServer: Bool = false
    var lastRegistrationError: String?

    var onPushTokenReceived: ((String) -> Void)?
    var onOpenRoomRequested: ((String) -> Void)?

    private override init() {
        super.init()
        UNUserNotificationCenter.current().delegate = self
    }

    func requestAuthorizationAndRegister() {
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .badge, .sound]) { [weak self] granted, error in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if let error {
                    self.lastRegistrationError = error.localizedDescription
                }
                await self.refreshAuthorizationStatus()
                if granted {
                    self.registerForRemoteNotifications()
                }
            }
        }
    }

    func refreshAuthorizationStatus() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        authorizationStatus = settings.authorizationStatus
    }

    func registerForRemoteNotifications() {
        #if os(macOS)
        NSApplication.shared.registerForRemoteNotifications()
        #else
        UIApplication.shared.registerForRemoteNotifications()
        #endif
    }

    func didRegisterForRemoteNotifications(deviceToken: Data) {
        let base64Token = deviceToken.base64EncodedString()
        pushTokenBase64 = base64Token
        lastRegistrationError = nil
        onPushTokenReceived?(base64Token)
    }

    func didFailToRegisterForRemoteNotifications(error: Error) {
        lastRegistrationError = error.localizedDescription
    }

    // MARK: - UNUserNotificationCenterDelegate

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound, .badge]
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let userInfo = response.notification.request.content.userInfo
        if let roomID = userInfo["room_id"] as? String {
            await MainActor.run {
                PushNotificationManager.shared.onOpenRoomRequested?(roomID)
            }
        }
    }
}

#if os(macOS)
final class EywaAppDelegate: NSObject, NSApplicationDelegate {
    func application(_ application: NSApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        PushNotificationManager.shared.didRegisterForRemoteNotifications(deviceToken: deviceToken)
    }

    func application(_ application: NSApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        PushNotificationManager.shared.didFailToRegisterForRemoteNotifications(error: error)
    }
}
#else
final class EywaAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        PushNotificationManager.shared.didRegisterForRemoteNotifications(deviceToken: deviceToken)
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        PushNotificationManager.shared.didFailToRegisterForRemoteNotifications(error: error)
    }
}
#endif
