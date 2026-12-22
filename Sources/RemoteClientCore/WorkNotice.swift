import Foundation
import RemoteKit
import UserNotifications

/// Shows a notification on this device when a long job on the Mac has finished.
public final class WorkNotice: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    public static let shared = WorkNotice()

    public static func text(seconds: Int) -> String {
        L("The heavy job on your Mac is done. It took \(DurationText.short(TimeInterval(seconds))).")
    }

    public func post(seconds: Int) {
        // Without a bundle (swift run) there is no notification centre to talk to.
        guard Bundle.main.bundleIdentifier != nil else { return }
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = "Remote Mac"
            content.body = Self.text(seconds: seconds)
            content.sound = .default
            center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
        }
    }

    /// The session is usually on screen when this arrives; show the banner anyway.
    public func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                       withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }
}
