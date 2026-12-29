//
//  WeatherPlace.swift
//  safeFLY
//

import CoreLocation

/// Which place the weather tab is about.
nonisolated enum WeatherPlace: String, CaseIterable, Sendable {
    case mine
    case map

    static let storageKey = "weatherPlace"

    /// The pilot's choice. Until they make one: their own location, if the app may see it.
    static func chosen(_ stored: String?, isAuthorized: Bool) -> WeatherPlace {
        stored.flatMap(WeatherPlace.init(rawValue:)) ?? (isAuthorized ? .mine : .map)
    }

    /// nil while the pilot's location is unknown: the weather of another place must not pass
    /// for theirs.
    func coordinate(
        isAuthorized: Bool,
        location: CLLocationCoordinate2D?,
        lastKnown: CLLocationCoordinate2D?,
        mapCenter: CLLocationCoordinate2D
    ) -> CLLocationCoordinate2D? {
        switch self {
        case .map: mapCenter
        case .mine: isAuthorized ? location ?? lastKnown : nil
        }
    }

    var title: String {
        switch self {
        case .mine: NSLocalizedString("My Location", comment: "Weather tab: weather at the pilot's own location")
        case .map: NSLocalizedString("Map Centre", comment: "Weather tab: weather at the middle of the map")
        }
    }
}
