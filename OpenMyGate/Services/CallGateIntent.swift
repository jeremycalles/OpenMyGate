import AppIntents
import Foundation

/// "Hey Siri, open the gate with OpenMyGate": calls the configured number hands-free.
/// Also available in Shortcuts, Spotlight and on the Action button.
struct CallGateIntent: AppIntent {
    static let title: LocalizedStringResource = "Call the Gate"
    static let description = IntentDescription("Calls the number set in OpenMyGate.")

    @MainActor
    func perform() async throws -> some IntentResult & OpensIntent {
        guard let url = AlertStore.shared.alert.recipient?.telURL else {
            throw CallGateIntentError.noNumber
        }
        NotificationService.shared.clearArrival()
        return .result(opensIntent: OpenURLIntent(url))
    }
}

enum CallGateIntentError: Error, CustomLocalizedStringResourceConvertible {
    case noNumber

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .noNumber: "Set a number to call in OpenMyGate first."
        }
    }
}

struct OpenMyGateShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: CallGateIntent(),
            phrases: [
                "Open the gate with \(.applicationName)",
                "Call the gate with \(.applicationName)",
                "\(.applicationName) open the gate",
            ],
            shortTitle: "Call the Gate",
            systemImageName: "phone.fill"
        )
    }
}
