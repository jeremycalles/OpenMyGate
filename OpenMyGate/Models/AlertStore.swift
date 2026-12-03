import Foundation
import Combine

/// Persists the single arrival alert in UserDefaults.
@MainActor
final class AlertStore: ObservableObject {
    static let shared = AlertStore()

    private static let storageKey = "OpenMyGate.arrivalAlert.v1"
    private let defaults: UserDefaults

    @Published var alert: ArrivalAlert {
        didSet {
            guard alert != oldValue else { return }
            save()
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.storageKey),
           let saved = try? JSONDecoder().decode(ArrivalAlert.self, from: data) {
            alert = saved
        } else {
            alert = ArrivalAlert()
        }
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(alert) else { return }
        defaults.set(data, forKey: Self.storageKey)
    }
}
