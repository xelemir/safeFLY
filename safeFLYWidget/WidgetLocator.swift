//
//  WidgetLocator.swift
//  safeFLYWidget
//
//  One position fix for the widget. Everything runs on the main actor: a location manager
//  created on a thread without a run loop never calls its delegate.
//

import CoreLocation

@MainActor
final class WidgetLocator: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var waiting: CheckedContinuation<CLLocationCoordinate2D?, Never>?

    /// The current position, or nil when the widget may not ask or gets no answer in time.
    func locate() async -> CLLocationCoordinate2D? {
        guard manager.isAuthorizedForWidgetUpdates else { return nil }
        if let known = manager.location, known.timestamp.timeIntervalSinceNow > -15 * 60 { return known.coordinate }

        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
        return await withCheckedContinuation { continuation in
            waiting = continuation
            manager.requestLocation()
            Task {
                try? await Task.sleep(for: .seconds(6))
                finish(manager.location?.coordinate)
            }
        }
    }

    private func finish(_ coordinate: CLLocationCoordinate2D?) {
        waiting?.resume(returning: coordinate)
        waiting = nil
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let coordinate = locations.last?.coordinate
        MainActor.assumeIsolated { finish(coordinate) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) {
        MainActor.assumeIsolated { finish(nil) }
    }
}
