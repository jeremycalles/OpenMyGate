import Foundation
import MapKit
import Combine

/// Address autocomplete (MKLocalSearchCompleter) and reverse geocoding for map taps.
@MainActor
final class AddressSearch: NSObject, ObservableObject {
    @Published var query = "" {
        didSet {
            if query.trimmingCharacters(in: .whitespaces).isEmpty {
                results = []
            } else {
                completer.queryFragment = query
            }
        }
    }
    @Published private(set) var results: [MKLocalSearchCompletion] = []

    private let completer = MKLocalSearchCompleter()

    override init() {
        super.init()
        completer.delegate = self
        completer.resultTypes = [.address, .pointOfInterest]
    }

    func resolve(_ completion: MKLocalSearchCompletion) async -> Destination? {
        let request = MKLocalSearch.Request(completion: completion)
        guard let item = try? await MKLocalSearch(request: request).start().mapItems.first else { return nil }
        return Destination(mapItem: item, fallbackName: completion.title, fallbackAddress: completion.subtitle)
    }

    static func reverseGeocode(_ coordinate: CLLocationCoordinate2D) async -> Destination {
        let location = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        if let request = MKReverseGeocodingRequest(location: location),
           let item = try? await request.mapItems.first {
            var destination = Destination(mapItem: item, fallbackName: "Dropped pin")
            // Keep the exact tapped point, not the snapped address location.
            destination.latitude = coordinate.latitude
            destination.longitude = coordinate.longitude
            return destination
        }
        return Destination(
            name: "Dropped pin",
            address: String(format: "%.5f, %.5f", coordinate.latitude, coordinate.longitude),
            latitude: coordinate.latitude,
            longitude: coordinate.longitude
        )
    }
}

extension AddressSearch: MKLocalSearchCompleterDelegate {
    nonisolated func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        MainActor.assumeIsolated {
            results = query.isEmpty ? [] : completer.results
        }
    }

    nonisolated func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {
        MainActor.assumeIsolated {
            results = []
        }
    }
}
