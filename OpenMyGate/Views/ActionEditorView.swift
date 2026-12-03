import SwiftUI

/// Sheet to choose the action (call / message), the contact, the message and the conditions.
struct ActionEditorView: View {
    @EnvironmentObject private var store: AlertStore
    @Environment(\.dismiss) private var dismiss
    @State private var motionStatus = DrivingDetector.authorizationStatus

    private let suggestions = [
        "I've arrived 👋",
        "Please open the gate 🚗",
        "I'm outside",
        "Almost there, 2 minutes!",
    ]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Action", selection: $store.alert.action) {
                        ForEach(ArrivalAction.allCases) { action in
                            Label(action.title, systemImage: action.systemImage).tag(action)
                        }
                    }
                    .pickerStyle(.segmented)
                } header: {
                    Text("When I arrive")
                } footer: {
                    Text("If OpenMyGate is open when you arrive, the call prompt appears right away. Otherwise you get a notification: tap it to call, or to open Messages with your text ready. iOS always asks you to confirm; apps can't call or text by themselves.")
                }

                Section("Contact") {
                    Button {
                        ContactPicker.shared.present { recipient in
                            store.alert.recipient = recipient
                        }
                    } label: {
                        HStack {
                            Label(contactLabel, systemImage: "person.crop.circle.fill")
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                    }
                    TextField("Phone number", text: phoneNumber)
                        .keyboardType(.phonePad)
                        .textContentType(.telephoneNumber)
                }

                if store.alert.action == .message {
                    Section {
                        TextField("Message", text: $store.alert.message, axis: .vertical)
                            .lineLimit(2...5)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(suggestions, id: \.self) { suggestion in
                                    Button(suggestion) { store.alert.message = suggestion }
                                        .buttonStyle(.glass)
                                        .controlSize(.small)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    } header: {
                        Text("Message")
                    }
                }

                Section {
                    Toggle(isOn: onlyWhenDriving) {
                        Label("Only when I'm driving", systemImage: "car.fill")
                    }
                    .disabled(!DrivingDetector.isAvailable)
                    Toggle(isOn: $store.alert.disarmAfterTrigger) {
                        Label("Turn off after it fires", systemImage: "bell.slash")
                    }
                } header: {
                    Text("Conditions")
                } footer: {
                    Text(drivingFooter)
                }

                Section {
                    Button {
                        ActionRouter.shared.perform(store.alert.action, alert: store.alert)
                    } label: {
                        Label("Try it now", systemImage: "play.fill")
                    }
                    .disabled(store.alert.recipient == nil)
                } footer: {
                    Text("Runs the action right away so you can check the number and message.")
                }
            }
            .navigationTitle("Arrival action")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", systemImage: "checkmark") { dismiss() }
                }
            }
        }
    }

    private var contactLabel: String {
        guard let recipient = store.alert.recipient, !recipient.name.isEmpty else {
            return "Choose from Contacts"
        }
        return recipient.name
    }

    private var phoneNumber: Binding<String> {
        Binding {
            store.alert.recipient?.phoneNumber ?? ""
        } set: { newValue in
            if newValue.isEmpty {
                store.alert.recipient = nil
            } else {
                var recipient = store.alert.recipient ?? Recipient(name: "", phoneNumber: "")
                recipient.phoneNumber = newValue
                store.alert.recipient = recipient
            }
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

    private var drivingFooter: String {
        if !DrivingDetector.isAvailable {
            return "Driving detection isn't available on this device."
        }
        switch motionStatus {
        case .denied, .restricted:
            return "Motion & Fitness access is off. Turn it on in Settings › Privacy & Security › Motion & Fitness."
        default:
            return "Only fires if the iPhone detected you in a car during the last 10 minutes."
        }
    }
}
