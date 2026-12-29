//
//  FlightAssessment.swift
//  safeFLY
//
//  The flight verdict and its formatting, shared by the weather tab and the widget.
//

import SwiftUI

// MARK: - Flight assessment model

/// Overall verdict for a moment in time. Ordered by severity so the worst factor wins.
enum FlightCondition: Int, Comparable {
    case good, marginal, poor

    static func < (lhs: FlightCondition, rhs: FlightCondition) -> Bool { lhs.rawValue < rhs.rawValue }

    var title: String {
        switch self {
        case .good: return NSLocalizedString("Good to fly", comment: "Flight verdict: good conditions")
        case .marginal: return NSLocalizedString("Fly with caution", comment: "Flight verdict: marginal conditions")
        case .poor: return NSLocalizedString("Not recommended", comment: "Flight verdict: poor conditions")
        }
    }

    var symbol: String {
        switch self {
        case .good: return "checkmark.circle.fill"
        case .marginal: return "exclamationmark.triangle.fill"
        case .poor: return "xmark.octagon.fill"
        }
    }

    var color: Color {
        switch self {
        case .good: return DS.Verdict.good
        case .marginal: return DS.Verdict.caution
        case .poor: return DS.Verdict.stop
        }
    }
}

/// Wind and gust limits per drone class. Light drones are pushed around much earlier than
/// heavy ones, so a single fixed limit would be too strict for a C2 and too lax for a C0.
struct FlightLimits {
    let windCaution: Double
    let windNoFly: Double
    let gustCaution: Double
    let gustNoFly: Double

    static func forClass(_ droneClass: DroneClass) -> FlightLimits {
        switch droneClass {
        case .c0: return FlightLimits(windCaution: 7, windNoFly: 10, gustCaution: 9, gustNoFly: 13)
        case .c1: return FlightLimits(windCaution: 8, windNoFly: 12, gustCaution: 10, gustNoFly: 15)
        case .c2: return FlightLimits(windCaution: 10, windNoFly: 14, gustCaution: 12, gustNoFly: 17)
        case .c3, .c4: return FlightLimits(windCaution: 11, windNoFly: 15, gustCaution: 13, gustNoFly: 18)
        }
    }

    /// From the maker's wind resistance, with a margin: caution from 57 %, stop from 75 % for
    /// steady wind, and 75 % and 94 % for gusts. Rounded down to 0.1 m/s.
    static func forModel(_ model: DroneModel) -> FlightLimits {
        func share(_ percent: Double) -> Double { (model.windResistance * percent / 10 + 1e-9).rounded(.down) / 10 }
        return FlightLimits(windCaution: share(57), windNoFly: share(75), gustCaution: share(75), gustNoFly: share(94))
    }

    func windLevel(_ speed: Double) -> FlightCondition {
        speed >= windNoFly ? .poor : speed >= windCaution ? .marginal : .good
    }

    func gustLevel(_ speed: Double) -> FlightCondition {
        speed >= gustNoFly ? .poor : speed >= gustCaution ? .marginal : .good
    }

    static func visibilityLevel(_ meters: Double) -> FlightCondition {
        meters < 3000 ? .poor : meters < 5000 ? .marginal : .good
    }
}

struct FlightInputs {
    var wind: Double
    /// Height above ground the wind value applies to: the chosen flight height, or 10 m without wind aloft.
    var windHeight: Int
    var gust: Double
    var visibility: Double
    var rain: Double
    var snow: Double
    var precipChance: Int
    var precipChanceIsNextHour: Bool
    var weathercode: Int
    var temperature: Double
    var isNight: Bool
    /// Planetary Kp index; nil without NOAA data.
    var kp: Int? = nil
}

struct FlightFactor: Hashable {
    let level: FlightCondition
    let symbol: String
    let text: String
}

struct FlightAssessment {
    let condition: FlightCondition
    /// Everything that pulled the verdict down, most severe first.
    let factors: [FlightFactor]

