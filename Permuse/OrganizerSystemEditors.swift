import Contacts
import ContactsUI
import EventKit
import EventKitUI
import SwiftUI

/// No CNContactStore or permission request: iOS hands back only the chosen contact.
struct OrganizerContactPicker: UIViewControllerRepresentable {
    let finish: ([OrganizerChoice]?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(finish: finish) }

    func makeUIViewController(context: Context) -> CNContactPickerViewController {
        let picker = CNContactPickerViewController()
        picker.displayedPropertyKeys = [CNContactGivenNameKey, CNContactMiddleNameKey, CNContactFamilyNameKey,
                                        CNContactOrganizationNameKey, CNContactPhoneNumbersKey, CNContactEmailAddressesKey]
        picker.predicateForSelectionOfContact = NSPredicate(value: true)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: CNContactPickerViewController, context: Context) {}

    final class Coordinator: NSObject, CNContactPickerDelegate {
        let finish: ([OrganizerChoice]?) -> Void
        init(finish: @escaping ([OrganizerChoice]?) -> Void) { self.finish = finish }

        func contactPickerDidCancel(_ picker: CNContactPickerViewController) { finish(nil) }

        func contactPicker(_ picker: CNContactPickerViewController, didSelect contact: CNContact) {
            finish(OrganizerContactFields.choices(for: contact))
        }
    }
}

enum OrganizerContactFields {
    static func choices(for contact: CNContact) -> [OrganizerChoice] {
        var fields: [OrganizerChoice] = []
        func add(_ label: String, _ raw: String) {
            let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty else { return }
            fields.append(OrganizerChoice(title: label, detail: value, text: "\(label): \(value)"))
        }
        if contact.isKeyAvailable(CNContactGivenNameKey) { add("Given name", contact.givenName) }
        if contact.isKeyAvailable(CNContactMiddleNameKey) { add("Middle name", contact.middleName) }
        if contact.isKeyAvailable(CNContactFamilyNameKey) { add("Family name", contact.familyName) }
        if contact.isKeyAvailable(CNContactOrganizationNameKey) { add("Organization", contact.organizationName) }
        if contact.isKeyAvailable(CNContactPhoneNumbersKey) {
            for phone in contact.phoneNumbers {
                let label = phone.label.map { CNLabeledValue<CNPhoneNumber>.localizedString(forLabel: $0) }
                add(label.map { "Phone (\($0))" } ?? "Phone", phone.value.stringValue)
            }
        }
        if contact.isKeyAvailable(CNContactEmailAddressesKey) {
            for email in contact.emailAddresses {
                let label = email.label.map { CNLabeledValue<NSString>.localizedString(forLabel: $0) }
                add(label.map { "Email (\($0))" } ?? "Email", email.value as String)
            }
        }
        return fields
    }
}

/// On iOS 17 the out-of-process editor can create an event without granting the app access.
struct OrganizerEventEditor: UIViewControllerRepresentable {
    let finish: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(finish: finish) }

    func makeUIViewController(context: Context) -> EKEventEditViewController {
        let editor = EKEventEditViewController()
        editor.eventStore = EKEventStore()
        editor.editViewDelegate = context.coordinator
        // A nil event opens the native new-event form. Calendar owns validation and saving.
        return editor
    }

    func updateUIViewController(_ controller: EKEventEditViewController, context: Context) {}

    final class Coordinator: NSObject, EKEventEditViewDelegate {
        let finish: (String) -> Void
        init(finish: @escaping (String) -> Void) { self.finish = finish }

        func eventEditViewController(_ controller: EKEventEditViewController, didCompleteWith action: EKEventEditViewAction) {
            switch action {
            case .saved: finish("Event saved in Calendar.")
            case .canceled: finish("Event canceled. Nothing was saved.")
            case .deleted: finish("Event removed in Calendar.")
            @unknown default: finish("Event editor closed. Check Calendar for the result.")
            }
        }
    }
}
