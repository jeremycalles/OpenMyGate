import Foundation
import CoreLocation
import Combine
import UIKit
import UserNotifications

/// Detects the arrival in two stages, so it works with the phone locked or the app closed.
///
/// 1. `CLMonitor` watches two circles around the destination: the arrival radius and a
///    much larger "approach" circle (a few km). `CLMonitor` keeps running while the app
///    is suspended or terminated; iOS relaunches the app in the background on an event,
///    and `start()` (called from the app delegate at every launch) reopens the monitor.
/// 2. Region events lag by tens of seconds and can be skipped entirely for a small radius
///    at driving speed. So when the approach circle is entered, the app turns on GPS in the
///    background and fires as soon as a fix crosses the arrival radius. The same live
///    tracking runs whenever the app is on screen and armed.
@MainActor
final class ArrivalMonitor: NSObject, ObservableObject {
    static let shared = ArrivalMonitor()

    @Published private(set) var authorization: CLAuthorizationStatus
    @Published private(set) var accuracyAuthorization: CLAccuracyAuthorization
    /// Live distance to the destination while live tracking runs; nil otherwise.
    @Published private(set) var distanceToDestination: CLLocationDistance?

    private let locationManager = CLLocationManager()
    private var monitor: CLMonitor?
    private var eventsTask: Task<Void, Never>?
    private var serviceSession: CLServiceSession?
    private var backgroundSession: CLBackgroundActivitySession?
    private var wantsAlwaysUpgrade = false
    private var appActive = false
    private var isTrackingLive = false
    /// Live tracking saw us outside the radius, so entering it is a real arrival.
    private var liveSawOutside = false
    /// The region the live state above belongs to; a new destination or radius resets it.
    private var liveSignature: String?
    private var lastLiveLog: Date?
    private var isWatchingSignificantChanges = false

    // CLMonitor names must be alphanumeric only; a dot or dash throws at runtime.
    private static let monitorName = "OpenMyGateArrival"
    private static let conditionID = "destination"
    private static let approachID = "approach"
    private static let signatureKey = "OpenMyGate.monitoredSignature"
    private static let approachStartKey = "OpenMyGate.approachStart"
    private static let lastCoarseDistanceKey = "OpenMyGate.lastCoarseDistance"
    /// Ignore re-entries this soon after a trigger: GPS jitter at the region edge, and the
    /// late region event that may follow a trigger from live tracking.
    private static let cooldown: TimeInterval = 10 * 60
    /// Background GPS gives up after this long without reaching the destination, to save battery.
    private static let approachTimeout: TimeInterval = 45 * 60

    /// The outer circle that turns background GPS on.
    static func approachRadius(for radius: CLLocationDistance) -> CLLocationDistance {
        max(5000, radius * 10)
    }

    private override init() {
        authorization = locationManager.authorizationStatus
        accuracyAuthorization = locationManager.accuracyAuthorization
        super.init()
        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        locationManager.activityType = .automotiveNavigation
        locationManager.distanceFilter = 10
        // A pause (e.g. stopped in traffic) would never resume in the background.
        locationManager.pausesLocationUpdatesAutomatically = false
        locationManager.showsBackgroundLocationIndicator = true
    }

    var hasAlwaysAuthorization: Bool { authorization == .authorizedAlways }

    /// Entered the approach circle from outside and hasn't reached the destination yet:
    /// background GPS runs while this is set. Persisted across relaunches.
    private var approachStart: Date? {
        get { UserDefaults.standard.object(forKey: Self.approachStartKey) as? Date }
        set { UserDefaults.standard.set(newValue, forKey: Self.approachStartKey) }
    }

    // MARK: Lifecycle

    func start() {
        guard eventsTask == nil else { return }
        logState("Launch (app state \(UIApplication.shared.applicationState.rawValue), regionMonitoring=\(CLLocationManager.isMonitoringAvailable(for: CLCircularRegion.self)))")
        eventsTask = Task { [weak self] in
            let monitor = await CLMonitor(ArrivalMonitor.monitorName)
            guard let self else { return }
            self.monitor = monitor
            await self.sync()
            await self.seedFromRecords()
            self.refreshTracking()
            do {
                for try await event in await monitor.events {
                    await self.handle(event)
                }
            } catch {
                DiagnosticLog.write("CLMonitor events ended: \(error.localizedDescription)")
            }
        }
    }