    static func evaluate(_ i: FlightInputs, limits: FlightLimits) -> FlightAssessment {
        var factors: [FlightFactor] = []
        func add(_ level: FlightCondition, _ symbol: String, _ text: String) {
            factors.append(FlightFactor(level: level, symbol: symbol, text: text))
        }

        let wind = WeatherFormat.speed(i.wind)
        switch limits.windLevel(i.wind) {
        case .poor:
            add(.poor, "wind", String(format: NSLocalizedString("Wind too strong: %@ m/s at %ld m", comment: "Flight factor: wind above the no-fly limit, at a height above ground"), wind, i.windHeight))
        case .marginal:
            add(.marginal, "wind", String(format: NSLocalizedString("Strong wind: %@ m/s at %ld m", comment: "Flight factor: wind above the caution limit, at a height above ground"), wind, i.windHeight))
        case .good: break
        }

        let gust = WeatherFormat.speed(i.gust)
        switch limits.gustLevel(i.gust) {
        case .poor:
            add(.poor, "wind", String(format: NSLocalizedString("Gusts too strong: %@ m/s", comment: "Flight factor: gusts above the no-fly limit"), gust))
        case .marginal:
            add(.marginal, "wind", String(format: NSLocalizedString("Strong gusts: %@ m/s", comment: "Flight factor: gusts above the caution limit"), gust))
        case .good: break
        }

        let visibility = WeatherFormat.visibility(i.visibility)
        switch FlightLimits.visibilityLevel(i.visibility) {
        case .poor:
            add(.poor, "eye.slash.fill", String(format: NSLocalizedString("Poor visibility: %@ km", comment: "Flight factor: visibility below 3 km"), visibility))
        case .marginal:
            add(.marginal, "eye.slash.fill", String(format: NSLocalizedString("Reduced visibility: %@ km", comment: "Flight factor: visibility below 5 km"), visibility))
        case .good: break
        }

        // Measured precipitation first; the weather code only adds a line when it names
        // something the amounts don't already cover, so rain never shows up twice.
        let rainAmount = i.rain.formatted(.number.precision(.fractionLength(1)))
        if i.rain > 2.0 {
            add(.poor, "cloud.heavyrain.fill", String(format: NSLocalizedString("Heavy rain: %@ mm/h", comment: "Flight factor: heavy rain with its rate"), rainAmount))
        } else if i.rain > 0.5 {
            add(.marginal, "cloud.rain.fill", String(format: NSLocalizedString("Rain: %@ mm/h", comment: "Flight factor: rain with its rate"), rainAmount))
        }

        if i.snow > 1.0 {
            add(.poor, "snowflake", NSLocalizedString("Heavy snow", comment: "Flight factor: heavy snowfall"))
        } else if i.snow > 0.1 {
            add(.marginal, "snowflake", NSLocalizedString("Snow", comment: "Flight factor: snowfall"))
        }

        let hasRain = i.rain > 0.5
        let hasSnow = i.snow > 0.1
        switch i.weathercode {
        case 95, 96, 99:
            add(.poor, "cloud.bolt.rain.fill", NSLocalizedString("Thunderstorms: do not fly", comment: "Flight factor: thunderstorm"))
        case 66, 67:
            add(.poor, "thermometer.snowflake", NSLocalizedString("Freezing rain: risk of icing", comment: "Flight factor: freezing rain"))
        case 45, 48:
            add(.marginal, "cloud.fog.fill", NSLocalizedString("Fog", comment: "Flight factor: fog"))
        case 51, 53, 55, 56, 57:
            if !hasRain { add(.marginal, "cloud.drizzle.fill", NSLocalizedString("Drizzle", comment: "Flight factor: drizzle")) }
        case 61, 63, 65, 80, 81, 82:
            if !hasRain { add(.marginal, "cloud.rain.fill", NSLocalizedString("Rain showers", comment: "Flight factor: rain or showers from the weather code")) }
        case 71, 73, 75, 85, 86:
            if !hasSnow { add(.marginal, "cloud.snow.fill", NSLocalizedString("Snow", comment: "Flight factor: snowfall")) }
        default:
            break
        }

        if i.precipChance > 20 {
            let level: FlightCondition = i.precipChance > 50 ? .poor : .marginal
            let chance = WeatherFormat.percent(i.precipChance)
            let text: String
            if i.precipChanceIsNextHour {
                text = level == .poor
                    ? String(format: NSLocalizedString("Rain likely within the hour (%@)", comment: "Flight factor: high chance of rain in the next hour"), chance)
                    : String(format: NSLocalizedString("Chance of rain within the hour: %@", comment: "Flight factor: some chance of rain in the next hour"), chance)
            } else {
                text = String(format: NSLocalizedString("Chance of rain: %@", comment: "Flight factor: chance of rain in a forecast hour"), chance)
            }
            add(level, "umbrella.fill", text)
        }

        if i.temperature < -10 {
            add(.marginal, "thermometer.snowflake", NSLocalizedString("Very cold: batteries drain faster", comment: "Flight factor: cold temperature"))
        } else if i.temperature > 40 {
            add(.marginal, "thermometer.sun.fill", NSLocalizedString("Very hot: risk of overheating", comment: "Flight factor: hot temperature"))
        }

        // Caution at most: a storm makes GPS less dependable, but never rules out a flight.
        if let kp = i.kp, kp >= KpForecast.cautionThreshold {
            add(.marginal, "location.slash.fill", NSLocalizedString("KP_STORM", comment: "Flight factor: a geomagnetic storm (Kp 6 or higher)"))
        }

        if i.isNight {
            add(.marginal, "moon.stars.fill", NSLocalizedString("Dark: check lighting and night rules", comment: "Flight factor: flying after dark"))
        }

        // Stable sort: poor factors first, original order within a level.
        let sorted = factors.enumerated()
            .sorted { $0.element.level != $1.element.level ? $0.element.level > $1.element.level : $0.offset < $1.offset }
            .map(\.element)
        return FlightAssessment(condition: sorted.first?.level ?? .good, factors: sorted)
    }
}

