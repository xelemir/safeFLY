//
//  SpotWeather.swift
//  safeFLY
//
//  The flight weather right now, for many places at once: what the map layer and the sheet of a
//  tapped spot need. Same sources and same verdict as the weather tab (DFS wind and rain where
//  it has them, Open-Meteo for the rest), but only the current hour.
//

import CoreLocation
import Foundation

nonisolated struct SpotWeather: Sendable {
    let winds: [DIPULWeatherData.WindAtHeight]
    let gust: Double
    let visibility: Double
    let rain: Double
    let snow: Double
    let precipChance: Int
    let weathercode: Int
    let temperature: Double
    let isNight: Bool
    let fetchedAt: Date

    /// The wind at `height`, or at 10 m below that and without wind aloft.
    func wind(at height: Int) -> DIPULWeatherData.WindAtHeight? {
        WeatherViewModel.wind(at: max(height, 10), in: winds) ?? winds.first { $0.heightMeters == 10 }
    }
}

extension SpotWeather {
    func assessment(at height: Int, limits: FlightLimits, kp: Int?) -> FlightAssessment? {
        guard let wind = wind(at: height) else { return nil }
        return FlightAssessment.evaluate(
            FlightInputs(
                wind: wind.speed, windHeight: wind.heightMeters, gust: gust, visibility: visibility,
                rain: rain, snow: snow, precipChance: precipChance, precipChanceIsNextHour: true,
                weathercode: weathercode, temperature: temperature, isNight: isNight, kp: kp
            ),
            limits: limits
        )
    }
}

enum SpotWeatherService {
    /// One entry per coordinate, in the same order. nil where a value the verdict depends on is
    /// missing: unknown weather must never look like good weather.
    static func fetch(_ coordinates: [CLLocationCoordinate2D]) async throws -> [SpotWeather?] {
        guard !coordinates.isEmpty else { return [] }
        async let drone = DIPULWeatherService.fetchCurrentDroneWeather(for: coordinates)

        var components = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        components.queryItems = [
            URLQueryItem(name: "latitude", value: coordinates.map { decimal($0.latitude) }.joined(separator: ",")),
            URLQueryItem(name: "longitude", value: coordinates.map { decimal($0.longitude) }.joined(separator: ",")),
            URLQueryItem(name: "current", value: "temperature_2m,is_day,precipitation,weather_code,visibility,wind_speed_10m,wind_gusts_10m,wind_speed_80m,wind_speed_120m"),
            URLQueryItem(name: "hourly", value: "precipitation_probability"),
            URLQueryItem(name: "forecast_hours", value: "2"),
            URLQueryItem(name: "wind_speed_unit", value: "ms")
        ]
        let (data, response) = try await URLSession.shared.data(for: URLRequest(url: components.url!, timeoutInterval: 10))
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }

        let places = try decode(data)
        guard places.count == coordinates.count else { throw URLError(.cannotParseResponse) }
        let now = Date.now
        return zip(places, await drone).map { spot($0, drone: $1, fetchedAt: now) }
    }

    nonisolated struct Place: Decodable {
        struct Current: Decodable {
            let temperature_2m: Double?
            let is_day: Int?
            let precipitation: Double?
            let weather_code: Int?
            let visibility: Double?
            let wind_speed_10m: Double?
            let wind_gusts_10m: Double?
            let wind_speed_80m: Double?
            let wind_speed_120m: Double?
        }
        struct Hourly: Decodable {
            let precipitation_probability: [Int?]?
        }
        let current: Current
        let hourly: Hourly?
    }

    /// Open-Meteo answers with a list for several places, but with a bare object for one.
    nonisolated static func decode(_ data: Data) throws -> [Place] {
        let decoder = JSONDecoder()
        if let places = try? decoder.decode([Place].self, from: data) { return places }
        return [try decoder.decode(Place.self, from: data)]
    }

    static func spot(_ place: Place, drone: DIPULWeatherData.ForecastData?, fetchedAt: Date) -> SpotWeather? {
        let current = place.current
        var winds = drone?.winds ?? []
        if winds.isEmpty {
            winds = [(10, current.wind_speed_10m), (80, current.wind_speed_80m), (120, current.wind_speed_120m)].compactMap { height, speed in
                speed.map { DIPULWeatherData.WindAtHeight(heightMeters: height, speed: $0, directionDegrees: 0, gust: nil) }
            }
        }
        guard !winds.isEmpty,
              let gust = drone?.wind10m?.gust ?? current.wind_gusts_10m,
              let visibility = current.visibility,
              let rain = drone?.rainMmPerHour ?? current.precipitation,
              let temperature = drone?.temperatureCelsius ?? current.temperature_2m,
              let weathercode = current.weather_code,
              let isDay = current.is_day else { return nil }
        let chances = place.hourly?.precipitation_probability ?? []
        return SpotWeather(
            winds: winds, gust: gust, visibility: visibility, rain: rain, snow: drone?.snowCmPerHour ?? 0,
            precipChance: (chances.last ?? nil) ?? 0, weathercode: weathercode, temperature: temperature,
            isNight: isDay == 0, fetchedAt: fetchedAt
        )
    }

    private static func decimal(_ value: Double) -> String {
        String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), value)
    }
}
