import UIKit
import ContactsUI

/// Presents UIKit controllers from the top-most view controller. More reliable than
/// wrapping `CNContactPickerViewController` in a SwiftUI sheet.
@MainActor
enum UIKitPresenter {
    static var topViewController: UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let window = scenes.flatMap(\.windows).first(where: \.isKeyWindow) ?? scenes.first?.windows.first
        var top = window?.rootViewController
        while let presented = top?.presentedViewController {
            top = presented
        }
        return top
    }
}

/// System contact picker restricted to phone numbers. Needs no Contacts permission.
@MainActor
final class ContactPicker: NSObject, CNContactPickerDelegate {
    static let shared = ContactPicker()

    private var completion: ((Recipient) -> Void)?

    func present(completion: @escaping (Recipient) -> Void) {
        self.completion = completion
        let picker = CNContactPickerViewController()
        picker.delegate = self
        picker.displayedPropertyKeys = [CNContactPhoneNumbersKey]
        picker.predicateForEnablingContact = NSPredicate(format: "phoneNumbers.@count > 0")
        // One number: pick the contact directly. Several: let the user choose which one.
        picker.predicateForSelectionOfContact = NSPredicate(format: "phoneNumbers.@count == 1")
        UIKitPresenter.topViewController?.present(picker, animated: true)
    }

    nonisolated func contactPicker(_ picker: CNContactPickerViewController, didSelect contact: CNContact) {
        let name = Self.displayName(for: contact)
        let number = contact.phoneNumbers.first?.value.stringValue
        MainActor.assumeIsolated {
            if let number {
                completion?(Recipient(name: name, phoneNumber: number))
            }
            completion = nil
        }
    }

    nonisolated func contactPicker(_ picker: CNContactPickerViewController, didSelect contactProperty: CNContactProperty) {
        let name = Self.displayName(for: contactProperty.contact)
        let number = (contactProperty.value as? CNPhoneNumber)?.stringValue
        MainActor.assumeIsolated {
            if let number {
                completion?(Recipient(name: name, phoneNumber: number))
            }
            completion = nil
        }
    }

    nonisolated func contactPickerDidCancel(_ picker: CNContactPickerViewController) {
        MainActor.assumeIsolated {
            completion = nil
        }
    }

    nonisolated private static func displayName(for contact: CNContact) -> String {
        let full = [contact.givenName, contact.familyName]
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        return full.isEmpty ? contact.organizationName : full
    }
}
