//
//  FlightWidget.swift
//  safeFLYWidget
//
//  The weather tab's verdict on the Home Screen and Lock Screen, with the next golden hour.
//  It says nothing about geozones: the verdict is about the weather only.
//

import CoreLocation
import SwiftUI
import WidgetKit

@main
struct FlightWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "FlightWeather", provider: FlightProvider()) { entry in
            FlightWidgetView(entry: entry)
                .containerBackground(DS.Palette.card, for: .widget)
        }
        .configurationDisplayName(NSLocalizedString("Flight weather", comment: "Widget name"))
        .description(NSLocalizedString("Whether the weather is good to fly where you are, and the next golden hour.", comment: "Widget description"))
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular])
    }
}

// MARK: - Entries

/// One hour of the forecast, ready to draw.
nonisolated struct FlightHour: Codable {
    let date: Date
    let condition: Int
    let summary: String?
    let wind: String
    /// nil in an hour saved before the flight height existed.
    let windHeight: Int?
    let gust: String
    let place: String?
    let golden: GoldenHour?
    let timeZoneID: String
    let fetchedAt: Date
}

nonisolated struct FlightEntry: TimelineEntry {
    enum Content {
        case hour(FlightHour)
        case noLocation
        case unavailable
    }

    let date: Date
    let content: Content
}

// MARK: - Provider

nonisolated struct FlightProvider: TimelineProvider {
    /// Hours drawn from one forecast before the widget calls it outdated.
    private static let hours = 6

    func placeholder(in context: Context) -> FlightEntry { .sample }

    func getSnapshot(in context: Context, completion: @escaping (FlightEntry) -> Void) {
        if context.isPreview { return completion(.sample) }
        nonisolated(unsafe) let completion = completion
        Task { @MainActor in completion(await Self.entries().first ?? .sample) }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<FlightEntry>) -> Void) {
        nonisolated(unsafe) let completion = completion
        Task { @MainActor in
            let entries = await Self.entries()
            var failed = true
            if case .hour(let hour)? = entries.first?.content { failed = hour.fetchedAt.timeIntervalSinceNow < -60 }
            completion(Timeline(entries: entries, policy: .after(.now.addingTimeInterval(failed ? 15 * 60 : 45 * 60))))
        }
    }

    @MainActor
    private static func entries() async -> [FlightEntry] {
        if let here = await WidgetLocator().locate() { SharedStore.update(location: here) }
        guard let coordinate = SharedStore.lastLocation else { return [FlightEntry(date: .now, content: .noLocation)] }

        let weather = WeatherViewModel()
        weather.droneClass = SharedStore.droneClass
        weather.droneModel = SharedStore.droneModel
        weather.flightHeight = SharedStore.flightHeight
        if await weather.load(for: coordinate), let response = weather.currentWeather {
            let golden = GoldenHour.upcoming(after: .now, coordinate: coordinate, weather: response)
            let hours = weather.hourAssessments
            let fetched = Date.now
            let result = hours.indices.prefix(Self.hours).map { index in
                let hour = hours[index]
                let date = index == 0 ? fetched : hour.forecast.time
                let first = index == 0
                return FlightHour(
                    date: date,
                    condition: hour.assessment.condition.rawValue,
                    summary: weather.windowSummary(Array(hours.dropFirst(index)), at: date),
                    wind: speed(first ? weather.currentWind?.speed : weather.ratedWind(for: hour.forecast)?.speed),
                    windHeight: first ? weather.currentWind?.heightMeters : weather.ratedWind(for: hour.forecast)?.heightMeters,
                    gust: speed(first ? weather.currentGust : hour.forecast.windgust),
                    place: weather.locationName?.components(separatedBy: ",").first,
                    golden: golden.first { $0.end > date },
                    timeZoneID: response.timeZone.identifier,
                    fetchedAt: fetched
                )
            }
            SharedStore.defaults.set(try? JSONEncoder().encode(result), forKey: "widgetHours")
            return timeline(result)
        }

        // No connection: keep what the last good forecast said about the hours still ahead.
        let saved = SharedStore.defaults.data(forKey: "widgetHours").flatMap { try? JSONDecoder().decode([FlightHour].self, from: $0) } ?? []
        return timeline(saved)
    }

    private static func timeline(_ hours: [FlightHour]) -> [FlightEntry] {
        guard let last = hours.last else { return [FlightEntry(date: .now, content: .unavailable)] }
        let end = last.date.addingTimeInterval(3600)
        guard end > .now else { return [FlightEntry(date: .now, content: .unavailable)] }
        let current = hours.lastIndex { $0.date <= .now } ?? 0
        return hours[current...].map { FlightEntry(date: $0.date, content: .hour($0)) } + [FlightEntry(date: end, content: .unavailable)]
    }

    @MainActor
    private static func speed(_ value: Double?) -> String { value.map(WeatherFormat.speed) ?? "–" }
}

