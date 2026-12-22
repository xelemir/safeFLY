//
//  ScreenshotMode.swift
//  safeFLY
//
//  Debug-only helpers for producing App Store screenshots in the Simulator. Compiled out
//  of release builds. Driven entirely by launch arguments, e.g.
//
//    xcrun simctl launch booted com.gruettecloud.droneMaps -SFScreenshotWeather
//    xcrun simctl launch booted com.gruettecloud.droneMaps -SFScreenshotTap 48.7838,9.1720
//
//  -SFScreenshotWeather          Weather tab with a demo summer afternoon in Stuttgart
//                                (the map and zones always use live data).
//  -SFScreenshotScroll center    Scroll the weather tab to its middle or bottom.
//  -SFScreenshotHour n           Preselect hour n in the 24 h flight window.
//  -SFScreenshotWeatherState s   With -SFScreenshotWeather: loading, offline, service
//                                (full-screen errors) or stale (failed refresh banner).
//  -SFScreenshotTap lat,lon      Tap the map there, opening the zone sheet.
//  -SFScreenshotSettings         Open the Settings tab.
//  -SFScreenshotPass             Open Settings and push the drone pass page.
//  -SFScreenshotProvider id      Open Settings and push that provider's page (e.g. dipul).
//  -SFScreenshotSearch text      Open the search sheet with that query ("" for the empty page).
//  -SFScreenshotSheetLoading     With -SFScreenshotTap: keep the zone sheet in its skeleton.
//  -SFScreenshotSupport          Show the donation card at the top of Settings.
//                                Without it, screenshots never show that card.
//  -SFScreenshotNoDIPUL          With -SFScreenshotWeather: no DIPUL data (Open-Meteo wind profile).
//  -SFScreenshotKp 6             With -SFScreenshotWeather: Kp index from 21:00 to midnight.
//  -SFScreenshotOffline          Act as if there were no internet connection (search, weather).
//

#if DEBUG
import SwiftUI
import CoreLocation

enum ScreenshotMode {
    private static var arguments: [String] { CommandLine.arguments }

    private static func value(after flag: String) -> String? {
        guard let index = arguments.firstIndex(of: flag), arguments.indices.contains(index + 1) else { return nil }
        return arguments[index + 1]
    }

    static var showsWeather: Bool { arguments.contains("-SFScreenshotWeather") }
    static var opensSettings: Bool { arguments.contains("-SFScreenshotSettings") || opensPass || providerPage != nil }
    static var providerPage: String? { value(after: "-SFScreenshotProvider") }
    static var searchQuery: String? { value(after: "-SFScreenshotSearch") }
    static var holdsSheetLoading: Bool { arguments.contains("-SFScreenshotSheetLoading") }
    static var forcesSupportCard: Bool { arguments.contains("-SFScreenshotSupport") }
    static var forcesOffline: Bool { arguments.contains("-SFScreenshotOffline") }
    /// Any screenshot flag: keeps one-off prompts out of the pictures.
    static var isActive: Bool { arguments.contains { $0.hasPrefix("-SFScreenshot") } }
    static var opensPass: Bool { arguments.contains("-SFScreenshotPass") }

    static var weatherScrollAnchor: UnitPoint {
        switch value(after: "-SFScreenshotScroll") {
        case "center": return .center
        case "bottom": return .bottom
        default: return .top
        }
    }

    static var selectedHour: Int? { value(after: "-SFScreenshotHour").flatMap { Int($0) } }

    static var tapCoordinate: SearchCoordinate? {
        guard let raw = value(after: "-SFScreenshotTap") else { return nil }
        let parts = raw.split(separator: ",").compactMap { Double($0) }
        guard parts.count == 2 else { return nil }
        return SearchCoordinate(latitude: parts[0], longitude: parts[1])
    }

    @MainActor
    static func run(droneSettings: DroneSettings, weather: WeatherViewModel) async {
        if showsWeather {
            loadWeatherFixture(into: weather)
            switch value(after: "-SFScreenshotWeatherState") {
            case "loading": weather.applyLoadingFixture()
            case "offline": weather.apply(fixtureError: .offline, keepingForecast: false)
            case "service": weather.apply(fixtureError: .serviceUnavailable, keepingForecast: false)
            case "stale": weather.apply(fixtureError: .offline, keepingForecast: true)
            default: break
            }
            droneSettings.activeTab = 1
        }
        if let tap = tapCoordinate {
            // Give the map and its providers time to load before querying the zone.
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            droneSettings.simulatedTapCoordinate = tap
        }
    }

    // MARK: - Weather fixture

