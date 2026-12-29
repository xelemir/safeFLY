//
//  FlightWeatherViews.swift
//  safeFLY
//
//  The flight weather on the map tab: the tint with its legend, and the card in the sheet of a
//  tapped spot. Both say that they speak about the weather only: green is no permission.
//

import CoreLocation
import SwiftUI

/// Its own view, so the tint is only worked out when the weather or the pilot's settings
/// change, not on every frame of a pan.
struct FlightWeatherLayer: View {
    @ObservedObject var map: FlightWeatherMap
    @EnvironmentObject private var weather: WeatherViewModel

    var body: some View {
        FlightWeatherNativeOverlay(tint: FlightWeatherTint(
            map: map, flightHeight: weather.flightHeight, limits: weather.limits,
            kp: weather.kpForecast?.value(at: .now)
        ))
        .task { weather.updateKpIfNeeded() }
    }
}

/// The verdict in the middle of the map in words, so the tint never speaks through colour alone.
struct FlightWeatherLegend: View {
    @ObservedObject var map: FlightWeatherMap
    @EnvironmentObject private var weather: WeatherViewModel

    var body: some View {
        VStack {
            Spacer()
            HStack {
                panel
                Spacer(minLength: 0)
            }
        }
        .padding(.leading, 16)
        .padding(.bottom, 44) // above the geodata credit
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private var panel: some View {
        if #available(iOS 26.0, *) {
            content.glassEffect(in: RoundedRectangle(cornerRadius: DS.Radius.tile))
        } else {
            content.background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: DS.Radius.tile))
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 3) {
            if let center = map.center, let spot = map.weather(at: center),
               let verdict = spot.assessment(at: height(center), limits: weather.limits, kp: weather.kpForecast?.value(at: .now)) {
                Label {
                    Text(verdict.condition.title).foregroundStyle(DS.Palette.ink)
                } icon: {
                    Image(systemName: verdict.condition.symbol).foregroundStyle(verdict.condition.color)
                }
                .font(.dsLabel.weight(.semibold))
                Text(String(
                    format: NSLocalizedString("Map centre: wind at %ld m, %@", comment: "Map legend: height the wind is rated at, and time of the data"),
                    spot.wind(at: height(center))?.heightMeters ?? 10,
                    WeatherFormat.time(spot.fetchedAt, in: .current)
                ))
            } else {
                Text(placeholder)
            }
            Text(NSLocalizedString("Weather only, not a permission to fly", comment: "Under a flight weather verdict on the map"))
            Text(NSLocalizedString("Weather: Open-Meteo, DFS", comment: "Credit for the weather on the map"))
                .font(.caption2)
        }
        .font(.dsCaption)
        .foregroundStyle(DS.Palette.secondaryInk)
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .accessibilityElement(children: .combine)
    }

    private func height(_ center: CLLocationCoordinate2D) -> Int {
        map.ratedHeight(at: center, flightHeight: weather.flightHeight)
    }

    private var placeholder: String {
        switch map.status {
        case .loading: NSLocalizedString("Loading weather…", comment: "Map legend while the weather loads")
        case .zoomedOut: NSLocalizedString("Zoom in to see the flight weather", comment: "Map legend when the map shows too large an area")
        case .ready, .failed: NSLocalizedString("Weather unavailable here", comment: "Map legend and spot sheet without weather data")
        }
    }
}

/// The weather at a tapped spot, up to the height a drone can use there.
struct SpotWeatherSection: View {
    let coordinate: CLLocationCoordinate2D
    /// Where a zone begins above this spot, in metres above ground.
    let ceiling: Int?

    @EnvironmentObject private var weather: WeatherViewModel
    @State private var spot: SpotWeather?
    @State private var isLoading = true

    private var ratedHeight: Int { min(ceiling ?? .max, weather.flightHeight) }