extension FlightEntry {
    nonisolated static var sample: FlightEntry {
        let now = Date.now
        return FlightEntry(date: now, content: .hour(FlightHour(
            date: now, condition: 0, summary: nil, wind: (3.4).formatted(), windHeight: 50, gust: (5.1).formatted(), place: "Berlin",
            golden: GoldenHour(kind: .evening, start: now.addingTimeInterval(7200), end: now.addingTimeInterval(11_400), light: .colorful),
            timeZoneID: TimeZone.current.identifier, fetchedAt: now
        )))
    }
}

// MARK: - Views

struct FlightWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: FlightEntry

    var body: some View {
        switch entry.content {
        case .hour(let hour):
            switch family {
            case .accessoryRectangular: lockScreen(hour)
            case .systemMedium:
                HStack(alignment: .top, spacing: 16) {
                    verdict(hour)
                    Divider()
                    golden(hour)
                }
            default: verdict(hour)
            }
        case .noLocation:
            message("location.slash", NSLocalizedString("No location yet. Open safeFLY and allow access.", comment: "Widget without a position"))
        case .unavailable:
            message("arrow.clockwise.icloud", NSLocalizedString("Forecast outdated. Open safeFLY.", comment: "Widget without a current forecast"))
        }
    }

    private func condition(_ hour: FlightHour) -> FlightCondition { FlightCondition(rawValue: hour.condition) ?? .poor }

    private func verdict(_ hour: FlightHour) -> some View {
        let condition = condition(hour)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: condition.symbol).foregroundStyle(condition.color)
                Text(hour.place ?? NSLocalizedString("Unknown Location", comment: "Unknown location placeholder"))
                    .font(.caption)
                    .foregroundStyle(DS.Palette.secondaryInk)
                    .lineLimit(1)
            }
            Text(condition.title).font(.headline).foregroundStyle(DS.Palette.ink).lineLimit(2).minimumScaleFactor(0.8)
            if let summary = hour.summary {
                Text(summary).font(.caption).foregroundStyle(DS.Palette.secondaryInk).lineLimit(2)
            }
            Spacer(minLength: 0)
            Text(windText(hour))
                .font(.caption)
                .foregroundStyle(DS.Palette.ink)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
            Text(String(format: NSLocalizedString("As of %@", comment: "Widget: time the forecast was loaded"), hour.fetchedAt.formatted(date: .omitted, time: .shortened)))
                .font(.caption2)
                .foregroundStyle(DS.Palette.secondaryInk)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func windText(_ hour: FlightHour) -> String {
        guard let height = hour.windHeight else {
            return String(format: NSLocalizedString("Wind %@, gusts %@ m/s", comment: "Widget: wind and gust speed"), hour.wind, hour.gust)
        }
        return String(format: NSLocalizedString("Wind %@ m/s at %ld m\nGusts %@ m/s", comment: "Widget: wind speed at a height above ground, and gust speed"), hour.wind, height, hour.gust)
    }

    private func golden(_ hour: FlightHour) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(NSLocalizedString("Golden hour", comment: "Golden hour heading"), systemImage: "sun.horizon.fill")
                .font(.caption)
                .foregroundStyle(DS.Palette.secondaryInk)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            if let golden = hour.golden {
                Text(span(golden, hour)).font(.headline).foregroundStyle(DS.Palette.ink).minimumScaleFactor(0.7).lineLimit(2)
                Text(golden.light.title).font(.caption).foregroundStyle(DS.Palette.secondaryInk).lineLimit(3)
            } else {
                Text(verbatim: "–").foregroundStyle(DS.Palette.secondaryInk)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func lockScreen(_ hour: FlightHour) -> some View {
        let condition = condition(hour)
        return VStack(alignment: .leading, spacing: 1) {
            Label(condition.title, systemImage: condition.symbol).font(.headline).lineLimit(1).minimumScaleFactor(0.7)
            if let summary = hour.summary { Text(summary).font(.caption).lineLimit(1).minimumScaleFactor(0.8) }
            if let golden = hour.golden {
                Label(span(golden, hour), systemImage: golden.light.isPromising ? "sun.horizon.fill" : "sun.horizon")
                    .font(.caption)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func span(_ golden: GoldenHour, _ hour: FlightHour) -> String {
        let zone = TimeZone(identifier: hour.timeZoneID) ?? .current
        return "\(WeatherFormat.dayTime(golden.start, in: zone, now: entry.date)) – \(WeatherFormat.time(golden.end, in: zone))"
    }

    private func message(_ symbol: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: symbol)
            Text(text).font(.caption)
        }
        .foregroundStyle(DS.Palette.secondaryInk)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}