    /// Makes the registered conditions match the stored alert. Cheap no-op when nothing changed,
    /// so it never resets the inside/outside baseline needlessly.
    func sync() async {
        guard let monitor else { return }
        let alert = AlertStore.shared.alert
        let signature = alert.monitoringSignature
        updateServiceSession(armed: signature != nil)

        let stored = UserDefaults.standard.string(forKey: Self.signatureKey)
        let identifiers = await monitor.identifiers
        let registered = identifiers.contains(Self.conditionID) && identifiers.contains(Self.approachID)
        if signature == stored, registered == (signature != nil) {
            refreshTracking()
            return
        }

        await monitor.remove(Self.conditionID)
        await monitor.remove(Self.approachID)
        AlertStore.shared.alert.regionState = .unknown
        approachStart = nil

        if let signature, let destination = alert.destination {
            let approachRadius = Self.approachRadius(for: alert.radius)
            // Start from the current position when it's known, so the first real crossing
            // counts. Never waiting for a first event: it may not come before you arrive.
            // Arming while already at the destination assumes "inside", so it doesn't fire.
            let mainState = assumedState(center: destination.coordinate, radius: alert.radius)
            let approachState = assumedState(center: destination.coordinate, radius: approachRadius)
            await add(CLMonitor.CircularGeographicCondition(center: destination.coordinate, radius: alert.radius),
                      id: Self.conditionID, assuming: mainState, to: monitor)
            await add(CLMonitor.CircularGeographicCondition(center: destination.coordinate, radius: approachRadius),
                      id: Self.approachID, assuming: approachState, to: monitor)
            if let mainState { AlertStore.shared.alert.regionState = RegionState(mainState) }
            UserDefaults.standard.set(signature, forKey: Self.signatureKey)
            DiagnosticLog.write("Registered region r=\(alert.radius) approach=\(approachRadius) assumed=\(String(describing: mainState))")
        } else {
            UserDefaults.standard.removeObject(forKey: Self.signatureKey)
            DiagnosticLog.write("Region removed (disarmed)")
        }
        refreshTracking()
    }

    private func add(_ condition: CLMonitor.CircularGeographicCondition, id: String,
                     assuming state: CLMonitor.Event.State?, to monitor: CLMonitor) async {
        if let state {
            await monitor.add(condition, identifier: id, assuming: state)
        } else {
            await monitor.add(condition, identifier: id)
        }
    }

    /// Inside or outside from the last known fix, or nil when unknown or too close to the edge.
    private func assumedState(center: CLLocationCoordinate2D, radius: CLLocationDistance) -> CLMonitor.Event.State? {
        guard let location = locationManager.location,
              location.horizontalAccuracy >= 0,
              location.timestamp.timeIntervalSinceNow > -10 * 60 else { return nil }
        let margin = max(50, location.horizontalAccuracy)
        let distance = location.distance(from: CLLocation(latitude: center.latitude, longitude: center.longitude))
        if distance > radius + margin { return .unsatisfied }
        if distance < radius - margin { return .satisfied }
        return nil
    }

