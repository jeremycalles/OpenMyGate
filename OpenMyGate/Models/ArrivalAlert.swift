import Foundation
import CoreLocation
import MapKit

/// Where the region is centered.
struct Destination: Codable, Equatable {
    var name: String
    var address: String
    var latitude: Double
    var longitude: Double

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

extension Destination {
    init(mapItem: MKMapItem, fallbackName: String? = nil, fallbackAddress: String? = nil) {
        let coordinate = mapItem.location.coordinate
        let address = mapItem.address?.shortAddress
            ?? mapItem.address?.fullAddress
            ?? fallbackAddress
            ?? ""
        self.init(
            name: mapItem.name ?? fallbackName ?? "Destination",
            address: address,
            latitude: coordinate.latitude,
            longitude: coordinate.longitude
        )
    }
}

/// The number to call (e.g. a GSM gate opener) and an optional label.
struct Recipient: Codable, Equatable {
    var name: String
    var phoneNumber: String

    var displayName: String { name.isEmpty ? phoneNumber : name }

    /// Digits and a leading "+" only, as required by `tel:` URLs.
    var dialableNumber: String {
        var result = ""
        for character in phoneNumber {
            if character.isNumber, character.isASCII {
                result.append(character)
            } else if character == "+", result.isEmpty {
                result.append(character)
            }
        }
        return result
    }

    var isDialable: Bool { dialableNumber.filter(\.isNumber).count >= 3 }

    var telURL: URL? {
        isDialable ? URL(string: "tel://\(dialableNumber)") : nil
    }
}

/// Last known position relative to the region, persisted so the app can tell
/// a real "arrival" (outside → inside) apart from "already there".
enum RegionState: String, Codable {
    case unknown
    case inside
    case outside

    init(_ state: CLMonitor.Event.State) {
        switch state {
        case .satisfied: self = .inside
        case .unsatisfied: self = .outside
        default: self = .unknown
        }
    }
}

/// The single "call when I approach" alert the app manages.
struct ArrivalAlert: Codable, Equatable {
    static let radiusRange: ClosedRange<Double> = 100...2000
    static let radiusStep: Double = 50

    var destination: Destination?
    var radius: Double = 300
    var recipient: Recipient?
    var onlyWhenDriving: Bool = false
    var disarmAfterTrigger: Bool = false
    /// When the app is on screen at arrival, start the call right away
    /// (iOS shows its own call confirmation) instead of a notification.
    var callImmediatelyWhenOpen: Bool = true
    var isArmed: Bool = false

    var regionState: RegionState = .unknown
    var lastTriggered: Date?

    init() {}

    /// Everything needed to arm the alert is filled in.
    var isComplete: Bool {
        destination != nil && recipient?.isDialable == true
    }

    /// Changes whenever the monitored region must be re-registered; nil when disarmed.
    var monitoringSignature: String? {
        guard isArmed, let destination else { return nil }
        return String(format: "%.6f,%.6f,%.0f", destination.latitude, destination.longitude, radius)
    }

    // Tolerant decoding: settings saved by an older version (or missing new keys)
    // keep their values instead of being reset.
    enum CodingKeys: String, CodingKey {
        case destination, radius, recipient, onlyWhenDriving, disarmAfterTrigger
        case callImmediatelyWhenOpen, isArmed, regionState, lastTriggered
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        destination = try c.decodeIfPresent(Destination.self, forKey: .destination)
        radius = try c.decodeIfPresent(Double.self, forKey: .radius) ?? radius
        recipient = try c.decodeIfPresent(Recipient.self, forKey: .recipient)
        onlyWhenDriving = try c.decodeIfPresent(Bool.self, forKey: .onlyWhenDriving) ?? onlyWhenDriving
        disarmAfterTrigger = try c.decodeIfPresent(Bool.self, forKey: .disarmAfterTrigger) ?? disarmAfterTrigger
        callImmediatelyWhenOpen = try c.decodeIfPresent(Bool.self, forKey: .callImmediatelyWhenOpen) ?? callImmediatelyWhenOpen
        isArmed = try c.decodeIfPresent(Bool.self, forKey: .isArmed) ?? isArmed
        regionState = try c.decodeIfPresent(RegionState.self, forKey: .regionState) ?? regionState
        lastTriggered = try c.decodeIfPresent(Date.self, forKey: .lastTriggered)
    }
}