// MARK: - Clock

/// "Now" for the weather screen. Debug builds can pin it for the App Store screenshot mode.
nonisolated enum WeatherClock {
    #if DEBUG
    static var override: Date?
    static var now: Date { override ?? Date() }
    #else
    static var now: Date { Date() }
    #endif
}

// MARK: - Formatting

enum WeatherFormat {
    static func speed(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(1)))
    }

    static func temperature(_ value: Double) -> String {
        "\(Int(value.rounded()))°"
    }

    static func percent(_ value: Int) -> String {
        (Double(value) / 100).formatted(.percent.precision(.fractionLength(0)))
    }

    // Forecast times are always shown in the forecast location's time zone: a pilot looking
    // at Finland from Germany wants Finnish clock times, the ones that apply where they fly.

    static func time(_ date: Date, in timeZone: TimeZone) -> String {
        date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, timeZone: timeZone))
    }

    static func hour(_ date: Date, in timeZone: TimeZone) -> String {
        date.formatted(Date.FormatStyle(timeZone: timeZone).hour())
    }

    /// Time of day for use inside a sentence ("Until 3:00 AM tomorrow"). The forecast spans
    /// 24 hours, so anything not today is tomorrow; the weekday is only a fallback.
    static func dayTime(_ date: Date, in timeZone: TimeZone, now: Date = WeatherClock.now) -> String {
        var calendar = Calendar.current
        calendar.timeZone = timeZone
        if calendar.isDate(date, inSameDayAs: now) {
            return time(date, in: timeZone)
        }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(date, inSameDayAs: tomorrow) {
            return String(format: NSLocalizedString("%@ tomorrow", comment: "A clock time on the next day, e.g. '3:00 AM tomorrow'"), time(date, in: timeZone))
        }
        return date.formatted(Date.FormatStyle(timeZone: timeZone).weekday(.abbreviated).hour().minute())
    }

    /// `dayTime` for a heading: starts with a capital ("Morgen 03:00").
    static func dayTimeTitle(_ date: Date, in timeZone: TimeZone) -> String {
        let text = dayTime(date, in: timeZone)
        return text.prefix(1).localizedUppercase + text.dropFirst()
    }

    /// Short zone name such as "EET" or "GMT+2".
    static func zoneName(_ timeZone: TimeZone) -> String {
        Date().formatted(Date.FormatStyle(timeZone: timeZone).timeZone(.specificName(.short)))
    }

    /// Keeps "7,0 m/s" on one line: a no-break space before the unit and word joiners
    /// around the slash, which is otherwise a line-break opportunity.
    static func unbreakableUnits(_ text: String) -> String {
        text.replacingOccurrences(of: " m/s", with: "\u{00A0}m\u{2060}/\u{2060}s")
    }

    static func visibility(_ meters: Double) -> String {
        let km = meters / 1000
        return km >= 10
            ? km.formatted(.number.precision(.fractionLength(0)))
            : km.formatted(.number.precision(.fractionLength(1)))
    }
}