    /// After a relaunch, take the monitor's own last state when the persisted one is unknown.
    private func seedFromRecords() async {
        guard let monitor, AlertStore.shared.alert.regionState == .unknown,
              let record = await monitor.record(for: Self.conditionID) else { return }
        let state = RegionState(record.lastEvent.state)
        if state != .unknown {
            AlertStore.shared.alert.regionState = state
            DiagnosticLog.write("Seeded region state \(state.rawValue) from monitor record")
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
        let store = AlertStore.shared
        switch event.identifier {
        case Self.approachID:
            DiagnosticLog.write("Approach event: \(Self.describe(event))")
            switch event.state {
            case .satisfied:
                // Coming from far away: turn GPS on, unless we're already at the destination.
                if approachStart == nil, store.alert.regionState != .inside { approachStart = .now }
                else { DiagnosticLog.write("Approach entry ignored (approaching=\(approachStart != nil), region=\(store.alert.regionState.rawValue))") }
            case .unsatisfied:
                approachStart = nil
                // Outside the big circle means outside the small one, even if its exit event was missed.
                if store.alert.regionState == .inside { store.alert.regionState = .outside }
            default:
                break
            }
            refreshTracking()

        case Self.conditionID:
            let previous = store.alert.regionState
            let current = RegionState(event.state)
            DiagnosticLog.write("Region event: \(previous.rawValue) → \(Self.describe(event))")
            if current == .unknown { return }
            store.alert.regionState = current
            if current == .inside {
                approachStart = nil
                refreshTracking()
            }
            guard current == .inside, previous == .outside else { return }
            await fire(speed: nil, source: "region")

        default:
            break
        }
    }

    /// Single path for both region events and live tracking: checks the conditions,
    /// then calls right away if the app is in front, or posts the arrival notification.
    private func fire(speed: CLLocationSpeed?, source: String) async {
        let store = AlertStore.shared
        guard store.alert.isArmed, store.alert.isComplete else {
            DiagnosticLog.write("Fire (\(source)) skipped: not armed or incomplete")
            return
        }
        if let last = store.alert.lastTriggered, Date.now.timeIntervalSince(last) < Self.cooldown {
            DiagnosticLog.write("Fire (\(source)) skipped: cooldown")
            // We're at the destination: stop background GPS until the next approach.
            store.alert.regionState = .inside
            approachStart = nil
            refreshTracking()
            return
        }

        // Keep running long enough to query motion and post the notification.
        let application = UIApplication.shared
        let backgroundTask = application.beginBackgroundTask(withName: "OpenMyGate.arrival")
        defer { if backgroundTask != .invalid { application.endBackgroundTask(backgroundTask) } }

        if store.alert.onlyWhenDriving {
            // A live fix at car speed (≥ ~15 km/h) is proof enough; otherwise ask CoreMotion.
            // When motion data isn't available or allowed, don't block the alert on it.
            let fastEnough = (speed ?? -1) >= 4
            let motionUsable = DrivingDetector.isAvailable && DrivingDetector.authorizationStatus == .authorized
            if !fastEnough, motionUsable {
                let wasDriving = await DrivingDetector.wasRecentlyDriving()
                guard wasDriving else {
                    DiagnosticLog.write("Fire (\(source)) skipped: not driving")
                    return
                }
            }
        }
        // Re-check after the await: another path may have fired meanwhile.
        if let last = store.alert.lastTriggered, Date.now.timeIntervalSince(last) < Self.cooldown { return }

        store.alert.lastTriggered = .now
        store.alert.regionState = .inside
        approachStart = nil
        let alert = store.alert
        if alert.callImmediatelyWhenOpen, application.applicationState == .active {
            // App on screen (e.g. phone in a car mount): start the call now.
            DiagnosticLog.write("Fire (\(source)): app active, calling")
            ActionRouter.shared.call(alert)
        } else {
            DiagnosticLog.write("Fire (\(source)): posting notification")
            await NotificationService.shared.postArrival(for: alert)
        }

        if alert.disarmAfterTrigger {
            store.alert.isArmed = false
            await sync()
        }
        refreshTracking()
    }

    // MARK: Live tracking

    /// Called by the UI when the scene phase or the alert changes.
    func updateLiveTracking(appActive: Bool) {
        if appActive != self.appActive { logState(appActive ? "App active" : "App left screen") }
        self.appActive = appActive
        refreshTracking()
    }

    /// Runs GPS while the app is on screen and armed, or in the background while approaching.
    private func refreshTracking() {
        let alert = AlertStore.shared.alert
        let armed = alert.isArmed && alert.destination != nil
        let canLocate = [.authorizedAlways, .authorizedWhenInUse].contains(authorization)
        updateSignificantChanges(on: armed && authorization == .authorizedAlways)

        if let start = approachStart, Date.now.timeIntervalSince(start) > Self.approachTimeout {
            DiagnosticLog.write("Approach timed out; background GPS off")
            approachStart = nil
        }
        // Already running when the app leaves the screen, near the destination: keep going in
        // the background (this also works with "When In Use"), under the same timeout.
        let nearEnough = distanceToDestination.map { $0 < Self.approachRadius(for: alert.radius) } ?? false
        if !appActive, isTrackingLive, nearEnough, approachStart == nil, alert.regionState != .inside {
            approachStart = .now
        }
        let approaching = approachStart != nil && alert.regionState != .inside

        let shouldTrack = armed && canLocate && (appActive || approaching)
        shouldTrack ? startLiveTracking() : stopLiveTracking()
    }

    private func startLiveTracking() {
        guard !isTrackingLive else { return }
        isTrackingLive = true
        liveSawOutside = false
        liveSignature = nil
        locationManager.allowsBackgroundLocationUpdates = true
        if backgroundSession == nil {
            backgroundSession = CLBackgroundActivitySession()
        }
        locationManager.startUpdatingLocation()
        DiagnosticLog.write("Live tracking on (active=\(self.appActive))")
    }

    private func stopLiveTracking() {
        guard isTrackingLive else { return }
        isTrackingLive = false
        liveSawOutside = false
        liveSignature = nil
        distanceToDestination = nil
        locationManager.stopUpdatingLocation()
        locationManager.allowsBackgroundLocationUpdates = false
        backgroundSession?.invalidate()
        backgroundSession = nil
        DiagnosticLog.write("Live tracking off")
    }

    // MARK: Significant location changes (backup for the approach region)

    /// Cell/Wi-Fi based updates every ~500 m, delivered in the background and relaunching the
    /// app if needed. Independent of `CLMonitor`, so the approach is noticed even if region
    /// events don't arrive.
    private func updateSignificantChanges(on: Bool) {
        guard on != isWatchingSignificantChanges,
              CLLocationManager.significantLocationChangeMonitoringAvailable() else { return }
        isWatchingSignificantChanges = on
        if on {
            locationManager.startMonitoringSignificantLocationChanges()
        } else {
            locationManager.stopMonitoringSignificantLocationChanges()
            UserDefaults.standard.removeObject(forKey: Self.lastCoarseDistanceKey)
        }
        DiagnosticLog.write("Significant location changes \(on ? "on" : "off")")
    }

    private func handleSignificantChange(_ location: CLLocation) {
        let alert = AlertStore.shared.alert
        guard alert.isArmed, let destination = alert.destination else { return }
        let distance = location.distance(from: CLLocation(
            latitude: destination.latitude, longitude: destination.longitude))
        let approachRadius = Self.approachRadius(for: alert.radius)
        let defaults = UserDefaults.standard
        let previous = defaults.object(forKey: Self.lastCoarseDistanceKey) as? Double
        defaults.set(distance, forKey: Self.lastCoarseDistanceKey)
        DiagnosticLog.write("Coarse fix d=\(Int(distance))m acc=\(Int(location.horizontalAccuracy))m previous=\(previous.map { "\(Int($0))m" } ?? "none")")

        if distance > approachRadius {
            // Far away: a later arrival is a real one, even if the region exit was missed.
            approachStart = nil
            if alert.regionState == .inside { AlertStore.shared.alert.regionState = .outside }
            return
        }
        // Inside the approach circle, coming from outside it: turn GPS on.
        if let previous, previous > approachRadius, approachStart == nil, alert.regionState != .inside {
            DiagnosticLog.write("Approach detected from coarse fixes")
            approachStart = .now
            refreshTracking()
        }
    }

    private func handleLive(_ location: CLLocation) async {
        let alert = AlertStore.shared.alert
        guard isTrackingLive, let destination = alert.destination else { return }
        let radius = alert.radius
        let accuracy = location.horizontalAccuracy
        let distance = location.distance(from: CLLocation(
            latitude: destination.latitude, longitude: destination.longitude))
        distanceToDestination = distance
        if !appActive, (lastLiveLog.map { Date.now.timeIntervalSince($0) > 20 } ?? true) {
            lastLiveLog = .now
            DiagnosticLog.write("Fix d=\(Int(distance))m acc=\(Int(accuracy))m v=\(Int(location.speed * 3.6))km/h sawOutside=\(liveSawOutside) region=\(alert.regionState.rawValue)")
        }

        // Drove away again in the background: stop draining the battery.
        if !appActive, distance > Self.approachRadius(for: radius) + 1000 {
            approachStart = nil
            refreshTracking()
            return
        }
        // Too vague to decide anything near the edge.
        guard accuracy >= 0, accuracy <= max(100, radius / 2) else { return }

        // Destination or radius changed while tracking (e.g. a map tap): start over, so a pin
        // dropped where you stand doesn't count as an arrival.
        let signature = alert.monitoringSignature
        if signature != liveSignature {
            liveSignature = signature
            liveSawOutside = distance > radius + max(30, accuracy)
            // Region already known to be "outside" and this fix is inside: that's the arrival.
            let regionIsCurrent = UserDefaults.standard.string(forKey: Self.signatureKey) == signature
            guard distance <= radius, regionIsCurrent, alert.regionState == .outside else { return }
            await fire(speed: location.speed, source: "live")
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
            await fire(speed: location.speed, source: "live")
        }
    }

    /// One line with everything that decides whether a background arrival can fire.
    private func logState(_ reason: String) {
        let alert = AlertStore.shared.alert
        let status = locationManager.authorizationStatus
        let precise = locationManager.accuracyAuthorization == .fullAccuracy
        Task {
            let notifications = await UNUserNotificationCenter.current().notificationSettings()
            DiagnosticLog.write("\(reason): location=\(Self.describe(status)) precise=\(precise) "
                + "notifications=\(notifications.authorizationStatus.rawValue) timeSensitive=\(notifications.timeSensitiveSetting.rawValue) "
                + "armed=\(alert.isArmed) complete=\(alert.isComplete) region=\(alert.regionState.rawValue) "
                + "approaching=\(approachStart != nil) tracking=\(isTrackingLive) driving-only=\(alert.onlyWhenDriving) "
                + "motion=\(DrivingDetector.authorizationStatus.rawValue)")
        }
    }

    private static func describe(_ event: CLMonitor.Event) -> String {
        let state: String = switch event.state {
        case .satisfied: "satisfied"
        case .unsatisfied: "unsatisfied"
        case .unmonitored: "UNMONITORED"
        default: "unknown"
        }
        let flags: [(Bool, String)] = [
            (event.authorizationDenied, "authorizationDenied"),
            (event.authorizationDeniedGlobally, "authorizationDeniedGlobally"),
            (event.authorizationRestricted, "authorizationRestricted"),
            (event.authorizationRequestInProgress, "authorizationRequestInProgress"),
            (event.insufficientlyInUse, "insufficientlyInUse"),
            (event.accuracyLimited, "accuracyLimited"),
            (event.conditionUnsupported, "conditionUnsupported"),
            (event.conditionLimitExceeded, "conditionLimitExceeded"),
            (event.persistenceUnavailable, "persistenceUnavailable"),
            (event.serviceSessionRequired, "serviceSessionRequired"),
        ]
        let reasons = flags.filter(\.0).map(\.1)
        return reasons.isEmpty ? state : "\(state) [\(reasons.joined(separator: ", "))]"
    }

    private static func describe(_ status: CLAuthorizationStatus) -> String {
        switch status {
        case .authorizedAlways: "always"
        case .authorizedWhenInUse: "whenInUse"
        case .denied: "denied"
        case .restricted: "restricted"
        case .notDetermined: "notDetermined"
        @unknown default: "unknown"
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
            if self.isTrackingLive {
                await self.handleLive(location)
            } else {
                self.handleSignificantChange(location)
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        print("Live location error: \(error)")
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        let accuracy = manager.accuracyAuthorization
        Task { @MainActor in
            if status != self.authorization || accuracy != self.accuracyAuthorization {
                DiagnosticLog.write("Authorization: \(Self.describe(status)), precise=\(accuracy == .fullAccuracy)")
            }
            self.authorization = status
            self.accuracyAuthorization = accuracy
            if status == .authorizedWhenInUse, self.wantsAlwaysUpgrade {
                self.wantsAlwaysUpgrade = false
                self.locationManager.requestAlwaysAuthorization()
            }
            self.refreshTracking()
        }
    }
}
