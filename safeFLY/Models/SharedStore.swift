//
//  SharedStore.swift
//  safeFLY
//
//  What the app and the widget share through the app group: the drone class and the pilot's
//  last known position. Either side may find a newer position, so both write it.
//

import Foundation
import CoreLocation

nonisolated enum SharedStore {
    /// Set from the build setting APP_BUNDLE_ID, so a build signed by someone else gets its own group.
    static let defaults: UserDefaults = {
        let group = Bundle.main.object(forInfoDictionaryKey: "AppGroupIdentifier") as? String
        return group.flatMap(UserDefaults.init(suiteName:)) ?? .standard
    }()

    static var droneClass: DroneClass {
        get { defaults.string(forKey: "droneClass").flatMap(DroneClass.init(rawValue:)) ?? .c0 }
        set { defaults.set(newValue.rawValue, forKey: "droneClass") }
    }

    static var droneModel: DroneModel? {
        get { defaults.string(forKey: "droneModel").flatMap(DroneModel.init(rawValue:)) }
        set { defaults.set(newValue?.rawValue, forKey: "droneModel") }
    }

    static var flightHeight: Int {
        get { defaults.object(forKey: "flightHeight") as? Int ?? 100 }
        set { defaults.set(newValue, forKey: "flightHeight") }
    }

    /// Rounded to two decimals (about 1 km): enough for weather, and no exact position is kept or sent.
    static var lastLocation: CLLocationCoordinate2D? {
        get {
            guard let pair = defaults.array(forKey: "lastLocation") as? [Double], pair.count == 2 else { return nil }
            return CLLocationCoordinate2D(latitude: pair[0], longitude: pair[1])
        }
        set { defaults.set(newValue.map { [rounded($0.latitude), rounded($0.longitude)] }, forKey: "lastLocation") }
    }

    /// Returns whether the rounded position changed.
    @discardableResult
    static func update(location: CLLocationCoordinate2D) -> Bool {
        let old = lastLocation
        guard old?.latitude != rounded(location.latitude) || old?.longitude != rounded(location.longitude) else { return false }
        lastLocation = location
        return true
    }

    private static func rounded(_ degrees: Double) -> Double { (degrees * 100).rounded() / 100 }
}