    /// The usual heights as far as the drone may climb here, and that limit itself.
    static func heights(upTo limit: Int) -> [Int] {
        Set(DroneSettings.flightHeights.filter { $0 <= limit } + [max(limit, 10)]).sorted(by: >)
    }

    var body: some View {
        DSSection(title: NSLocalizedString("Flight weather", comment: "Section of the spot sheet")) {
            VStack(alignment: .leading, spacing: 14) {
                if let spot, let verdict = spot.assessment(at: ratedHeight, limits: weather.limits, kp: weather.kpForecast?.value(at: .now)) {
                    header(verdict.condition)
                    winds(spot)
                    ForEach(verdict.factors, id: \.self) { InfoNote(text: $0.text, symbol: $0.symbol) }
                } else {
                    Text(isLoading
                        ? NSLocalizedString("Loading weather…", comment: "Map legend while the weather loads")
                        : NSLocalizedString("Weather unavailable here", comment: "Map legend and spot sheet without weather data"))
                        .font(.dsBody)
                        .foregroundStyle(DS.Palette.secondaryInk)
                }
                Divider()
                VStack(alignment: .leading, spacing: 4) {
                    Text(NSLocalizedString("Weather only, not a permission to fly", comment: "Under a flight weather verdict on the map"))
                    Text(NSLocalizedString("Weather: Open-Meteo, DFS", comment: "Credit for the weather on the map"))
                }
                .font(.dsCaption)
                .foregroundStyle(DS.Palette.secondaryInk)
            }
            .padding(DS.Space.card)
            .frame(maxWidth: .infinity, alignment: .leading)
            .dsCard()
        }
        .task(id: MapCoordinate(coordinate)) {
            weather.updateKpIfNeeded()
            isLoading = true
            spot = nil
            // About 1 km: enough for weather, and the exact spot stays on the device.
            let rounded = CLLocationCoordinate2D(
                latitude: (coordinate.latitude * 100).rounded() / 100,
                longitude: (coordinate.longitude * 100).rounded() / 100
            )
            let result = try? await SpotWeatherService.fetch([rounded]).first
            guard !Task.isCancelled else { return }
            spot = result ?? nil
            isLoading = false
        }
    }

    private func header(_ condition: FlightCondition) -> some View {
        HStack(spacing: 14) {
            IconTile(symbol: condition.symbol, tint: condition.color)
            VStack(alignment: .leading, spacing: 2) {
                Text(condition.title).font(.dsCardTitle)
                Text(String(
                    format: (ceiling ?? .max) < weather.flightHeight
                        ? NSLocalizedString("Up to %ld m: a zone begins above", comment: "Spot sheet: the weather is rated below the zone that begins at this height")
                        : NSLocalizedString("At your flight height of %ld m", comment: "Spot sheet: the weather is rated at the height from the settings"),
                    ratedHeight
                ))
                .font(.dsLabel)
                .foregroundStyle(DS.Palette.secondaryInk)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func winds(_ spot: SpotWeather) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
            ForEach(Self.heights(upTo: ratedHeight), id: \.self) { height in
                if let wind = spot.wind(at: height), wind.heightMeters == max(height, 10) {
                    row("\(NSLocalizedString("Wind", comment: "Wind metric")) \(wind.heightMeters) m", wind.speed, level: weather.limits.windLevel(wind.speed))
                }
            }
            row(NSLocalizedString("Gusts", comment: "Wind gusts metric"), spot.gust, level: weather.limits.gustLevel(spot.gust))
        }
        .font(.dsBody)
    }

    private func row(_ title: String, _ speed: Double, level: FlightCondition) -> some View {
        GridRow {
            Text(title).foregroundStyle(DS.Palette.secondaryInk)
            Text("\(WeatherFormat.speed(speed)) m/s").monospacedDigit().gridColumnAlignment(.trailing)
            Image(systemName: level.symbol).foregroundStyle(level.color).accessibilityLabel(level.title)
        }
    }
}
