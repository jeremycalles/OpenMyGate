import SwiftUI
import AppIntents

/// Sheet to set the number to call and the conditions.
struct ActionEditorView: View {
    @EnvironmentObject private var store: AlertStore
    @Environment(\.dismiss) private var dismiss
    @State private var motionStatus = DrivingDetector.authorizationStatus

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Phone number", text: phoneNumber)
                        .keyboardType(.phonePad)
                        .textContentType(.telephoneNumber)
                        .font(.title3.monospacedDigit())
                    TextField("Label (e.g. Home gate)", text: label)
                        .textInputAutocapitalization(.words)
                    Button {
                        ContactPicker.shared.present { recipient in
                            store.alert.recipient = recipient
                        }
                    } label: {
                        Label("Choose from Contacts", systemImage: "person.crop.circle.fill")
                    }
                } header: {
                    Text("Number to call")
                } footer: {
                    if let recipient = store.alert.recipient, !recipient.phoneNumber.isEmpty, !recipient.isDialable {
                        Text("This doesn't look like a phone number.")
                            .foregroundStyle(.red)
                    } else {
                        Text("For a GSM gate opener, use the number that opens the gate when called.")
                    }
                }

                Section {
                    Toggle(isOn: $store.alert.callImmediatelyWhenOpen) {
                        Label("Call right away if the app is open", systemImage: "phone.arrow.up.right")
                    }
                    Toggle(isOn: onlyWhenDriving) {
                        Label("Only when I'm driving", systemImage: "car.fill")
                    }
                    .disabled(!DrivingDetector.isAvailable)
                    Toggle(isOn: $store.alert.disarmAfterTrigger) {
                        Label("Stop watching after one call", systemImage: "bell.slash")
                    }
                } header: {
                    Text("When I approach")
                } footer: {
                    Text(conditionsFooter)
                }

                Section {
                    SiriTipView(intent: CallGateIntent())
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                } header: {
                    Text("Hands-free")
                } footer: {
                    Text("Also in Shortcuts, so you can put “Call the Gate” on the Action button or the Lock Screen.")
                }

                Section {
                    Button {
                        ActionRouter.shared.call(store.alert)
                    } label: {
                        Label("Test call", systemImage: "phone.fill")
                    }
                    .disabled(store.alert.recipient?.isDialable != true)
                }
            }
            .navigationTitle("Call settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", systemImage: "checkmark") { dismiss() }
                }
            }
        }
    }

    private var phoneNumber: Binding<String> {
        Binding {
            store.alert.recipient?.phoneNumber ?? ""
        } set: { newValue in
            var recipient = store.alert.recipient ?? Recipient(name: "", phoneNumber: "")
            recipient.phoneNumber = newValue
            store.alert.recipient = (newValue.isEmpty && recipient.name.isEmpty) ? nil : recipient
        }
    }

    private var label: Binding<String> {
        Binding {
            store.alert.recipient?.name ?? ""
        } set: { newValue in
            var recipient = store.alert.recipient ?? Recipient(name: "", phoneNumber: "")
            recipient.name = newValue
            store.alert.recipient = (newValue.isEmpty && recipient.phoneNumber.isEmpty) ? nil : recipient
        }
    }

    private var onlyWhenDriving: Binding<Bool> {
        Binding {
            store.alert.onlyWhenDriving
        } set: { newValue in
            store.alert.onlyWhenDriving = newValue
            guard newValue else { return }
            Task {
                await DrivingDetector.requestAuthorization()
                motionStatus = DrivingDetector.authorizationStatus
            }
        }
    }

    private var conditionsFooter: String {
        var text = "If the app is on screen when you arrive, iOS asks you to confirm the call. Otherwise a notification appears and one tap starts the call. iOS doesn't let apps call by themselves."
        if !DrivingDetector.isAvailable {
            text += " Driving detection isn't available on this device."
        } else if motionStatus == .denied || motionStatus == .restricted {
            text += " Motion & Fitness access is off; turn it on in Settings › Privacy & Security."
        } else if store.alert.onlyWhenDriving {
            text += " Only fires if the iPhone detected you in a car during the last 10 minutes."
        }
        return text
    }
}