    /// A clear summer morning in Stuttgart at 9:41 (matching the App Store status bar): good to
    /// fly now, gusty early evening, night caution, good again the next morning.
    @MainActor
    private static func loadWeatherFixture(into weather: WeatherViewModel) {
        let zone = TimeZone(identifier: "Europe/Berlin")!
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let midnight = calendar.startOfDay(for: Date())
        let nowHour = 9
        let now = midnight.addingTimeInterval(Double(nowHour) * 3600 + 41 * 60)
        WeatherClock.override = now

        let stamp = DateFormatter()
        stamp.locale = Locale(identifier: "en_US_POSIX")
        stamp.timeZone = zone
        stamp.dateFormat = "yyyy-MM-dd'T'HH:mm"

        func wind10(_ hour: Int) -> Double {
            switch hour {
            case 18, 19: return 5.4
            case 11...17: return 2.6 + Double(hour - 11) * 0.08
            default: return 2.1
            }
        }
        func gust10(_ hour: Int) -> Double { (18...19).contains(hour) ? 10.6 : wind10(hour) * 1.75 }
        func temperature(_ hour: Int) -> Double { 15 + 6 * cos((Double(hour) - 15) / 24 * 2 * .pi) }
        func code(_ hour: Int) -> Int { (18...20).contains(hour) ? 2 : 1 }

        let hours = 0..<48
        let times = hours.map { stamp.string(from: midnight.addingTimeInterval(Double($0) * 3600)) }

        let hourly = WeatherResponse.Hourly(
            time: times,
            temperature2m: hours.map { temperature($0 % 24) },
            apparentTemperature: hours.map { temperature($0 % 24) - 0.5 },
            relativeHumidity2m: hours.map { _ in 52 },
            precipitation: hours.map { _ in 0 },
            precipitationProbability: hours.map { (18...19).contains($0 % 24) ? 15 : 5 },
            windspeed10m: hours.map { wind10($0 % 24) },
            windgusts10m: hours.map { gust10($0 % 24) },
            winddirection10m: hours.map { _ in 245 },
            pressureMsl: hours.map { _ in 1019 },
            cloudcover: hours.map { (18...20).contains($0 % 24) ? 45 : 18 },
            cloudcoverLow: nil,
            cloudcoverMid: nil,
            cloudcoverHigh: nil,
            visibility: hours.map { _ in 24_000 },
            dewpoint2m: hours.map { _ in 9 },
            weathercode: hours.map { code($0 % 24) },
            windspeed80m: hours.map { wind10($0 % 24) * 1.5 },
            winddirection80m: hours.map { _ in 252 },
            windspeed120m: hours.map { wind10($0 % 24) * 1.7 },
            winddirection120m: hours.map { _ in 258 }
        )

        let days = [midnight, midnight.addingTimeInterval(86_400)]
        let daily = WeatherResponse.Daily(
            time: days.map { stamp.string(from: $0) },
            temperature2mMax: [21, 22],
            temperature2mMin: [9, 10],
            sunrise: days.map { stamp.string(from: $0.addingTimeInterval(6 * 3600 + 12 * 60)) },
            sunset: days.map { stamp.string(from: $0.addingTimeInterval(20 * 3600 + 47 * 60)) },
            uvIndexMax: [6, 6],
            precipitationSum: [0, 0],
            precipitationProbabilityMax: [15, 10],
            windspeed10mMax: [5.4, 3.0],
            windgusts10mMax: [10.6, 5.2],
            winddirection10mDominant: [245, 240],
            pressureMslMean: [1019, 1018],
            cloudcoverMean: [24, 20]
        )

        let current = WeatherResponse.Current(
            temperature: temperature(nowHour),
            windspeed: wind10(nowHour),
            winddirection: 245,
            windgusts: gust10(nowHour),
            pressureMsl: 1019,
            weathercode: 1,
            time: stamp.string(from: midnight.addingTimeInterval(Double(nowHour) * 3600)),
            relativehumidity: 52,
            apparentTemperature: temperature(nowHour) - 0.5,
            precipitation: 0,
            precipitationProbability: 5,
            cloudcover: 18,
            visibility: 24_000,
            isDay: 1
        )

        let response = WeatherResponse(
            currentWeather: current,
            hourly: hourly,
            daily: daily,
            timezoneIdentifier: zone.identifier,
            utcOffsetSeconds: zone.secondsFromGMT(for: now)
        )

        let forecasts: [DIPULWeatherData.ForecastData] = (nowHour..<(nowHour + 24)).map { hour in
            let hod = hour % 24
            let w = wind10(hod)
            let winds = [(10, 1.0, 245.0), (50, 1.35, 250.0), (100, 1.6, 255.0), (150, 1.8, 262.0)].map { height, factor, direction in
                DIPULWeatherData.WindAtHeight(
                    heightMeters: height,
                    speed: w * factor,
                    directionDegrees: direction,
                    gust: height == 10 ? gust10(hod) : nil
                )
            }
            return DIPULWeatherData.ForecastData(
                timestamp: midnight.addingTimeInterval(Double(hour) * 3600),
                qnhPa: 101_900,
                temperatureCelsius: temperature(hod),
                winds: winds,
                rainMmPerHour: 0,
                snowCmPerHour: 0,
                totalCloudCoverPercent: (18...20).contains(hod) ? 45 : 18,
                humidityPercent: 52
            )
        }
        let dipul = DIPULWeatherData(calculationTime: now, latitude: 48.7758, longitude: 9.1829, forecasts: forecasts)

        // Quiet by default; -SFScreenshotKp 6 forecasts a storm for tonight.
        let kpPeak = value(after: "-SFScreenshotKp").flatMap(Double.init) ?? 3
        let kp = KpForecast(periods: (0..<16).map { index in
            KpForecast.Period(
                start: midnight.addingTimeInterval(Double(index) * KpForecast.Period.duration),
                kp: index == 7 ? kpPeak : 2
            )
        })

        // -SFScreenshotNoDIPUL: as outside DIPUL's coverage, with Open-Meteo's wind profile.
        weather.apply(
            fixture: response,
            dipul: arguments.contains("-SFScreenshotNoDIPUL") ? nil : dipul,
            kp: kp,
            locationName: "Stuttgart, Baden-Württemberg",
            coordinate: CLLocationCoordinate2D(latitude: 48.7758, longitude: 9.1829)
        )
    }
}
#endif
