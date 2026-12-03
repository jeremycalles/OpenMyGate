import UIKit
import Combine

/// Runs the call / message action once the app is in the foreground
/// (after a notification tap, or from "Try it now").
@MainActor
final class ActionRouter: ObservableObject {
    static let shared = ActionRouter()

    /// Set by a notification tap; consumed by `RootView` when the scene is active.
    @Published var pending: ArrivalAction?

    func perform(_ action: ArrivalAction, alert: ArrivalAlert) {
        guard let recipient = alert.recipient, !recipient.dialableNumber.isEmpty else { return }
        switch action {
        case .call:
            if let url = recipient.telURL {
                UIApplication.shared.open(url)
            }
        case .message:
            MessageComposer.shared.present(to: recipient, body: alert.trimmedMessage)
        }
    }
}
