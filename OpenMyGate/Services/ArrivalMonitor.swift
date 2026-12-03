import Foundation
import CoreLocation
import Combine
import UIKit

/// Watches the destination region with `CLMonitor` and triggers the call
/// (directly, or through a notification) on an outside → inside transition.
///
/// `CLMonitor` keeps monitoring while the app is suspended or terminated; iOS
/// relaunches the app in the background on a region event, and `start()` (called
/// from the app delegate at every launch) reopens the monitor to receive it.
@MainActor
final class ArrivalMonitor: NSObject, ObservableObject {
    static let shared = ArrivalMonitor()

    @Published private(set) var authorization: CLAuthorizationStatus

    private let locationManager = CLLocationManager()
    private var monitor: CLMonitor?
    private var eventsTask: Task<Void, Never>?
    private var serviceSession: CLServiceSession?
    private var wantsAlwaysUpgrade = false

    // CLMonitor names must be alphanumeric only; a dot or dash throws at runtime.
    private static let monitorName = "OpenMyGateArrival"
    private static let conditionID = "destination"
    private static let signatureKey = "OpenMyGate.monitoredSignature"
    /// Ignore re-entries this soon after a trigger (GPS jitter at the region edge).
    private static let cooldown: TimeInterval = 120

    private override init() {
        authorization = locationManager.authorizationStatus
        super.init()
        locationManager.delegate = self
    }

    var hasAlwaysAuthorization: Bool { authorization == .authorizedAlways }

    // MARK: Lifecycle

    func start() {
        guard eventsTask == nil else { return }
        eventsTask = Task { [weak self] in
            let monitor = await CLMonitor(ArrivalMonitor.monitorName)
            guard let self else { return }
            self.monitor = monitor
            await self.sync()
            do {
                for try await event in await monitor.events {
                    await self.handle(event)
                }
            } catch {
                print("CLMonitor events ended: \(error)")
            }
        }
    }

    /// Makes the registered condition match the stored alert. Cheap no-op when nothing changed,
    /// so it never resets the inside/outside baseline needlessly.
    func sync() async {
        guard let monitor else { return }
        let alert = AlertStore.shared.alert
        let signature = alert.monitoringSignature
        updateServiceSession(armed: signature != nil)

        let stored = UserDefaults.standard.string(forKey: Self.signatureKey)
        let registered = await monitor.identifiers.contains(Self.conditionID)
        if signature == stored, registered == (signature != nil) { return }

        await monitor.remove(Self.conditionID)
        AlertStore.shared.alert.regionState = .unknown

        if let signature, let destination = alert.destination {
            let condition = CLMonitor.CircularGeographicCondition(
                center: destination.coordinate,
                radius: alert.radius
            )
            // No assumed state: the first event only sets the baseline, so arming
            // while already at the destination doesn't fire right away.
            await monitor.add(condition, identifier: Self.conditionID)
            UserDefaults.standard.set(signature, forKey: Self.signatureKey)
        } else {
            UserDefaults.standard.removeObject(forKey: Self.signatureKey)
        }
    }

    // MARK: Authorization

    /// Asks for "When In Use" then, once granted, upgrades to "Always", which background monitoring needs.
    func requestAlwaysAuthorization() {
        switch locationManager.authorizationStatus {
        case .notDetermined:
            wantsAlwaysUpgrade = true
            locationManager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse:
            locationManager.requestAlwaysAuthorization()
        default:
            break
        }
    }

    func requestWhenInUseAuthorization() {
        if locationManager.authorizationStatus == .notDetermined {
            locationManager.requestWhenInUseAuthorization()
        }
    }

    // MARK: Events

    private func handle(_ event: CLMonitor.Event) async {
        guard event.identifier == Self.conditionID else { return }
        let store = AlertStore.shared
        let previous = store.alert.regionState
        let current = RegionState(event.state)
        store.alert.regionState = current

        guard current == .inside, previous == .outside, store.alert.isArmed else { return }
        if let last = store.alert.lastTriggered, Date.now.timeIntervalSince(last) < Self.cooldown { return }

        if store.alert.onlyWhenDriving {
            let wasDriving = await DrivingDetector.wasRecentlyDriving()
            guard wasDriving else { return }
        }

        store.alert.lastTriggered = .now
        if store.alert.callImmediatelyWhenOpen, UIApplication.shared.applicationState == .active {
            // App on screen (e.g. phone in a car mount): start the call now.
            ActionRouter.shared.call(store.alert)
        } else {
            await NotificationService.shared.postArrival(for: store.alert)
        }

        if store.alert.disarmAfterTrigger {
            store.alert.isArmed = false
            await sync()
        }
    }

    private func updateServiceSession(armed: Bool) {
        if armed {
            if serviceSession == nil {
                serviceSession = CLServiceSession(authorization: .always)
            }
        } else {
            serviceSession?.invalidate()
            serviceSession = nil
        }
    }
}

extension ArrivalMonitor: CLLocationManagerDelegate {
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in
            self.authorization = status
            if status == .authorizedWhenInUse, self.wantsAlwaysUpgrade {
                self.wantsAlwaysUpgrade = false
                self.locationManager.requestAlwaysAuthorization()
            }
        }
    }
}
