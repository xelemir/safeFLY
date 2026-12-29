//
//  FlightWeatherMap.swift
//  safeFLY
//
//  The weather behind the map's flight weather layer: a grid fixed to the ground, so panning
//  only loads the squares that come into view.
//

import Combine
import MapKit

/// One square of the grid. Sizes are in hundredths of a degree, which keeps the keys exact.
nonisolated struct WeatherCell: Hashable, Sendable {
    let step: Int
    let row: Int
    let column: Int

    /// Wider than high in degrees, which is about square on the ground in Europe.
    static let widthFactor = 1.5
    static let steps = [2, 3, 5, 7, 10, 15, 20, 30, 50, 75, 100]
    static let maximumCount = 40

    private var height: Double { Double(step) / 100 }
    var south: Double { Double(row) * height }
    var north: Double { Double(row + 1) * height }
    var west: Double { Double(column) * height * Self.widthFactor }
    var east: Double { Double(column + 1) * height * Self.widthFactor }
    var center: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: (south + north) / 2, longitude: (west + east) / 2)
    }

    static func containing(_ coordinate: CLLocationCoordinate2D, step: Int) -> WeatherCell {
        let height = Double(step) / 100
        return WeatherCell(
            step: step,
            row: Int((coordinate.latitude / height).rounded(.down)),
            column: Int((coordinate.longitude / (height * widthFactor)).rounded(.down))
        )
    }

    /// The finest grid that covers `region` with few enough squares; nil when zoomed out too far.
    static func grid(for region: MKCoordinateRegion) -> [WeatherCell]? {
        let (latitude, longitude) = (region.center.latitude, region.center.longitude)
        let (dLat, dLon) = (region.span.latitudeDelta / 2, region.span.longitudeDelta / 2)
        guard dLat > 0, dLon > 0, latitude + dLat < 85, latitude - dLat > -85 else { return nil }
        for step in steps {
            let low = containing(CLLocationCoordinate2D(latitude: latitude - dLat, longitude: longitude - dLon), step: step)
            let high = containing(CLLocationCoordinate2D(latitude: latitude + dLat, longitude: longitude + dLon), step: step)
            guard (high.row - low.row + 1) * (high.column - low.column + 1) <= maximumCount else { continue }
            return (low.row...high.row).flatMap { row in
                (low.column...high.column).map { WeatherCell(step: step, row: row, column: $0) }
            }
        }
        return nil
    }
}

@MainActor
final class FlightWeatherMap: ObservableObject {
    enum Status { case loading, ready, failed, zoomedOut }

    @Published private(set) var status: Status = .loading
    @Published private(set) var visibleCells: [WeatherCell] = []
    /// The middle of the map when it last came to rest: what the legend speaks about.
    @Published private(set) var center: CLLocationCoordinate2D?
    @Published private(set) var weather: [WeatherCell: SpotWeather] = [:]
    @Published private(set) var ceilings: [HeightCeiling] = []

    static let maximumAge: TimeInterval = 30 * 60
    private var ceilingsFetchedAt: Date?
    private var updateTask: Task<Void, Never>?

    /// Loads what is missing in `region`, once the map has come to rest.
    func update(for region: MKCoordinateRegion) {
        updateTask?.cancel()
        center = region.center
        weather = weather.filter { Date.now.timeIntervalSince($0.value.fetchedAt) < Self.maximumAge }
        guard let cells = WeatherCell.grid(for: region) else {
            visibleCells = []
            status = .zoomedOut
            return
        }
        visibleCells = cells
        let missing = cells.filter { weather[$0] == nil }
        if missing.isEmpty { status = .ready } else { status = .loading }

        updateTask = Task {
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            await loadCeilingsIfNeeded()
            guard !Task.isCancelled, !missing.isEmpty else { return }
            do {
                let spots = try await SpotWeatherService.fetch(missing.map(\.center))
                guard !Task.isCancelled else { return }
                for (cell, spot) in zip(missing, spots) { weather[cell] = spot }
                status = .ready
            } catch {
                guard !Task.isCancelled else { return }
                status = .failed
            }
        }
    }

    func stop() {
        updateTask?.cancel()
        visibleCells = []
    }

    func weather(at coordinate: CLLocationCoordinate2D) -> SpotWeather? {
        guard let step = visibleCells.first?.step else { return nil }
        return weather[.containing(coordinate, step: step)]
    }

    /// The height the weather is rated at: the pilot's own, or less where a zone begins below it.
    func ratedHeight(at coordinate: CLLocationCoordinate2D, flightHeight: Int) -> Int {
        let point = MapCoordinate(coordinate)
        return ceilings.filter { $0.meters < flightHeight && $0.contains(point) }.map(\.meters).min() ?? flightHeight
    }

    /// Best effort: without the ceilings the weather is rated at the pilot's own height, which
    /// is the windier one.
    private func loadCeilingsIfNeeded() async {
        if let ceilingsFetchedAt, Date.now.timeIntervalSince(ceilingsFetchedAt) < 24 * 3600 { return }
        guard let fetched = try? await HeightCeilingService.fetch() else { return }
        ceilings = fetched
        ceilingsFetchedAt = .now
    }
}
