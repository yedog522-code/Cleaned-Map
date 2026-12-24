import CoreLocation
import Foundation
import MapKit

@MainActor
protocol MapDataProvider: AnyObject {
    var source: MapDataSource { get }

    func autocomplete(query: String, near coordinate: CLLocationCoordinate2D?) async throws -> [SearchSuggestion]
    func search(query: String, near coordinate: CLLocationCoordinate2D?, region: MKCoordinateRegion?) async throws -> [Place]
    func nearby(category: PlaceCategory, near coordinate: CLLocationCoordinate2D) async throws -> [Place]
    func resolve(_ suggestion: SearchSuggestion, near coordinate: CLLocationCoordinate2D?) async throws -> Place
    func reverseGeocode(_ coordinate: CLLocationCoordinate2D) async throws -> Place
    func routes(from origin: CLLocationCoordinate2D, to destination: Place, mode: TransportMode) async throws -> [PlannedRoute]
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
