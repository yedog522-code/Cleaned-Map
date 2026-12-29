import CoreLocation
import Foundation
import MapKit

struct DrivingETA {
    let distance: CLLocationDistance
    let duration: TimeInterval

    // calculateETA returns the preferred trip, without a route ID or geometry.
    func matches(_ meters: CLLocationDistance) -> Bool {
        meters > 0 && distance.isFinite && distance > 0 && duration.isFinite && duration > 0
            && abs(distance - meters) <= max(40, min(400, meters * 0.05))
    }
}

@MainActor
protocol DrivingETAProvider: AnyObject {
    func drivingETA(from origin: CLLocationCoordinate2D, to destination: Place) async throws -> DrivingETA
}

extension AppleMapKitProvider: DrivingETAProvider {}

@MainActor
protocol MapDataProvider: AnyObject {
    var source: MapDataSource { get }

    func autocomplete(query: String, near coordinate: CLLocationCoordinate2D?) async throws -> [SearchSuggestion]
    func search(query: String, near coordinate: CLLocationCoordinate2D?, region: MKCoordinateRegion?) async throws -> [Place]
    func nearby(category: PlaceCategory, near coordinate: CLLocationCoordinate2D) async throws -> [Place]
    func resolve(_ suggestion: SearchSuggestion, near coordinate: CLLocationCoordinate2D?) async throws -> Place
    func reverseGeocode(_ coordinate: CLLocationCoordinate2D) async throws -> Place
    func routes(from origin: CLLocationCoordinate2D, to destination: Place, mode: TransportMode) async throws -> [PlannedRoute]
    /// Looks up the provider's real POI category for a saved place that has no `categoryCode`.
    /// Throws when the request fails or is rate-limited so the caller can retry later.
    func lookupStructuredCategory(for place: Place) async throws -> Place?
    /// Resolves a search suggestion's provider category when the completion itself has none.
    func lookupSuggestionCategory(_ suggestion: SearchSuggestion) async throws -> SearchSuggestion
}

extension MapDataProvider {
    func lookupSuggestionCategory(_ suggestion: SearchSuggestion) async throws -> SearchSuggestion {
        suggestion
    }
}

@MainActor
enum MapProviderRegistry {
    static func provider(for source: MapDataSource, settings: SettingsStore) -> MapDataProvider {
        switch source {
        case .appleMapKit:
            return AppleMapKitProvider()
        case .amap:
            return AMapWebProvider(settings: settings)
        }
    }
}
