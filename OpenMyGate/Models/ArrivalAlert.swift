import Foundation
import CoreLocation
import MapKit

/// What happens when the user arrives near the destination.
enum ArrivalAction: String, Codable, CaseIterable, Identifiable {
    case call
    case message

    var id: String { rawValue }

    var title: String {
        switch self {
        case .call: "Call"
        case .message: "Message"
        }
    }

    var systemImage: String {
        switch self {
        case .call: "phone.fill"
        case .message: "message.fill"
        }
    }
}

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

/// Who gets called or messaged.
struct Recipient: Codable, Equatable {
    var name: String
    var phoneNumber: String

    var displayName: String { name.isEmpty ? phoneNumber : name }

    /// Digits and a leading "+" only, as required by `tel:` / `sms:` URLs.
    var dialableNumber: String {
        phoneNumber.filter { "+0123456789".contains($0) }
    }

    var telURL: URL? { URL(string: "tel://\(dialableNumber)") }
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

/// The single arrival alert the app manages.
struct ArrivalAlert: Codable, Equatable {
    static let radiusRange: ClosedRange<Double> = 100...2000
    static let radiusStep: Double = 50

    var destination: Destination?
    var radius: Double = 200
    var action: ArrivalAction = .call
    var recipient: Recipient?
    var message: String = "I've arrived 👋"
    var onlyWhenDriving: Bool = false
    var disarmAfterTrigger: Bool = false
    var isArmed: Bool = false

    var regionState: RegionState = .unknown
    var lastTriggered: Date?

    var trimmedMessage: String {
        message.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Everything needed to arm the alert is filled in.
    var isComplete: Bool {
        guard destination != nil, let recipient, !recipient.dialableNumber.isEmpty else { return false }
        return action == .call || !trimmedMessage.isEmpty
    }

    /// Changes whenever the monitored region must be re-registered; nil when disarmed.
    var monitoringSignature: String? {
        guard isArmed, let destination else { return nil }
        return String(format: "%.6f,%.6f,%.0f", destination.latitude, destination.longitude, radius)
    }
}
