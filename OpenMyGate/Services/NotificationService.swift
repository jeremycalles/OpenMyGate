import Foundation
import UserNotifications
import Combine

/// Posts the "you're almost there" notification and routes its tap to `ActionRouter`.
///
/// iOS doesn't let apps place calls by themselves while in the background, so the
/// arrival is a notification: one tap starts the call.
@MainActor
final class NotificationService: NSObject, ObservableObject {
    static let shared = NotificationService()

    @Published private(set) var status: UNAuthorizationStatus = .notDetermined

    nonisolated static let callCategory = "OpenMyGate.call"
    nonisolated static let callAction = "OpenMyGate.callNow"
    nonisolated static let notificationID = "OpenMyGate.arrival"

    private var center: UNUserNotificationCenter { .current() }

    func configure() {
        center.delegate = self
        let call = UNNotificationAction(
            identifier: Self.callAction,
            title: "Call now",
            options: [.foreground],
            icon: UNNotificationActionIcon(systemImageName: "phone.fill")
        )
        center.setNotificationCategories([
            UNNotificationCategory(identifier: Self.callCategory, actions: [call], intentIdentifiers: [], options: []),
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
        content.title = "Almost at \(destination.name)"
        content.body = "Tap to call \(recipient.displayName)."
        content.categoryIdentifier = Self.callCategory
        content.sound = .default
        // Takes effect only with the Time Sensitive Notifications capability; otherwise it falls back to `.active`.
        content.interruptionLevel = .timeSensitive
        content.relevanceScore = 1

        let request = UNNotificationRequest(identifier: Self.notificationID, content: content, trigger: nil)
        do {
            try await center.add(request)
            DiagnosticLog.write("Notification posted")
        } catch {
            DiagnosticLog.write("Failed to post arrival notification: \(error.localizedDescription)")
        }
    }

    /// Removes the arrival notification once the call has been started another way.
    func clearArrival() {
        center.removeDeliveredNotifications(withIdentifiers: [Self.notificationID])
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
        guard response.notification.request.content.categoryIdentifier == Self.callCategory,
              identifier == UNNotificationDefaultActionIdentifier || identifier == Self.callAction
        else { return }
        await MainActor.run {
            ActionRouter.shared.pendingCall = true
        }
    }
}
