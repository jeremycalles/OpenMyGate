import UIKit
import Combine

/// Places the call. Apps can't dial silently: opening a `tel:` URL makes iOS start
/// the call (from a notification tap) or show its call confirmation.
@MainActor
final class ActionRouter: ObservableObject {
    static let shared = ActionRouter()

    /// Set by a notification tap; consumed by `RootView` once the scene is active.
    @Published var pendingCall = false

    /// Calls the configured number. Returns false when there is no valid number.
    @discardableResult
    func call(_ alert: ArrivalAlert) -> Bool {
        guard let url = alert.recipient?.telURL else { return false }
        UIApplication.shared.open(url)
        return true
    }
}
