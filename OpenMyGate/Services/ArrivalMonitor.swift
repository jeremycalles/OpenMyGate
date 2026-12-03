import Foundation
import CoreLocation
import Combine
import UIKit

/// Watches the destination region with `CLMonitor` and fires the arrival
/// notification on an outside → inside transition.
///
/// `CLMonitor` keeps monitoring while the app is suspended or terminated; iOS
/// relaunches the app in the background on a region event, and `start()` (called
/// from the app delegate at every launch) reopens the monitor to receive it.
///
/// Region events can lag behind reality by tens of seconds, which at driving speed
/// means a small radius may already be behind you. So while the app is open and
/// armed, it also follows live GPS fixes and fires as soon as you cross the radius.
@MainActor
final class ArrivalMonitor: NSObject, ObservableObject {
    static let shared = ArrivalMonitor()

    @Published private(set) var authorization: CLAuthorizationStatus
    /// Live distance to the destination while the app is open and armed; nil otherwise.
    @Published private(set) var distanceToDestination: CLLocationDistance?

    private let locationManager = CLLocationManager()
    private var monitor: CLMonitor?
    private var eventsTask: Task<Void, Never>?
    private var serviceSession: CLServiceSession?
    private var wantsAlwaysUpgrade = false
    private var isTrackingLive = false
    /// Live tracking saw us outside the radius, so entering it is a real arrival.
    private var liveSawOutside = false
    /// The region the live state above belongs to; a new destination or radius resets it.
    private var liveSignature: String?

    // CLMonitor names must be alphanumeric only; a dot or dash throws at runtime.
    private static let monitorName = "OpenMyGateArrival"
    private static let conditionID = "destination"
    private static let signatureKey = "OpenMyGate.monitoredSignature"
    /// Ignore re-entries this soon after a trigger: GPS jitter at the region edge, and the
    /// late region event that may follow a trigger from live tracking.
    private static let cooldown: TimeInterval = 10 * 60

    private override init() {
        authorization = locationManager.authorizationStatus
        super.init()
        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        locationManager.activityType = .automotiveNavigation
        locationManager.distanceFilter = 10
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

        guard current == .inside, previous == .outside else { return }
        await fire(speed: nil)
    }

    /// Single path for both region events and live tracking: checks the conditions,
    /// then calls right away if the app is in front, or posts the arrival notification.
    private func fire(speed: CLLocationSpeed?) async {
        let store = AlertStore.shared
        guard store.alert.isArmed, store.alert.isComplete else { return }
        if let last = store.alert.lastTriggered, Date.now.timeIntervalSince(last) < Self.cooldown { return }

        if store.alert.onlyWhenDriving {
            // A live fix at car speed (≥ ~15 km/h) is proof enough; otherwise ask CoreMotion.
            let fastEnough = (speed ?? -1) >= 4
            let wasDriving = await DrivingDetector.wasRecentlyDriving()
            guard fastEnough || wasDriving else { return }
        }
        // Re-check after the await: another path may have fired meanwhile.
        if let last = store.alert.lastTriggered, Date.now.timeIntervalSince(last) < Self.cooldown { return }

        store.alert.lastTriggered = .now
        let alert = store.alert
        if UIApplication.shared.applicationState == .active {
            // App on screen (e.g. phone on a dashboard mount): skip the notification and
            // go straight to the call prompt / message composer.
            ActionRouter.shared.pending = alert.action
        } else {
            await NotificationService.shared.postArrival(for: alert)
        }

        if alert.disarmAfterTrigger {
            store.alert.isArmed = false
            stopLiveTracking()
            await sync()
        }
    }

    // MARK: Live tracking (app in front)

    /// Follows GPS fixes while the app is open, so the action fires at the radius
    /// instead of whenever the region event arrives. Stops when the app leaves the screen.
    func updateLiveTracking(appActive: Bool) {
        let alert = AlertStore.shared.alert
        let canTrack = appActive && alert.isArmed && alert.destination != nil
            && [.authorizedAlways, .authorizedWhenInUse].contains(authorization)
        if canTrack {
            guard !isTrackingLive else { return }
            isTrackingLive = true
            liveSawOutside = false
            locationManager.startUpdatingLocation()
        } else {
            stopLiveTracking()
        }
    }

    private func stopLiveTracking() {
        guard isTrackingLive else { return }
        isTrackingLive = false
        liveSawOutside = false
        liveSignature = nil
        distanceToDestination = nil
        locationManager.stopUpdatingLocation()
    }

    private func handleLive(_ location: CLLocation) async {
        let alert = AlertStore.shared.alert
        guard isTrackingLive, let destination = alert.destination else { return }
        let radius = alert.radius
        let accuracy = location.horizontalAccuracy
        let distance = location.distance(from: CLLocation(
            latitude: destination.latitude, longitude: destination.longitude))
        distanceToDestination = distance
        // Too vague to decide anything near the edge.
        guard accuracy >= 0, accuracy <= max(100, radius / 2) else { return }

        // Destination or radius changed while tracking (e.g. a map tap): start over, so a pin
        // dropped where you stand doesn't count as an arrival.
        let signature = alert.monitoringSignature
        if signature != liveSignature {
            liveSignature = signature
            liveSawOutside = distance > radius + max(30, accuracy)
            return
        }

        if distance > radius + max(30, accuracy) {
            liveSawOutside = true
        } else if distance <= radius {
            // A real arrival needs a known "outside" first, from live tracking or the region
            // monitor; arming while already at the destination must not fire.
            // The region state only counts once `sync()` has registered the current region.
            let regionIsCurrent = UserDefaults.standard.string(forKey: Self.signatureKey) == signature
            let wasOutside = liveSawOutside || (regionIsCurrent && alert.regionState == .outside)
            guard wasOutside else { return }
            liveSawOutside = false
            await fire(speed: location.speed)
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
    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        Task { @MainActor in
            await self.handleLive(location)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        print("Live location error: \(error)")
    }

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
