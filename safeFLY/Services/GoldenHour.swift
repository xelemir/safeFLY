//
//  GoldenHour.swift
//  safeFLY
//
//  When the light is golden (sun between 4° below and 6° above the horizon) and whether the
//  forecast lets it through. Clouds decide: low ones hide the sun, some high ones catch colour.
//

import Foundation
import CoreLocation

/// How promising the light is. The thresholds are a starting point, not a measured model.
nonisolated enum GoldenLight: String, Codable {
    /// Clear enough, with high or mid clouds that can light up.
    case colorful
    /// Hardly any clouds: plain golden light.
    case clear
    case unlikely
    /// The forecast is missing a value, so nothing is promised.
    case unknown

    static func evaluate(low: Int?, mid: Int?, high: Int?, precipitation: Double?, visibility: Double?) -> GoldenLight {
        guard let low, let mid, let high, let precipitation, let visibility else { return .unknown }
        guard low < 30, precipitation < 0.1, visibility > 10_000 else { return .unlikely }
        switch max(mid, high) {
        case ..<20: return .clear
        case ...70: return .colorful
        default: return .unlikely
        }
    }

    var isPromising: Bool { self == .colorful || self == .clear }

    var title: String {
        switch self {
        case .colorful: return NSLocalizedString("Colourful sky possible", comment: "Golden hour: some high clouds may light up")
        case .clear: return NSLocalizedString("Clear golden light", comment: "Golden hour: hardly any clouds")
        case .unlikely: return NSLocalizedString("Too cloudy or wet", comment: "Golden hour: no nice light expected")
        case .unknown: return NSLocalizedString("Light unknown", comment: "Golden hour: forecast data is missing")
        }
    }
}

nonisolated struct GoldenHour: Codable, Equatable, Identifiable {
    enum Kind: String, Codable { case morning, evening }

    let kind: Kind
    let start: Date
    let end: Date
    let light: GoldenLight

    var id: String { "goldenhour.\(kind.rawValue).\(Int(start.timeIntervalSince1970 / 43_200))" }

    static let lowerAltitude = -4.0
    static let upperAltitude = 6.0

    /// Start and end on the day around `noon`; nil where the sun doesn't cross both altitudes.
    static func times(_ kind: Kind, noon: Date, coordinate: CLLocationCoordinate2D) -> (start: Date, end: Date)? {
        let rising = kind == .morning
        guard case .time(let low) = SolarTime.event(altitude: lowerAltitude, rising: rising, noon: noon, coordinate: coordinate),
              case .time(let high) = SolarTime.event(altitude: upperAltitude, rising: rising, noon: noon, coordinate: coordinate)
        else { return nil }
        return rising ? (low, high) : (high, low)
    }

    /// Golden hours that aren't over yet, today and tomorrow, earliest first.
    static func upcoming(after now: Date, coordinate: CLLocationCoordinate2D, weather: WeatherResponse) -> [GoldenHour] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = weather.timeZone
        guard let noon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: now) else { return [] }

        return (0...1).compactMap { calendar.date(byAdding: .day, value: $0, to: noon) }
            .flatMap { noon in
                [Kind.morning, .evening].compactMap { kind -> GoldenHour? in
                    guard let (start, end) = times(kind, noon: noon, coordinate: coordinate), end > now else { return nil }
                    return GoldenHour(kind: kind, start: start, end: end, light: light(from: start, to: end, weather: weather))
                }
            }
            .sorted { $0.start < $1.start }
    }

    static func light(from start: Date, to end: Date, weather: WeatherResponse) -> GoldenLight {
        guard let hourly = weather.hourly else { return .unknown }
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.timeZone = weather.timeZone
        parser.dateFormat = "yyyy-MM-dd'T'HH:mm"
        let times = hourly.time.map { parser.date(from: $0) ?? .distantPast }

        let middle = start.addingTimeInterval(end.timeIntervalSince(start) / 2)
        guard let index = times.indices.min(by: { abs(times[$0].timeIntervalSince(middle)) < abs(times[$1].timeIntervalSince(middle)) }),
              abs(times[index].timeIntervalSince(middle)) <= 1800 else { return .unknown }

        func value<T>(_ values: [T]?, _ i: Int) -> T? { values.flatMap { $0.indices.contains(i) ? $0[i] : nil } }
        // Open-Meteo's precipitation is the sum of the hour before the timestamp.
        let wet = times.indices.filter { times[$0] > start && times[$0] < end.addingTimeInterval(3600) }.map { value(hourly.precipitation, $0) }
        return GoldenLight.evaluate(
            low: value(hourly.cloudcoverLow, index),
            mid: value(hourly.cloudcoverMid, index),
            high: value(hourly.cloudcoverHigh, index),
            precipitation: wet.isEmpty || wet.contains { $0 == nil } ? nil : wet.compactMap { $0 }.max(),
            visibility: value(hourly.visibility, index)
        )
    }
}
