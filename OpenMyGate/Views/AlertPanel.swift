import SwiftUI
import CoreLocation
import UIKit

/// Bottom glass card: destination, trigger distance, number to call, call / arm buttons.
struct AlertPanel: View {
    @EnvironmentObject private var store: AlertStore
    @EnvironmentObject private var monitor: ArrivalMonitor
    @EnvironmentObject private var notifications: NotificationService
    @EnvironmentObject private var router: ActionRouter

    var onEdit: () -> Void
    var onShowDestination: () -> Void

    @Namespace private var glassNamespace

    private var alert: ArrivalAlert { store.alert }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            destinationRow
            if alert.destination != nil {
                radiusRow
            }
            callRow
            if let warning {
                warningRow(warning)
            }
            buttons
        }
        .padding(20)
        .glassEffect(.regular, in: .rect(cornerRadius: 34, style: .continuous))
        .animation(.smooth, value: alert.isArmed)
        .animation(.smooth, value: alert.destination)
    }

    // MARK: Rows

    private var destinationRow: some View {
        Button(action: onShowDestination) {
            HStack(spacing: 14) {
                RowIcon(systemImage: alert.destination == nil ? "mappin.and.ellipse" : "mappin",
                        tint: alert.destination == nil ? .secondary : .accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text(alert.destination?.name ?? "Choose a destination")
                        .font(.headline)
                        .lineLimit(1)
                    Text(destinationSubtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                if alert.isArmed {
                    Image(systemName: "dot.radiowaves.left.and.right")
                        .foregroundStyle(.tint)
                        .symbolEffect(.variableColor.iterative, options: .repeating)
                        .accessibilityLabel("Watching")
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(alert.destination == nil)
    }

    private var radiusRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Call when within")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Spacer()
                Text(Measurement(value: alert.radius, unit: UnitLength.meters)
                    .formatted(.measurement(width: .abbreviated, usage: .asProvided)))
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .contentTransition(.numericText())
            }
            Slider(value: $store.alert.radius, in: ArrivalAlert.radiusRange, step: ArrivalAlert.radiusStep)
                .accessibilityLabel("Trigger distance")
            if alert.radius < 300 {
                Text("Driving? Use 300 m or more: with the app closed, arrival detection can lag behind you.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var callRow: some View {
        Button(action: onEdit) {
            HStack(spacing: 14) {
                RowIcon(systemImage: "phone.fill", tint: alert.recipient?.isDialable == true ? .green : .secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(callTitle)
                        .font(.headline)
                        .lineLimit(1)
                    Text(callSubtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                if alert.onlyWhenDriving {
                    Image(systemName: "car.fill")
                        .font(.footnote.weight(.semibold))
                        .padding(8)
                        .glassEffect(.regular.tint(.accentColor.opacity(0.35)), in: .circle)
                        .accessibilityLabel("Only when driving")
                }
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private var buttons: some View {
        GlassEffectContainer(spacing: 10) {
            HStack(spacing: 10) {
                Button {
                    router.call(alert)
                } label: {
                    Image(systemName: "phone.fill")
                        .font(.headline)
                        .frame(width: 30)
                        .padding(.vertical, 4)
                }
                .buttonStyle(.glassProminent)
                .tint(.green)
                .controlSize(.large)
                .disabled(alert.recipient?.isDialable != true)
                .accessibilityLabel("Call now")
                .glassEffectID("call", in: glassNamespace)

                Button {
                    Task { await toggleArmed() }
                } label: {
                    Label(alert.isArmed ? "Stop watching" : "Call me when I arrive",
                          systemImage: alert.isArmed ? "bell.slash.fill" : "bell.badge.fill")
                        .font(.headline)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                        .contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(.glassProminent)
                .controlSize(.large)
                .tint(alert.isArmed ? .red : .accentColor)
                .disabled(!alert.isArmed && !alert.isComplete)
                .glassEffectID("arm", in: glassNamespace)
            }
        }
    }

    private func warningRow(_ warning: Warning) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.yellow)
            Text(warning.message)
                .font(.footnote)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button(warning.buttonTitle) { warning.fix() }
                .buttonStyle(.glass)
                .controlSize(.small)
        }
    }

    // MARK: Text

    private var destinationSubtitle: String {
        guard let destination = alert.destination else { return "Search above or tap anywhere on the map." }
        if alert.isArmed, let distance = monitor.distanceToDestination {
            let formatted = Measurement(value: distance, unit: UnitLength.meters)
                .formatted(.measurement(width: .abbreviated, usage: .road))
            return "\(formatted) away · watching live"
        }
        return destination.address
    }

    private var callTitle: String {
        guard let recipient = alert.recipient, recipient.isDialable else { return "Set the number to call" }
        return "Call \(recipient.displayName)"
    }

    private var callSubtitle: String {
        guard let recipient = alert.recipient, recipient.isDialable else {
            return "Your gate opener or a contact"
        }
        if alert.isArmed {
            return "Will call as you approach"
        }
        return recipient.name.isEmpty ? "Tap to add a label" : recipient.phoneNumber
    }

    // MARK: Permissions

    private struct Warning {
        let message: String
        let buttonTitle: String
        let fix: () -> Void
    }

    private var warning: Warning? {
        guard alert.isArmed || alert.isComplete else { return nil }
        let openSettings = {
            if let url = URL(string: UIApplication.openSettingsURLString) {
                UIApplication.shared.open(url)
            }
        }
        switch monitor.authorization {
        case .notDetermined:
            return Warning(message: "Location access is needed to detect when you approach.",
                           buttonTitle: "Allow") { monitor.requestAlwaysAuthorization() }
        case .authorizedWhenInUse where alert.isArmed:
            return Warning(message: "Set location to “Always” so the call is offered even when the app is closed.",
                           buttonTitle: "Settings", fix: openSettings)
        case .denied, .restricted:
            return Warning(message: "Location access is off. Turn it on to be called on arrival.",
                           buttonTitle: "Settings", fix: openSettings)
        default:
            break
        }
        if monitor.accuracyAuthorization == .reducedAccuracy {
            return Warning(message: "Turn on “Precise Location” so your arrival can be detected.",
                           buttonTitle: "Settings", fix: openSettings)
        }
        if notifications.status == .denied {
            return Warning(message: "Notifications are off, so the call prompt can't appear when the app is closed.",
                           buttonTitle: "Settings", fix: openSettings)
        }
        if alert.onlyWhenDriving,
           [.denied, .restricted].contains(DrivingDetector.authorizationStatus) {
            return Warning(message: "Motion & Fitness access is off, so driving can't be detected.",
                           buttonTitle: "Settings", fix: openSettings)
        }
        return nil
    }

    private func toggleArmed() async {
        if alert.isArmed {
            store.alert.isArmed = false
            return
        }
        await notifications.requestAuthorization()
        monitor.requestAlwaysAuthorization()
        if alert.onlyWhenDriving {
            await DrivingDetector.requestAuthorization()
        }
        store.alert.isArmed = true
    }
}

/// Small glass circle holding a row's symbol.
struct RowIcon: View {
    let systemImage: String
    let tint: Color

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: 42, height: 42)
            .glassEffect(.regular, in: .circle)
    }
}
