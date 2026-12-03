import Foundation
import UserNotifications
import Combine

/// Posts the "you've arrived" notification and routes its tap to `ActionRouter`.
///
/// iOS doesn't let apps place calls or send texts on their own, so the arrival is
/// a notification: one tap opens the call, or Messages with the text filled in.
@MainActor
final class NotificationService: NSObject, ObservableObject {
    static let shared = NotificationService()

    @Published private(set) var status: UNAuthorizationStatus = .notDetermined

    nonisolated static let callCategory = "OpenMyGate.call"
    nonisolated static let messageCategory = "OpenMyGate.message"
    nonisolated static let performAction = "OpenMyGate.perform"
    nonisolated static let actionKey = "action"

    private var center: UNUserNotificationCenter { .current() }

    func configure() {
        center.delegate = self
        let call = UNNotificationAction(
            identifier: Self.performAction,
            title: "Call now",
            options: [.foreground],
            icon: UNNotificationActionIcon(systemImageName: "phone.fill")
        )
        let message = UNNotificationAction(
            identifier: Self.performAction,
            title: "Send message",
            options: [.foreground],
            icon: UNNotificationActionIcon(systemImageName: "message.fill")
        )
        center.setNotificationCategories([
            UNNotificationCategory(identifier: Self.callCategory, actions: [call], intentIdentifiers: [], options: []),
            UNNotificationCategory(identifier: Self.messageCategory, actions: [message], intentIdentifiers: [], options: []),
        ])
        Task { await refreshStatus() }
    }

    func refreshStatus() async {
        status = await center.notificationSettings().authorizationStatus
    }

    @discardableResult
    func requestAuthorization() async -> Bool {
        let granted = (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
        await refreshStatus()
        return granted
    }

    func postArrival(for alert: ArrivalAlert) async {
        guard let destination = alert.destination, let recipient = alert.recipient else { return }

        let content = UNMutableNotificationContent()
        content.title = "You've arrived · \(destination.name)"
        switch alert.action {
        case .call:
            content.body = "Tap to call \(recipient.displayName)."
            content.categoryIdentifier = Self.callCategory
        case .message:
            content.body = "Tap to send “\(alert.trimmedMessage)” to \(recipient.displayName)."
            content.categoryIdentifier = Self.messageCategory
        }
        content.sound = .default
        // Takes effect only with the Time Sensitive Notifications capability; otherwise it falls back to `.active`.
        content.interruptionLevel = .timeSensitive
        content.userInfo = [Self.actionKey: alert.action.rawValue]

        let request = UNNotificationRequest(identifier: "OpenMyGate.arrival", content: content, trigger: nil)
        do {
            try await center.add(request)
        } catch {
            print("Failed to post arrival notification: \(error)")
        }
    }
}

extension NotificationService: UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let identifier = response.actionIdentifier
        guard identifier == UNNotificationDefaultActionIdentifier || identifier == Self.performAction,
              let raw = response.notification.request.content.userInfo[Self.actionKey] as? String,
              let action = ArrivalAction(rawValue: raw)
        else { return }
        await MainActor.run {
            ActionRouter.shared.pending = action
        }
    }
}
