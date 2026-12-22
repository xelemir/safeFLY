//
//  WeatherView.swift
//  safeFLY
//
//  Drone-first weather: the screen answers "can I fly, and when?" before anything else.
//  The verdict leads, a scrubbable 24 h flight window shows when conditions change, the
//  DIPUL wind ladder shows wind by altitude for the selected hour, and the general weather
//  details follow below.
//

import SwiftUI
import Combine
import CoreLocation
import MapKit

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
    /// Height above ground the wind value applies to: 100 m with DIPUL data, 10 m otherwise.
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
enum WeatherClock {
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
    static func dayTime(_ date: Date, in timeZone: TimeZone) -> String {
        var calendar = Calendar.current
        calendar.timeZone = timeZone
        let now = WeatherClock.now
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

// MARK: - View

struct WeatherView: View {
    @EnvironmentObject private var viewModel: WeatherViewModel
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var network = NetworkMonitor.shared
    @State private var selectedHour = 0
    @State private var showsKpInfo = false

    private var timeZone: TimeZone { viewModel.timeZone }

    /// Space above the first line of every weather state, under the empty bar.
    static let topPadding: CGFloat = 8

    var body: some View {
        // An empty bar, like Settings: the page's own header is the title, and the bar stays
        // for its blur under the status bar when the page scrolls.
        content
            .navigationTitle(NSLocalizedString("Weather", comment: "Weather navigation title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Color.clear.frame(width: 1, height: 1).accessibilityHidden(true)
                }
            }
            .onChange(of: viewModel.fetchedAt) { _, _ in
                selectedHour = 0
            }
            // Back online after failing for lack of a connection: load again without being asked.
            .onChange(of: network.isOnline) { _, online in
                guard online, viewModel.loadError == .offline || viewModel.refreshError == .offline else { return }
                viewModel.retry()
            }
            #if DEBUG
            .onAppear {
                if let hour = ScreenshotMode.selectedHour { selectedHour = hour }
            }
            #endif
    }

    @ViewBuilder
    private var content: some View {
        if let weather = viewModel.currentWeather {
            forecast(weather)
        } else if viewModel.isLoading {
            WeatherSkeletonView()
        } else if let error = viewModel.loadError {
            errorView(error)
        } else {
            emptyStateView
        }
    }

    private func forecast(_ weather: WeatherResponse) -> some View {
        let current = viewModel.currentAssessment
        let hours = viewModel.hourAssessments
        let selection = min(selectedHour, max(hours.count - 1, 0))

        return ScrollView {
            VStack(alignment: .leading, spacing: DS.Space.section) {
                if let refreshError = viewModel.refreshError {
                    staleBanner(refreshError)
                }

                hero(weather, assessment: current, hours: hours)

                if !current.factors.isEmpty {
                    factorsSection(current.factors)
                }

                if hours.count > 1 {
                    flightWindowSection(hours, selection: selection)
                }

                // DIPUL's profile inside its coverage, Open-Meteo's everywhere else.
                windLadderSection(hours, selection: selection)

                todaySection(weather)

                footer
            }
            .padding(.horizontal, DS.Space.gutter)
            .padding(.top, WeatherView.topPadding)
            .padding(.bottom, 40)
        }
        #if DEBUG
        .defaultScrollAnchor(ScreenshotMode.weatherScrollAnchor)
        #endif
        .background(DS.Palette.canvas)
        .refreshable {
            await viewModel.refresh()
        }
    }

    // MARK: Hero

    /// Same shape as the zone sheet: the badge with the place and its current weather, the
    /// verdict over how long it holds, then the numbers it is made of.
    private func hero(_ weather: WeatherResponse, assessment: FlightAssessment, hours: [WeatherViewModel.HourAssessment]) -> some View {
        VStack(alignment: .leading, spacing: 24) {
            VerdictHeader(
                badge: VerdictBadge(symbol: assessment.condition.symbol, color: assessment.condition.color),
                title: assessment.condition.title,
                detail: viewModel.windowSummary(hours)
            ) {
                Text(viewModel.locationName ?? NSLocalizedString("Unknown Location", comment: "Unknown location placeholder"))
            } trailing: {
                // A refresh in progress replaces the temperature, where the eye already is.
                if viewModel.isLoading {
                    ProgressView()
                        .controlSize(.small)
                        .padding(.horizontal, 4)
                } else {
                    currentConditionsBadge(weather)
                }
            }

            keyMetrics
        }
    }

    private func currentConditionsBadge(_ weather: WeatherResponse) -> some View {
        let icon = viewModel.weatherIcon(
            weathercode: weather.currentWeather.weathercode,
            isNight: viewModel.isCurrentlyNight(),
            colorScheme: colorScheme
        )
        let temperature = viewModel.dipulWeather?.current?.temperatureCelsius ?? weather.currentWeather.temperature
        let description = viewModel.conditionDescription(for: weather.currentWeather.weathercode)

        return HStack(spacing: 6) {
            weatherSymbol(icon)
            Text(WeatherFormat.temperature(temperature))
                .monospacedDigit()
        }
        .font(.dsCardTitle)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(description), \(WeatherFormat.temperature(temperature))")
    }

    private struct KeyMetric: Identifiable {
        var id: String { title }
        let title: String
        let value: String
        let unit: String
        let level: FlightCondition
        var arrowDegrees: Double? = nil
        var accessibilityNote: String? = nil
    }

    private var keyMetricItems: [KeyMetric] {
        let limits = viewModel.limits
        var items: [KeyMetric] = []
        if let wind = viewModel.currentWind {
            items.append(KeyMetric(
                title: String(format: NSLocalizedString("Wind (%ld m)", comment: "Wind speed at a height above ground, short"), wind.heightMeters),
                value: WeatherFormat.speed(wind.speed),
                unit: "m/s",
                level: limits.windLevel(wind.speed),
                arrowDegrees: wind.direction,
                accessibilityNote: viewModel.windDirectionText(deg: wind.direction)
            ))
        }
        let gust = viewModel.currentGust
        items.append(KeyMetric(
            title: NSLocalizedString("Gusts", comment: "Wind gusts metric"),
            value: gust.map { WeatherFormat.speed($0) } ?? "–",
            unit: "m/s",
            level: gust.map(limits.gustLevel) ?? .good
        ))
        let visibility = viewModel.visibility
        items.append(KeyMetric(
            title: NSLocalizedString("Visibility", comment: "Visibility metric"),
            value: visibility.map { WeatherFormat.visibility($0) } ?? "–",
            unit: "km",
            level: visibility.map { FlightLimits.visibilityLevel($0) } ?? .good
        ))
        return items
    }

    /// Titles in one row, values in the next, so a title that wraps to two lines ("Wind in
    /// 100 m" next to a warning mark) never pushes its value out of line with the others, and
    /// a value never breaks inside the number.
    private var keyMetrics: some View {
        let items = keyMetricItems

        return Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
            GridRow(alignment: .bottom) {
                ForEach(items) { item in
                    metricTitle(item)
                }
            }
            GridRow(alignment: .firstTextBaseline) {
                ForEach(items) { item in
                    metricValue(item)
                }
            }
        }
        .padding(.horizontal, DS.Space.card)
        .padding(.vertical, 18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dsCard()
    }

    private func metricTitle(_ item: KeyMetric) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(item.title)
                .lineLimit(2)
            if item.level != .good {
                Image(systemName: item.level.symbol)
                    .foregroundStyle(item.level.color)
            }
        }
        .font(.dsCaption)
        .foregroundStyle(DS.Palette.secondaryInk)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityHidden(true)
    }

    private func metricValue(_ item: KeyMetric) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            (Text(item.value).font(.dsFigure)
                + Text("\u{00A0}\(item.unit)").font(.dsCaption).foregroundColor(DS.Palette.secondaryInk))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .contentTransition(.numericText())
                .layoutPriority(1)
            if let arrowDegrees = item.arrowDegrees {
                windArrow(arrowDegrees)
                    .font(.dsCaption)
                    .foregroundStyle(DS.Palette.secondaryInk)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.title)
        .accessibilityValue([
            "\(item.value) \(item.unit)",
            item.level == .good ? nil : item.level.title,
            item.accessibilityNote
        ].compactMap { $0 }.joined(separator: ", "))
    }

    // MARK: Factors

    private func factorsSection(_ factors: [FlightFactor]) -> some View {
        section(title: NSLocalizedString("Watch out for", comment: "Section listing the factors behind the flight verdict")) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(factors.enumerated()), id: \.offset) { index, factor in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Image(systemName: factor.symbol)
                            .foregroundStyle(factor.level.color)
                            .frame(width: 24)
                        Text(WeatherFormat.unbreakableUnits(factor.text))
                            .font(.dsBody)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 14)

                    if index < factors.count - 1 {
                        Divider().padding(.leading, 36)
                    }
                }
            }
            .padding(.horizontal, DS.Space.card)
            .padding(.vertical, 2)
            .dsCard()
        }
    }

    // MARK: Flight window

    private func flightWindowSection(_ hours: [WeatherViewModel.HourAssessment], selection: Int) -> some View {
        // Only mention the zone when it differs from the phone's, e.g. Finland seen from Germany.
        let zoneNote = viewModel.isForeignTimeZone
            ? String(format: NSLocalizedString("Local time: %@", comment: "Forecast times are in this time zone"), WeatherFormat.zoneName(timeZone))
            : nil

        return section(title: NSLocalizedString("Next 24 hours", comment: "Flight window section title"), trailing: zoneNote) {
            VStack(alignment: .leading, spacing: 24) {
                FlightWindowBand(hours: hours, timeZone: timeZone, selection: $selectedHour)
                hourDetail(hours[selection], isNow: selection == 0)
            }
            .padding(DS.Space.card)
            .dsCard()
        }
    }

    private func hourDetail(_ hour: WeatherViewModel.HourAssessment, isNow: Bool) -> some View {
        let forecast = hour.forecast
        let icon = viewModel.weatherIcon(
            weathercode: forecast.weathercode,
            cloudcover: forecast.cloudcover,
            isNight: viewModel.isNightTime(at: forecast.time),
            colorScheme: colorScheme
        )
        let wind = forecast.wind100mSpeed ?? forecast.windspeed
        let windTitle = forecast.wind100mSpeed != nil
            ? String(format: NSLocalizedString("Wind (%ld m)", comment: "Wind speed at a height above ground, short"), 100)
            : NSLocalizedString("Wind", comment: "Wind metric")
        let condition = hour.assessment.condition

        return VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(isNow ? NSLocalizedString("Now", comment: "The current hour") : WeatherFormat.dayTimeTitle(forecast.time, in: timeZone))
                        .font(.dsCardTitle)
                        .contentTransition(.numericText())
                    Text(condition.title)
                        .font(.dsLabel)
                        .foregroundStyle(condition == .good ? Color.secondary : condition.color)
                }
                Spacer()
                HStack(spacing: 6) {
                    weatherSymbol(icon)
                    Text(forecast.temperature.map { WeatherFormat.temperature($0) } ?? "–")
                        .monospacedDigit()
                }
                .font(.dsCardTitle)
            }

            Grid(alignment: .topLeading, horizontalSpacing: 12, verticalSpacing: 16) {
                GridRow {
                    hourStat(windTitle, value: wind.map { "\(WeatherFormat.speed($0)) m/s" } ?? "–")
                    hourStat(NSLocalizedString("Gusts", comment: "Wind gusts metric"), value: forecast.windgust.map { "\(WeatherFormat.speed($0)) m/s" } ?? "–")
                }
                GridRow {
                    hourStat(NSLocalizedString("Rain chance", comment: "Probability of precipitation in a forecast hour"), value: forecast.precipProbability.map { WeatherFormat.percent($0) } ?? "–")
                    kpStat(viewModel.kpForecast?.value(at: forecast.time))
                }
            }

            // For later hours, name the main reason behind the colour. "Now" already lists
            // every factor in the section above.
            if !isNow, let factor = hour.assessment.factors.first {
                Label {
                    Text(WeatherFormat.unbreakableUnits(factor.text))
                } icon: {
                    Image(systemName: factor.symbol)
                        .foregroundStyle(factor.level.color)
                }
                .font(.dsCaption)
                .foregroundStyle(DS.Palette.secondaryInk)
            }
        }
        .animation(.easeOut(duration: 0.2), value: hour.id)
    }

    /// Laid out like `hourStat`, with an info button that explains what the number means.
    private func kpStat(_ kp: Int?) -> some View {
        let title = NSLocalizedString("TILE_KP", comment: "Kp index (geomagnetic activity) title")
        let isStorm = kp.map { $0 >= KpForecast.cautionThreshold } ?? false
        let value = kp.map(String.init) ?? "–"

        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(title)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .accessibilityHidden(true)
                Button {
                    showsKpInfo = true
                } label: {
                    Image(systemName: "info.circle")
                        // A full-size touch target without pushing the row apart.
                        .padding(14)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(-14)
                .accessibilityLabel(NSLocalizedString("KP_INFO_BUTTON", comment: "Accessibility label of the info button next to the Kp index"))
            }
            .font(.dsCaption)
            .foregroundStyle(DS.Palette.secondaryInk)

            HStack(spacing: 4) {
                Text(value)
                    .monospacedDigit()
                if isStorm {
                    Image(systemName: FlightCondition.marginal.symbol)
                        .foregroundStyle(FlightCondition.marginal.color)
                }
            }
            .font(.dsLabel.weight(.semibold))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(title)
            .accessibilityValue([value, isStorm ? FlightCondition.marginal.title : nil].compactMap { $0 }.joined(separator: ", "))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .sheet(isPresented: $showsKpInfo) { KpInfoView() }
    }

    private func hourStat(_ title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.dsCaption)
                .foregroundStyle(DS.Palette.secondaryInk)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(value)
                .font(.dsLabel.weight(.semibold))
                .monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    // MARK: Wind ladder

    @ViewBuilder
    private func windLadderSection(_ hours: [WeatherViewModel.HourAssessment], selection: Int) -> some View {
        let date: Date? = selection == 0 || !hours.indices.contains(selection) ? nil : hours[selection].forecast.time
        let profile = viewModel.windProfile(at: date).sorted { $0.heightMeters > $1.heightMeters }

        if !profile.isEmpty {
            let limits = viewModel.limits
            let scale = max(limits.windNoFly * 1.25, (profile.map(\.speed).max() ?? 0) * 1.1)
            let trailing = date.map { WeatherFormat.dayTimeTitle($0, in: timeZone) } ?? NSLocalizedString("Now", comment: "The current hour")
            let caution = legendItem(color: DS.Verdict.caution, text: String(format: NSLocalizedString("Caution from %@ m/s", comment: "Wind caution limit legend"), WeatherFormat.speed(limits.windCaution)))
            let noFly = legendItem(color: DS.Verdict.stop, text: String(format: NSLocalizedString("Not recommended from %@ m/s", comment: "Wind no-fly limit legend"), WeatherFormat.speed(limits.windNoFly)))

            section(title: NSLocalizedString("Wind by altitude", comment: "Wind profile section title"), trailing: trailing) {
                VStack(alignment: .leading, spacing: 20) {
                    ForEach(profile, id: \.heightMeters) { wind in
                        WindLadderRow(
                            wind: wind,
                            limits: limits,
                            scale: scale,
                            directionText: viewModel.windDirectionText(deg: wind.directionDegrees)
                        )
                    }

                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 16) { caution; noFly }
                        VStack(alignment: .leading, spacing: 6) { caution; noFly }
                    }
                    .font(.dsCaption)
                    .foregroundStyle(DS.Palette.secondaryInk)
                    .padding(.top, 4)
                }
                .padding(DS.Space.card)
                .dsCard()
            }
        }
    }

    private func legendItem(color: Color, text: String) -> some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 1)
                .fill(color)
                .frame(width: 2, height: 12)
            Text(WeatherFormat.unbreakableUnits(text))
                .fixedSize()
        }
    }

    // MARK: Today

    private struct DetailTile: Identifiable {
        var id: String { title }
        let icon: String
        let title: String
        let value: String
        var unit: String? = nil
        var note: String? = nil
        var level: FlightCondition = .good
    }

    // Kept to what matters for a flight: temperature (batteries), daylight and the start of
    // night (the EU rules' civil twilight), the day's worst gust, rain, clouds and their
    // base, humidity (fog, condensation), UV for the pilot standing in the sun, and QNH.
    private func todayTiles(_ weather: WeatherResponse) -> [DetailTile] {
        var tiles: [DetailTile] = []
        let t = { (key: String, comment: String) in NSLocalizedString(key, comment: comment) }

        let temperature = viewModel.dipulWeather?.current?.temperatureCelsius ?? weather.currentWeather.temperature
        var temperatureNote: String?
        if let high = viewModel.dailyHigh, let low = viewModel.dailyLow {
            temperatureNote = String(format: t("H:%@ L:%@", "Today's high and low temperature, short"), WeatherFormat.temperature(high), WeatherFormat.temperature(low))
        }
        tiles.append(DetailTile(icon: "thermometer.medium", title: t("TILE_TEMPERATURE", "Short temperature tile title"), value: WeatherFormat.temperature(temperature), note: temperatureNote))

        if let sunset = viewModel.sunset {
            tiles.append(DetailTile(
                icon: "sunset.fill",
                title: t("TILE_SUNSET", "Short sunset tile title"),
                value: sunset,
                note: viewModel.sunrise.map { String(format: t("TILE_SUNRISE %@", "Short sunrise note"), $0) }
            ))
        }

        if let nightStart = viewModel.nightStart {
            let title = t("TILE_NIGHT", "Short tile title: when night starts (end of civil twilight)")
            switch nightStart {
            case .time(let dusk):
                tiles.append(DetailTile(
                    icon: "moon.stars.fill",
                    title: title,
                    value: WeatherFormat.time(dusk, in: timeZone),
                    note: viewModel.nightEnd.map { String(format: t("TILE_NIGHT_UNTIL %@", "Night tile note: night lasts until this time tomorrow morning"), WeatherFormat.time($0, in: timeZone)) }
                ))
            case .alwaysAbove:
                tiles.append(DetailTile(icon: "moon.stars.fill", title: title, value: "–", note: t("TILE_NIGHT_NONE", "Night tile note: it never gets dark tonight (midsummer far north)")))
            case .alwaysBelow:
                tiles.append(DetailTile(icon: "moon.stars.fill", title: title, value: "–", note: t("TILE_NIGHT_ALL", "Night tile note: it stays dark all day (polar night)")))
            }
        }

        if let gust = viewModel.dailyMaxGust {
            tiles.append(DetailTile(
                icon: "wind",
                title: t("TILE_MAX_GUST", "Short max gust tile title"),
                value: WeatherFormat.speed(gust),
                unit: "m/s",
                level: viewModel.limits.gustLevel(gust)
            ))
        }

        if let precipitation = viewModel.precipitationDay {
            tiles.append(DetailTile(
                icon: "cloud.rain.fill",
                title: t("TILE_RAIN", "Short rain tile title"),
                value: precipitation.formatted(.number.precision(.fractionLength(1))),
                unit: "mm",
                note: viewModel.precipitationProbMax.map { String(format: t("TILE_RAIN_CHANCE %@", "Short precipitation probability note"), WeatherFormat.percent($0)) }
            ))
        }

        if let cloud = viewModel.cloudCover {
            // Estimated base of cumulus clouds: about 125 m per degree between temperature
            // and dew point.
            var baseNote: String?
            if cloud > 0, let dewpoint = viewModel.dewpoint {
                let base = (max(0, temperature - dewpoint) * 125 / 100).rounded() * 100
                baseNote = String(format: t("TILE_CLOUD_BASE %@", "Clouds tile note: estimated cloud base height above ground"), Int(base).formatted())
            }
            tiles.append(DetailTile(icon: "cloud.fill", title: t("TILE_CLOUDS", "Short cloud cover tile title"), value: WeatherFormat.percent(cloud), note: baseNote))
        }

        if let humidity = viewModel.currentHumidity {
            tiles.append(DetailTile(
                icon: "humidity.fill",
                title: t("TILE_HUMIDITY", "Short humidity tile title"),
                value: WeatherFormat.percent(humidity),
                note: viewModel.dewpoint.map { String(format: t("TILE_DEWPOINT %@", "Humidity tile note: the dew point"), WeatherFormat.temperature($0)) }
            ))
        }

        if let uv = viewModel.uvIndex {
            let level: String
            switch uv {
            case ..<3: level = t("UV_LOW", "UV index level 0 to 2")
            case ..<6: level = t("UV_MODERATE", "UV index level 3 to 5")
            case ..<8: level = t("UV_HIGH", "UV index level 6 to 7")
            case ..<11: level = t("UV_VERY_HIGH", "UV index level 8 to 10")
            default: level = t("UV_EXTREME", "UV index level 11 and more")
            }
            tiles.append(DetailTile(icon: "sun.max.fill", title: t("TILE_UV", "Short UV index tile title"), value: "\(Int(uv.rounded()))", note: level))
        }

        if let qnh = viewModel.qnh {
            // A fast fall often comes with a front and stronger wind.
            var trendNote: String?
            var level: FlightCondition = .good
            if let trend = viewModel.pressureTrend {
                if trend <= -3 {
                    trendNote = t("PRESSURE_FALLING_FAST", "QNH tile note: pressure falls fast over the next 3 hours")
                    level = .marginal
                } else if trend <= -1 {
                    trendNote = t("PRESSURE_FALLING", "QNH tile note: pressure falls over the next 3 hours")
                } else if trend >= 1 {
                    trendNote = t("PRESSURE_RISING", "QNH tile note: pressure rises over the next 3 hours")
                } else {
                    trendNote = t("PRESSURE_STEADY", "QNH tile note: pressure stays about the same over the next 3 hours")
                }
            }
            tiles.append(DetailTile(icon: "gauge.with.needle.fill", title: "QNH", value: "\(Int(qnh.rounded()))", unit: "hPa", note: trendNote, level: level))
        }

        return tiles
    }

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private func todaySection(_ weather: WeatherResponse) -> some View {
        let tiles = todayTiles(weather)
        // Three small tiles per row; two once the text gets large enough to need the room.
        let columnCount = dynamicTypeSize >= .xLarge ? 2 : 3

        let rows = stride(from: 0, to: tiles.count, by: columnCount).map { Array(tiles[$0..<min($0 + columnCount, tiles.count)]) }

        // A Grid rather than a LazyVGrid so every tile in a row takes the row's full height.
        return section(title: NSLocalizedString("Today", comment: "Today's weather details section title")) {
            Grid(horizontalSpacing: 10, verticalSpacing: 10) {
                ForEach(rows, id: \.first?.id) { row in
                    GridRow {
                        ForEach(row) { tile in
                            detailTile(tile)
                        }
                        ForEach(row.count..<columnCount, id: \.self) { _ in
                            Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                        }
                    }
                }
            }
        }
    }

    private func detailTile(_ tile: DetailTile) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            // Fixed-width icon so every title starts at the same x. The icon only labels the
            // tile, so it stays secondary: colour is kept for the verdict mark next to a value.
            HStack(spacing: 4) {
                Image(systemName: tile.icon)
                    .imageScale(.small)
                    .frame(width: 16)
                Text(tile.title)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .font(.dsCaption)
            .foregroundStyle(DS.Palette.secondaryInk)
            .padding(.bottom, 8)

            // Value and unit are one text, so a narrow tile shrinks them together instead of
            // breaking the number.
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                (Text(tile.value).font(.dsFigure)
                    + Text(tile.unit.map { "\u{00A0}\($0)" } ?? "").font(.dsCaption).foregroundColor(DS.Palette.secondaryInk))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .layoutPriority(1)
                if tile.level != .good {
                    Image(systemName: tile.level.symbol)
                        .font(.dsCaption)
                        .foregroundStyle(tile.level.color)
                        .padding(.leading, 2)
                }
            }

            Text(tile.note ?? " ")
                .font(.dsCaption)
                .foregroundStyle(DS.Palette.secondaryInk)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .padding(.top, 2)
                .accessibilityHidden(tile.note == nil)
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .dsCard(cornerRadius: DS.Radius.tile)
        .accessibilityElement(children: .combine)
    }

    // MARK: Footer

    private var footer: some View {
        let limits = viewModel.limits
        return VStack(alignment: .leading, spacing: 10) {
            Text(WeatherFormat.unbreakableUnits(String(
                format: NSLocalizedString("Rated for %@ drones: caution from %@ m/s wind, not recommended from %@ m/s. Change your drone class in Settings.", comment: "Explains how the flight verdict is calculated"),
                viewModel.droneClass.rawValue,
                WeatherFormat.speed(limits.windCaution),
                WeatherFormat.speed(limits.windNoFly)
            )))
            .fixedSize(horizontal: false, vertical: true)

            if let fetchedAt = viewModel.fetchedAt {
                Text(String(format: NSLocalizedString("Updated %@", comment: "Time the forecast was fetched"), WeatherFormat.time(fetchedAt, in: .current)))
            }

            Link(destination: URL(string: "https://open-meteo.com")!) {
                Text(NSLocalizedString("Weather data by Open-Meteo.com", comment: "Open-Meteo attribution"))
                    .multilineTextAlignment(.leading)
            }
            if viewModel.dipulAvailable {
                Link(destination: URL(string: "https://www.dipul.de/homepage/en/help/instruction-for-weather-service/")!) {
                    Text(NSLocalizedString("Wind profile data by DIPUL/DFS (ICON-D2)", comment: "DIPUL attribution"))
                        .multilineTextAlignment(.leading)
                }
            }
            if viewModel.kpForecast != nil {
                Link(destination: URL(string: "https://www.swpc.noaa.gov/products/planetary-k-index")!) {
                    Text(NSLocalizedString("Kp index by NOAA SWPC", comment: "NOAA Space Weather Prediction Center attribution"))
                        .multilineTextAlignment(.leading)
                }
            }
        }
        .font(.dsCaption)
        .foregroundStyle(DS.Palette.secondaryInk)
        .multilineTextAlignment(.leading)
        .padding(.horizontal, 4)
    }

    // MARK: Building blocks

    private func section<Content: View>(title: String, trailing: String? = nil, @ViewBuilder content: () -> Content) -> some View {
        DSSection(title: title, trailing: trailing, content: content)
    }

    private func weatherSymbol(_ icon: WeatherViewModel.WeatherIcon) -> some View {
        Image(systemName: icon.symbol)
            .symbolRenderingMode(.palette)
            .foregroundStyle(
                icon.colors[0],
                icon.colors.count > 1 ? icon.colors[1] : .clear,
                icon.colors.count > 2 ? icon.colors[2] : .clear
            )
    }

    /// Arrow pointing the way the wind blows (downwind), as in most weather apps.
    private func windArrow(_ fromDegrees: Double) -> some View {
        Image(systemName: "location.north.fill")
            .rotationEffect(.degrees(fromDegrees + 180))
            .accessibilityHidden(true)
    }

    // MARK: State views

    /// The forecast couldn't load. Laid out like the zone sheet when it has no answer: the
    /// badge with the place, the title, why, then what to do about it.
    private func errorView(_ error: WeatherService.WeatherError) -> some View {
        statePage(
            symbol: error.symbol,
            color: DS.Verdict.caution,
            title: error.title,
            message: error.message
        ) {
            Button {
                Haptics.tap()
                viewModel.retry()
            } label: {
                Label(NSLocalizedString("Try Again", comment: "Retry loading the weather"), systemImage: "arrow.clockwise")
            }
            .buttonStyle(.pill)

            if error == .offline {
                NoteCard(
                    symbol: "arrow.down.circle",
                    title: NSLocalizedString("WEATHER_OFFLINE_CARD_TITLE", comment: "Weather offline page: title of the card on what still works without a connection"),
                    text: NSLocalizedString("WEATHER_OFFLINE_CARD_TEXT", comment: "Weather offline page: what still works without a connection, and that the forecast loads by itself")
                )
            }
        }
    }

    /// A refresh failed, but the forecast below is still for this place: say how old it is
    /// instead of throwing it away.
    private func staleBanner(_ error: WeatherService.WeatherError) -> some View {
        HStack(alignment: .center, spacing: 14) {
            IconTile(symbol: error.symbol, tint: DS.Verdict.caution)

            VStack(alignment: .leading, spacing: 2) {
                Text(error.title)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(DS.Palette.ink)
                if let fetchedAt = viewModel.fetchedAt {
                    Text(String(format: NSLocalizedString("Forecast from %@", comment: "A refresh failed; the forecast on screen is from this time"), WeatherFormat.time(fetchedAt, in: .current)))
                        .font(.dsLabel)
                        .foregroundStyle(DS.Palette.secondaryInk)
                }
            }
            .lineLimit(1)

            Spacer(minLength: 8)

            Button {
                Haptics.tap()
                viewModel.retry()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(DS.Palette.ink)
                    .frame(width: 38, height: 38)
                    .background(DS.Palette.fill, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(NSLocalizedString("Try Again", comment: "Retry loading the weather"))
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 16)
        .dsCard()
        .accessibilityElement(children: .contain)
    }

    private var emptyStateView: some View {
        statePage(
            symbol: "cloud.sun",
            color: DS.Palette.secondaryInk,
            title: NSLocalizedString("No Weather Data", comment: "No weather data title"),
            message: NSLocalizedString("Move the map to see weather conditions", comment: "Move map instruction")
        ) {
            EmptyView()
        }
    }

    /// The frame of every screen without a forecast: the same header as the forecast, at
    /// the same place, so switching between states doesn't move anything.
    private func statePage<Actions: View>(
        symbol: String,
        color: Color,
        title: String,
        message: String,
        @ViewBuilder actions: () -> Actions
    ) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DS.Space.section) {
                VerdictHeader(
                    badge: VerdictBadge(symbol: symbol, color: color, filled: false),
                    title: title,
                    message: message
                ) {
                    Text(viewModel.locationName ?? NSLocalizedString("Unknown Location", comment: "Unknown location placeholder"))
                } trailing: {
                    EmptyView()
                }

                actions()
            }
            .padding(.horizontal, DS.Space.gutter)
            .padding(.top, WeatherView.topPadding)
            .padding(.bottom, 40)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(DS.Palette.canvas)
        .refreshable {
            await viewModel.refresh()
        }
    }
}

// MARK: - Skeleton

/// Placeholder while the first forecast loads. It mirrors the real layout block for block
/// (hero, key metrics, 24 h band, wind ladder) so nothing jumps when the data arrives.
private struct WeatherSkeletonView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dimmed = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DS.Space.section) {
                hero
                metricsCard
                section(titleWidth: 150) { bandCard }
                section(titleWidth: 170) { ladderCard }
            }
            .padding(.horizontal, DS.Space.gutter)
            .padding(.top, WeatherView.topPadding)
            .padding(.bottom, 40)
            .opacity(dimmed ? 0.55 : 1)
        }
        .scrollDisabled(true)
        .background(DS.Palette.canvas)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                dimmed = true
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(NSLocalizedString("Loading forecast", comment: "Accessibility label of the weather loading placeholder"))
    }

    /// Mirrors VerdictHeader: badge and place, two title lines.
    private var hero: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                SkeletonBlock(width: 22, height: 22, cornerRadius: 11)
                SkeletonBlock(width: 150, height: 16)
                Spacer()
                SkeletonBlock(width: 56, height: 20)
            }
            SkeletonBlock(width: 230, height: 34, cornerRadius: 8)
            SkeletonBlock(width: 150, height: 34, cornerRadius: 8)
        }
    }

    private var metricsCard: some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(0..<3, id: \.self) { _ in
                VStack(alignment: .leading, spacing: 10) {
                    SkeletonBlock(width: 72, height: 12)
                    SkeletonBlock(width: 56, height: 24)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14)
            }
        }
        .padding(.vertical, 18)
        .dsCard()
    }

    private func section<Content: View>(titleWidth: CGFloat, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.stack) {
            SkeletonBlock(width: titleWidth, height: 20)
                .padding(.horizontal, 4)
            content()
        }
    }

    /// Mirrors the 24 h card: the band with "Now" selected and its hour labels, the selected
    /// hour's title and temperature, then its four values two by two.
    private var bandCard: some View {
        VStack(alignment: .leading, spacing: 24) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 2) {
                    ForEach(0..<24, id: \.self) { index in
                        SkeletonBlock(height: index == 0 ? 40 : 28, cornerRadius: 3)
                    }
                }
                HStack(spacing: 0) {
                    ForEach(0..<4, id: \.self) { _ in
                        SkeletonBlock(width: 32, height: 10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .frame(height: 16)
            }

            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 8) {
                        SkeletonBlock(width: 60, height: 16)
                        SkeletonBlock(width: 110, height: 13)
                    }
                    Spacer()
                    SkeletonBlock(width: 56, height: 18)
                }
                .frame(height: 44)

                ForEach(0..<2, id: \.self) { _ in
                    HStack(spacing: 12) {
                        ForEach(0..<2, id: \.self) { _ in
                            VStack(alignment: .leading, spacing: 8) {
                                SkeletonBlock(width: 64, height: 11)
                                SkeletonBlock(width: 52, height: 16)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .frame(height: 42)
                }
            }
        }
        .padding(DS.Space.card)
        .dsCard()
    }

    private var ladderCard: some View {
        VStack(spacing: 20) {
            ForEach(0..<4, id: \.self) { _ in
                HStack(spacing: 12) {
                    SkeletonBlock(width: 44, height: 14)
                    SkeletonBlock(height: 12, cornerRadius: 6)
                    SkeletonBlock(width: 52, height: 14)
                }
            }
        }
        .padding(DS.Space.card)
        .dsCard()
    }
}

// MARK: - Flight window band

/// 24 segments, one per hour, coloured by verdict. Touch or drag to scrub through the hours;
/// the selection drives the hour detail and the wind ladder below.
private struct FlightWindowBand: View {
    let hours: [WeatherViewModel.HourAssessment]
    let timeZone: TimeZone
    @Binding var selection: Int

    private let spacing: CGFloat = 2
    private let barHeight: CGFloat = 28
    private let selectedHeight: CGFloat = 40

    private var clampedSelection: Int {
        min(max(selection, 0), max(hours.count - 1, 0))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            GeometryReader { geo in
                let count = max(hours.count, 1)
                let segment = max((geo.size.width - spacing * CGFloat(count - 1)) / CGFloat(count), 1)

                HStack(alignment: .center, spacing: spacing) {
                    ForEach(hours.indices, id: \.self) { index in
                        let isSelected = index == clampedSelection
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(hours[index].assessment.condition.color.opacity(isSelected ? 1 : 0.72))
                            .frame(width: segment, height: isSelected ? selectedHeight : barHeight)
                    }
                }
                .frame(width: geo.size.width, height: selectedHeight)
                .contentShape(Rectangle())
                .simultaneousGesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            let index = Int(value.location.x / (segment + spacing))
                            let clamped = min(max(index, 0), hours.count - 1)
                            if clamped != selection { selection = clamped }
                        }
                )
            }
            .frame(height: selectedHeight)
            .animation(.spring(response: 0.25, dampingFraction: 0.8), value: clampedSelection)
            .sensoryFeedback(.selection, trigger: clampedSelection)

            ticks
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(NSLocalizedString("Next 24 hours", comment: "Flight window section title"))
        .accessibilityValue(accessibilityValue)
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: selection = min(clampedSelection + 1, hours.count - 1)
            case .decrement: selection = max(clampedSelection - 1, 0)
            @unknown default: break
            }
        }
    }

    private var ticks: some View {
        GeometryReader { geo in
            let step = geo.size.width / CGFloat(max(hours.count, 1))
            let labelWidth: CGFloat = 80
            ZStack(alignment: .topLeading) {
                // "Now" starts at the card's leading edge; the others are centred under their
                // hour. None is placed in the last few segments, where it would run past the card.
                ForEach(Array(stride(from: 0, to: max(hours.count - 3, 1), by: 6)), id: \.self) { index in
                    if index == 0 {
                        tickLabel(NSLocalizedString("Now", comment: "The current hour"))
                    } else {
                        tickLabel(WeatherFormat.hour(hours[index].forecast.time, in: timeZone))
                            .frame(width: labelWidth)
                            .offset(x: step * (CGFloat(index) + 0.5) - labelWidth / 2)
                    }
                }
            }
        }
        .frame(height: 16)
    }

    private func tickLabel(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .monospacedDigit()
            .foregroundStyle(DS.Palette.secondaryInk)
            .fixedSize()
    }

    private var accessibilityValue: String {
        guard hours.indices.contains(clampedSelection) else { return "" }
        let hour = hours[clampedSelection]
        let time = clampedSelection == 0
            ? NSLocalizedString("Now", comment: "The current hour")
            : WeatherFormat.dayTimeTitle(hour.forecast.time, in: timeZone)
        return "\(time), \(hour.assessment.condition.title)"
    }
}

// MARK: - Wind ladder row

private struct WindLadderRow: View {
    let wind: DIPULWeatherData.WindAtHeight
    let limits: FlightLimits
    let scale: Double
    let directionText: String

    var body: some View {
        let level = limits.windLevel(wind.speed)

        HStack(spacing: 12) {
            Text("\(wind.heightMeters) m")
                .font(.dsLabel)
                .monospacedDigit()
                .foregroundStyle(DS.Palette.secondaryInk)
                .frame(width: 52, alignment: .trailing)

            GeometryReader { geo in
                let width = geo.size.width
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color(.tertiarySystemFill))
                    Capsule()
                        .fill(level.color)
                        .frame(width: max(10, width * min(wind.speed / scale, 1)))
                    limitTick(at: width * limits.windCaution / scale, color: DS.Verdict.caution)
                    limitTick(at: width * limits.windNoFly / scale, color: DS.Verdict.stop)
                }
                .frame(height: geo.size.height)
            }
            .frame(height: 12)

            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(WeatherFormat.speed(wind.speed))
                    .font(.dsLabel.weight(.semibold))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                Text("m/s")
                    .font(.caption)
                    .foregroundStyle(DS.Palette.secondaryInk)
            }
            .fixedSize()
            .frame(minWidth: 56, alignment: .trailing)

            Image(systemName: "location.north.fill")
                .font(.caption)
                .foregroundStyle(DS.Palette.secondaryInk)
                .rotationEffect(.degrees(wind.directionDegrees + 180))
                .frame(width: 16)
        }
        .animation(.easeOut(duration: 0.25), value: wind.speed)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(wind.heightMeters) m")
        .accessibilityValue("\(WeatherFormat.speed(wind.speed)) m/s, \(directionText)")
    }

    private func limitTick(at x: CGFloat, color: Color) -> some View {
        RoundedRectangle(cornerRadius: 1)
            .fill(color)
            .frame(width: 2, height: 18)
            .offset(x: x - 1)
    }
}

// MARK: - ViewModel

/// Shared between the weather tab and the map's weather chip; owned by MainTabView.
@MainActor
final class WeatherViewModel: ObservableObject {
    @Published var currentWeather: WeatherResponse?
    @Published var dipulWeather: DIPULWeatherData?
    @Published var currentHumidity: Int?
    @Published var locationName: String?
    @Published var qnh: Double?
    @Published var windGust: Double?
    @Published var cloudCover: Int?
    @Published var dewpoint: Double?
    @Published var visibility: Double?
    @Published var isLoading: Bool = false
    /// Why there is no forecast to show at all.
    @Published private(set) var loadError: WeatherService.WeatherError?
    /// A refresh failed, but the forecast already on screen is for the same place and stays.
    @Published private(set) var refreshError: WeatherService.WeatherError?
    @Published var fetchedAt: Date?
    @Published private(set) var hourlyForecasts: [HourlyForecast] = []
    @Published var droneClass: DroneClass = .c1

    @Published var dailyHigh: Double?
    @Published var dailyLow: Double?
    @Published var sunrise: String?
    @Published var sunset: String?
    @Published var uvIndex: Double?
    @Published var precipitationDay: Double?
    @Published var precipitationProbMax: Int?
    @Published var dailyMaxGust: Double?
    /// End of evening civil twilight today: where the EU rules' "night" begins.
    @Published var nightStart: SolarTime.Event?
    /// Start of morning civil twilight tomorrow: where that night ends.
    @Published var nightEnd: Date?
    /// How much the pressure changes over the next three hours, in hPa.
    @Published var pressureTrend: Double?
    /// Planetary Kp index, the same everywhere, so it outlives a change of location.
    @Published private(set) var kpForecast: KpForecast?

    // Absolute sunrise/sunset instants for each forecast day, used for day/night per hour.
    private var sunriseTimes: [Date] = []
    private var sunsetTimes: [Date] = []

    /// The forecast location's time zone. Open-Meteo returns local wall-clock times there,
    /// so parsing them in the device's zone would shift every time, e.g. by an hour for
    /// Finland viewed from Germany.
    var timeZone: TimeZone { currentWeather?.timeZone ?? .current }

    var isForeignTimeZone: Bool {
        timeZone.secondsFromGMT() != TimeZone.current.secondsFromGMT()
    }

    private var locationCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }

    /// Parser for Open-Meteo's "yyyy-MM-dd'T'HH:mm" local timestamps.
    private var localTimestampParser: DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm"
        return formatter
    }

    private let geocoder = ReverseGeocoder()
    private var lastCoordinate: CLLocationCoordinate2D?
    /// Where the forecast on screen is for. Only set by a successful fetch.
    private var lastFetchedCoordinate: CLLocationCoordinate2D?
    private var fetchTask: Task<Void, Never>?
    private var kpTask: Task<Void, Never>?
    private var kpFetchedAt: Date?
    /// Bumped by every fetch; a fetch only writes its result while it is still the newest.
    private var generation = 0

    #if DEBUG
    /// Set by the screenshot mode so live fetches never replace the demo forecast.
    var isShowingFixture = false

    func apply(fixture weather: WeatherResponse, dipul: DIPULWeatherData?, kp: KpForecast? = nil, locationName: String, coordinate: CLLocationCoordinate2D? = nil) {
        isShowingFixture = true
        fetchTask?.cancel()
        kpTask?.cancel()
        kpForecast = kp
        if let coordinate { lastCoordinate = coordinate }
        currentWeather = weather
        dipulWeather = dipul
        self.locationName = locationName
        hourlyForecasts = buildHourlyForecasts()
        updateCurrentDetails()
        fetchedAt = WeatherClock.now
        loadError = nil
        refreshError = nil
        isLoading = false
    }

    /// Screenshot and design checks for the failure states.
    func apply(fixtureError error: WeatherService.WeatherError, keepingForecast: Bool) {
        isShowingFixture = true
        fetchTask?.cancel()
        if keepingForecast {
            refreshError = error
        } else {
            currentWeather = nil
            loadError = error
        }
        isLoading = false
    }

    func applyLoadingFixture() {
        isShowingFixture = true
        fetchTask?.cancel()
        currentWeather = nil
        loadError = nil
        isLoading = true
    }
    #endif

    func update(for coordinate: CLLocationCoordinate2D) {
        #if DEBUG
        if isShowingFixture { return }
        #endif
        // Only trigger auto-fetch if location changed significantly (> 2km) to prevent jitter
        // reloading. lastFetchedCoordinate is only set by a successful fetch, so after a
        // failure moving the map tries again.
        if isSameSpot(lastFetchedCoordinate, coordinate) {
            lastCoordinate = coordinate // Allow manual retry to pick up this small change
            return
        }

        lastCoordinate = coordinate
        fetchTask?.cancel()

        // Show loading immediately if we have no data yet, so the loading screen appears
        // directly instead of briefly flashing the empty state.
        if currentWeather == nil {
            isLoading = true
        }

        fetchTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard !Task.isCancelled else { return }
            await fetchWeatherAndLocation()
        }
    }

    func retry() {
        #if DEBUG
        if isShowingFixture { return }
        #endif
        guard lastCoordinate != nil else { return }
        startFetch(isRefresh: false)
    }

    /// Pull to refresh. The fetch runs in its own task rather than in the `refreshable`
    /// one: SwiftUI cancels that task when the gesture is interrupted or the view updates
    /// mid-refresh, which used to abort the request and throw the forecast away.
    func refresh() async {
        #if DEBUG
        if isShowingFixture { return }
        #endif
        guard lastCoordinate != nil else { return }
        await startFetch(isRefresh: true).value
    }

    /// Re-fetches when the data is older than `maxAge`, e.g. when the app returns to the foreground.
    func refreshIfStale(maxAge: TimeInterval = 30 * 60) {
        guard let fetchedAt, WeatherClock.now.timeIntervalSince(fetchedAt) > maxAge else { return }
        retry()
    }

    @discardableResult
    private func startFetch(isRefresh: Bool) -> Task<Void, Never> {
        fetchTask?.cancel()
        let task = Task { @MainActor in
            await fetchWeatherAndLocation(isRefresh: isRefresh)
        }
        fetchTask = task
        return task
    }

    /// Best effort and on its own, so a slow NOAA server never holds up the forecast. After a
    /// failure the previous data stays: its predictions reach days ahead.
    private func updateKpIfNeeded() {
        if let kpFetchedAt, WeatherClock.now.timeIntervalSince(kpFetchedAt) < 15 * 60 { return }
        guard kpTask == nil else { return }
        kpTask = Task { @MainActor in
            defer { kpTask = nil }
            guard let forecast = try? await KpIndexService.fetch(), !Task.isCancelled else { return }
            kpForecast = forecast
            kpFetchedAt = WeatherClock.now
        }
    }

    private func isSameSpot(_ a: CLLocationCoordinate2D?, _ b: CLLocationCoordinate2D) -> Bool {
        guard let a else { return false }
        return CLLocation(latitude: a.latitude, longitude: a.longitude)
            .distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude)) < 2000
    }

    private func fetchWeatherAndLocation(isRefresh: Bool = false) async {
        guard let coordinate = lastCoordinate else { return }
        generation += 1
        let request = generation
        let showsSamePlace = currentWeather != nil && isSameSpot(lastFetchedCoordinate, coordinate)

        // A pull to refresh has its own spinner; anything else shows the toolbar spinner
        // (or the skeleton when there is nothing on screen yet).
        if !isRefresh {
            isLoading = true
        }

        updateKpIfNeeded()

        // Start DIPUL drone-weather fetch concurrently with Open-Meteo (best-effort, no failure on error)
        let dipulTask = Task { () -> DIPULWeatherData? in
            guard DIPULWeatherService.isWithinCoverage(coordinate) else { return nil }
            return try? await DIPULWeatherService.fetchDroneWeather(for: coordinate)
        }

        do {
            async let weather = WeatherService.fetchCurrentWeather(for: coordinate)
            async let name = geocoder.placename(for: coordinate)
            let w = try await weather
            let n = await name
            let dipul = await dipulTask.value
            // A newer fetch (the map moved, or another refresh) owns the screen now.
            guard request == generation else { return }

            self.currentWeather = w
            // Geocoding is best effort and rate-limited by Apple: on the same spot, keep the
            // name we had rather than dropping to "Unknown Location".
            if let n {
                self.locationName = n
            } else if !showsSamePlace {
                self.locationName = nil
            }
            self.dipulWeather = dipul
            self.hourlyForecasts = buildHourlyForecasts()
            self.updateCurrentDetails()
            self.fetchedAt = WeatherClock.now
            self.lastFetchedCoordinate = coordinate
            self.loadError = nil
            self.refreshError = nil
        } catch is CancellationError {
            // Superseded or cancelled: whoever replaced this fetch updates the screen.
            dipulTask.cancel()
            return
        } catch {
            dipulTask.cancel()
            guard request == generation else { return }
            let failure = error as? WeatherService.WeatherError ?? .badResponse(reason: error.localizedDescription)

            if showsSamePlace {
                // Keep the forecast on screen and say it couldn't be updated. Re-slice the
                // hours so "Now" still means now, not the hour of the last good fetch.
                self.refreshError = failure
                self.hourlyForecasts = buildHourlyForecasts()
            } else {
                // The forecast on screen (if any) is for somewhere else: never show it as
                // if it were for here.
                self.currentWeather = nil
                self.dipulWeather = nil
                self.hourlyForecasts = []
                self.loadError = failure
                self.refreshError = nil
            }
        }

        if request == generation {
            isLoading = false
        }
    }

    func conditionDescription(for code: Int) -> String {
        switch code {
        case 0: return NSLocalizedString("Clear", comment: "Weather condition")
        case 1: return NSLocalizedString("Mainly clear", comment: "Weather condition")
        case 2: return NSLocalizedString("Partly cloudy", comment: "Weather condition")
        case 3: return NSLocalizedString("Overcast", comment: "Weather condition")
        case 45, 48: return NSLocalizedString("Fog", comment: "Weather condition")
        case 51, 53, 55: return NSLocalizedString("Drizzle", comment: "Weather condition")
        case 56, 57: return NSLocalizedString("Freezing Drizzle", comment: "Weather condition")
        case 61, 63, 65: return NSLocalizedString("Rain", comment: "Weather condition")
        case 66, 67: return NSLocalizedString("Freezing Rain", comment: "Weather condition")
        case 71, 73, 75, 77: return NSLocalizedString("Snow", comment: "Weather condition")
        case 80, 81, 82: return NSLocalizedString("Showers", comment: "Weather condition")
        case 85, 86: return NSLocalizedString("Snow Showers", comment: "Weather condition")
        case 95, 96, 99: return NSLocalizedString("Thunderstorm", comment: "Weather condition")
        default: return NSLocalizedString("Unknown", comment: "Unknown weather condition")
        }
    }

    func windDirectionText(deg: Double) -> String {
        let keys = ["North", "Northeast", "East", "Southeast", "South", "Southwest", "West", "Northwest"]
        let idx = Int((deg + 22.5) / 45.0) & 7
        return NSLocalizedString(keys[idx], comment: "Wind direction")
    }

    // MARK: - Hourly forecast

    struct HourlyForecast: Identifiable {
        var id: String { timeString }
        let timeString: String
        let time: Date
        let temperature: Double?
        let precipitation: Double?
        let precipProbability: Int?
        let windspeed: Double?
        let winddirection: Double?
        let humidity: Int?
        let apparentTemperature: Double?
        let windgust: Double?
        let pressure: Double?
        let cloudcover: Int?
        let visibility: Double?
        let dewpoint: Double?
        let weathercode: Int?
        // DIPUL-specific fields (nil when outside coverage)
        let wind100mSpeed: Double?
        let wind100mDirection: Double?
        let dipulRain: Double?
        let dipulSnow: Double?
    }

    struct HourAssessment: Identifiable {
        var id: String { forecast.id }
        let forecast: HourlyForecast
        let assessment: FlightAssessment
    }

    private func buildHourlyForecasts() -> [HourlyForecast] {
        guard let h = currentWeather?.hourly, !h.time.isEmpty else { return [] }

        var results: [HourlyForecast] = []
        let formatter = localTimestampParser
        for (index, timeStr) in h.time.enumerated() {
            let dt = formatter.date(from: timeStr) ?? Date()

            // Match the DIPUL forecast for this hour slot (DIPUL timestamps are on full hours).
            // Only within half an hour, so slots past the end of DIPUL's range don't borrow
            // the last available hour.
            let dipulSlot = dipulWeather?.forecasts
                .min(by: { abs($0.timestamp.timeIntervalSince(dt)) < abs($1.timestamp.timeIntervalSince(dt)) })
                .flatMap { abs($0.timestamp.timeIntervalSince(dt)) <= 1800 ? $0 : nil }

            results.append(HourlyForecast(
                timeString: timeStr,
                time: dt,
                temperature: dipulSlot?.temperatureCelsius ?? h.temperature2m?.element(at: index),
                precipitation: h.precipitation?.element(at: index),
                precipProbability: h.precipitationProbability?.element(at: index),
                windspeed: dipulSlot?.wind10m?.speed ?? h.windspeed10m?.element(at: index),
                winddirection: dipulSlot?.wind10m?.directionDegrees ?? h.winddirection10m?.element(at: index),
                humidity: h.relativeHumidity2m?.element(at: index),
                apparentTemperature: h.apparentTemperature?.element(at: index),
                windgust: dipulSlot?.wind10m?.gust ?? h.windgusts10m?.element(at: index),
                pressure: h.pressureMsl?.element(at: index),
                cloudcover: h.cloudcover?.element(at: index),
                visibility: h.visibility?.element(at: index),
                dewpoint: h.dewpoint2m?.element(at: index),
                weathercode: h.weathercode?.element(at: index),
                wind100mSpeed: dipulSlot?.wind100m?.speed,
                wind100mDirection: dipulSlot?.wind100m?.directionDegrees,
                dipulRain: dipulSlot?.rainMmPerHour,
                dipulSnow: dipulSlot?.snowCmPerHour
            ))
        }
        let now = WeatherClock.now
        let currentHour = locationCalendar.dateInterval(of: .hour, for: now)?.start ?? now
        return Array(results.filter { $0.time >= currentHour }.prefix(24))
    }

    private var currentIndex: Int? {
        guard let current = currentWeather?.currentWeather.time,
              let times = currentWeather?.hourly?.time else { return nil }
        if let idx = times.firstIndex(of: current) { return idx }
        let formatter = localTimestampParser
        guard let currentDate = formatter.date(from: current) else { return nil }
        var nearestIndex: Int? = nil
        var nearestInterval: TimeInterval = Double.greatestFiniteMagnitude
        for (i, t) in times.enumerated() {
            if let dt = formatter.date(from: t) {
                let interval = abs(dt.timeIntervalSince(currentDate))
                if interval < nearestInterval {
                    nearestInterval = interval
                    nearestIndex = i
                }
            }
        }
        return nearestIndex
    }

    // MARK: - Wind

    var dipulAvailable: Bool { dipulWeather != nil }

    /// Wind at multiple AGL heights for the hour nearest to `date` (nil = now): DIPUL's
    /// 10/50/100/150 m inside its coverage, Open-Meteo's 10/80/120 m everywhere else.
    func windProfile(at date: Date? = nil) -> [DIPULWeatherData.WindAtHeight] {
        guard let forecasts = dipulWeather?.forecasts, !forecasts.isEmpty else {
            return openMeteoWindProfile(at: date)
        }
        guard let date else { return dipulWeather?.current?.winds ?? [] }
        let slot = forecasts.min { abs($0.timestamp.timeIntervalSince(date)) < abs($1.timestamp.timeIntervalSince(date)) }
        return slot?.winds ?? []
    }

    /// The wind ladder's data comes from Open-Meteo rather than DIPUL.
    var windProfileIsOpenMeteo: Bool { !dipulAvailable && !openMeteoWindProfile(at: nil).isEmpty }

    private func openMeteoWindProfile(at date: Date?) -> [DIPULWeatherData.WindAtHeight] {
        guard let h = currentWeather?.hourly else { return [] }
        let index: Int?
        if let date {
            let formatter = localTimestampParser
            index = h.time.indices.min { a, b in
                let da = formatter.date(from: h.time[a]).map { abs($0.timeIntervalSince(date)) } ?? .infinity
                let db = formatter.date(from: h.time[b]).map { abs($0.timeIntervalSince(date)) } ?? .infinity
                return da < db
            }
        } else {
            index = currentIndex
        }
        guard let index else { return [] }

        var winds: [DIPULWeatherData.WindAtHeight] = []
        func add(_ height: Int, _ speeds: [Double]?, _ directions: [Double]?, gust: Double? = nil) {
            guard let speed = speeds?.element(at: index), let direction = directions?.element(at: index) else { return }
            winds.append(DIPULWeatherData.WindAtHeight(heightMeters: height, speed: speed, directionDegrees: direction, gust: gust))
        }
        add(10, h.windspeed10m, h.winddirection10m, gust: h.windgusts10m?.element(at: index))
        add(80, h.windspeed80m, h.winddirection80m)
        add(120, h.windspeed120m, h.winddirection120m)
        // A ladder with one rung says nothing the hero doesn't already.
        return winds.count > 1 ? winds : []
    }

    /// Wind at the most representative height for drone ops: DIPUL 100 m AGL when available,
    /// then DIPUL 10 m, then Open-Meteo 10 m.
    var currentWind: (speed: Double, direction: Double, heightMeters: Int)? {
        if let w = dipulWeather?.current?.wind100m { return (w.speed, w.directionDegrees, 100) }
        if let w = dipulWeather?.current?.wind10m { return (w.speed, w.directionDegrees, 10) }
        guard let current = currentWeather?.currentWeather else { return nil }
        return (current.windspeed, current.winddirection, 10)
    }

    var currentGust: Double? {
        dipulWeather?.current?.wind10m?.gust ?? windGust ?? currentWeather?.currentWeather.windgusts
    }

    // MARK: - Details

    private func updateCurrentDetails() {
        currentHumidity = nil
        qnh = nil
        cloudCover = nil
        dewpoint = nil
        visibility = nil
        windGust = nil
        dailyHigh = nil
        dailyLow = nil
        sunrise = nil
        sunset = nil
        sunriseTimes = []
        sunsetTimes = []
        uvIndex = nil
        precipitationDay = nil
        precipitationProbMax = nil
        dailyMaxGust = nil
        nightStart = nil
        nightEnd = nil
        pressureTrend = nil

        guard let idx = currentIndex, let h = currentWeather?.hourly else { return }
        self.currentHumidity = h.relativeHumidity2m?.element(at: idx)
        if let p = h.pressureMsl?.element(at: idx) { self.qnh = p }
        if let cc = h.cloudcover?.element(at: idx) { self.cloudCover = cc }
        if let dew = h.dewpoint2m?.element(at: idx) { self.dewpoint = dew }
        if let now = h.pressureMsl?.element(at: idx), let later = h.pressureMsl?.element(at: idx + 3) {
            self.pressureTrend = later - now
        }
        if let vis = h.visibility?.element(at: idx) { self.visibility = vis }

        if let gust = currentWeather?.currentWeather.windgusts { self.windGust = gust }
        else if let g = h.windgusts10m?.element(at: idx) { self.windGust = g }

        // Prefer DIPUL data where available: ICON-D2 is higher resolution and aviation-grade
        if let dipulCurrent = dipulWeather?.current {
            if let dipulQNH = dipulCurrent.qnhHPa { self.qnh = dipulQNH }
            if let cloud = dipulCurrent.totalCloudCoverPercent { self.cloudCover = Int(cloud.rounded()) }
            if let humid = dipulCurrent.humidityPercent { self.currentHumidity = Int(humid.rounded()) }
            if let gust = dipulCurrent.wind10m?.gust { self.windGust = gust }
        }

        if let d = currentWeather?.daily {
            self.dailyHigh = d.temperature2mMax?.first
            self.dailyLow = d.temperature2mMin?.first

            let formatter = localTimestampParser
            self.sunriseTimes = (d.sunrise ?? []).compactMap(formatter.date(from:))
            self.sunsetTimes = (d.sunset ?? []).compactMap(formatter.date(from:))
            self.sunrise = sunriseTimes.first.map { WeatherFormat.time($0, in: timeZone) }
            self.sunset = sunsetTimes.first.map { WeatherFormat.time($0, in: timeZone) }

            self.uvIndex = d.uvIndexMax?.first
            self.precipitationDay = d.precipitationSum?.first
            self.precipitationProbMax = d.precipitationProbabilityMax?.first
            if let g = d.windgusts10mMax?.first { self.dailyMaxGust = g }
        }

        // Civil twilight at the forecast spot: tonight's end, tomorrow morning's start.
        let calendar = locationCalendar
        if let coordinate = lastCoordinate,
           let noon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: WeatherClock.now),
           let tomorrowNoon = calendar.date(byAdding: .day, value: 1, to: noon) {
            self.nightStart = SolarTime.event(altitude: SolarTime.civilTwilight, rising: false, noon: noon, coordinate: coordinate)
            if case .time(let dawn) = SolarTime.event(altitude: SolarTime.civilTwilight, rising: true, noon: tomorrowNoon, coordinate: coordinate) {
                self.nightEnd = dawn
            }
        }
    }

    // MARK: - Day/night

    /// Night at the location: before that day's sunrise or after its sunset, both compared
    /// as absolute instants so the device's own time zone plays no part.
    func isNightTime(at date: Date) -> Bool {
        let calendar = locationCalendar
        for (sunrise, sunset) in zip(sunriseTimes, sunsetTimes) where calendar.isDate(sunrise, inSameDayAs: date) {
            return date < sunrise || date >= sunset
        }
        // Fallback: simple hour-based check in the location's local time
        let hour = calendar.component(.hour, from: date)
        return hour >= 18 || hour < 6
    }

    func isCurrentlyNight() -> Bool {
        if let isDay = currentWeather?.currentWeather.isDay {
            return isDay == 0
        }
        return isNightTime(at: WeatherClock.now)
    }

    // MARK: - Weather icon

    struct WeatherIcon {
        let symbol: String
        // Colors for multicolor symbols: Primary, Secondary, Tertiary
        let colors: [Color]
    }

    /// Returns the appropriate SF Symbol and colors for weather conditions
    /// - Parameters:
    ///   - weathercode: WMO weather code (optional - takes priority)
    ///   - cloudcover: Cloud cover percentage (optional - used as fallback)
    ///   - isNight: Whether it's nighttime
    ///   - colorScheme: Current color scheme for adapting colors (e.g. snow)
    func weatherIcon(weathercode: Int? = nil, cloudcover: Int? = nil, isNight: Bool, colorScheme: ColorScheme) -> WeatherIcon {
        let snowColor: Color = colorScheme == .dark ? .white : .gray

        if let code = weathercode {
            switch code {
            case 45, 48:
                return WeatherIcon(symbol: "cloud.fog.fill", colors: [.gray, .white.opacity(0.8)])
            case 51, 53, 55, 56, 57:
                return WeatherIcon(symbol: "cloud.drizzle.fill", colors: [.gray, .cyan])
            case 61, 63, 65, 66, 67:
                return WeatherIcon(symbol: "cloud.rain.fill", colors: [.gray, .blue])
            case 71, 73, 75, 77:
                return WeatherIcon(symbol: "cloud.snow.fill", colors: [.gray, snowColor])
            case 80, 81, 82:
                return isNight
                    ? WeatherIcon(symbol: "cloud.moon.rain.fill", colors: [.gray, .indigo, .blue])
                    : WeatherIcon(symbol: "cloud.sun.rain.fill", colors: [.gray, .yellow, .blue])
            case 85, 86:
                return WeatherIcon(symbol: "cloud.snow.fill", colors: [.gray, snowColor])
            case 95, 96, 99:
                return WeatherIcon(symbol: "cloud.bolt.rain.fill", colors: [.gray, .blue])
            case 0, 1:
                return isNight
                    ? WeatherIcon(symbol: "moon.stars.fill", colors: [.indigo, .white])
                    : WeatherIcon(symbol: "sun.max.fill", colors: [.yellow, .orange])
            case 2:
                return isNight
                    ? WeatherIcon(symbol: "cloud.moon.fill", colors: [.gray, .indigo])
                    : WeatherIcon(symbol: "cloud.sun.fill", colors: [.gray, .yellow])
            case 3:
                return WeatherIcon(symbol: "cloud.fill", colors: [.gray, .gray.opacity(0.6)])
            default:
                break
            }
        }

        if let cloud = cloudcover {
            switch cloud {
            case 0..<20:
                return isNight
                    ? WeatherIcon(symbol: "moon.stars.fill", colors: [.indigo, .white])
                    : WeatherIcon(symbol: "sun.max.fill", colors: [.yellow, .orange])
            case 20..<60:
                return isNight
                    ? WeatherIcon(symbol: "cloud.moon.fill", colors: [.gray, .indigo])
                    : WeatherIcon(symbol: "cloud.sun.fill", colors: [.gray, .yellow])
            default:
                return WeatherIcon(symbol: "cloud.fill", colors: [.gray, .gray.opacity(0.6)])
            }
        }

        return isNight
            ? WeatherIcon(symbol: "moon.stars.fill", colors: [.indigo, .white])
            : WeatherIcon(symbol: "sun.max.fill", colors: [.yellow, .orange])
    }

    // MARK: - Flight assessment

    var limits: FlightLimits { FlightLimits.forClass(droneClass) }

    private var currentInputs: FlightInputs? {
        guard let weather = currentWeather, let wind = currentWind else { return nil }
        let dipulCurrent = dipulWeather?.current
        return FlightInputs(
            wind: wind.speed,
            windHeight: wind.heightMeters,
            gust: currentGust ?? 0,
            visibility: visibility ?? 10000,
            rain: dipulCurrent?.rainMmPerHour ?? weather.currentWeather.precipitation ?? 0,
            snow: dipulCurrent?.snowCmPerHour ?? 0,
            precipChance: hourlyForecasts.first(where: { $0.time > WeatherClock.now })?.precipProbability ?? 0,
            precipChanceIsNextHour: true,
            weathercode: weather.currentWeather.weathercode,
            temperature: dipulCurrent?.temperatureCelsius ?? weather.currentWeather.temperature,
            isNight: isCurrentlyNight(),
            kp: kpForecast?.value(at: WeatherClock.now)
        )
    }

    private func inputs(for hour: HourlyForecast) -> FlightInputs {
        FlightInputs(
            wind: hour.wind100mSpeed ?? hour.windspeed ?? 0,
            windHeight: hour.wind100mSpeed != nil ? 100 : 10,
            gust: hour.windgust ?? 0,
            visibility: hour.visibility ?? 10000,
            rain: hour.dipulRain ?? hour.precipitation ?? 0,
            snow: hour.dipulSnow ?? 0,
            precipChance: hour.precipProbability ?? 0,
            precipChanceIsNextHour: false,
            weathercode: hour.weathercode ?? 0,
            temperature: hour.temperature ?? 15,
            isNight: isNightTime(at: hour.time),
            kp: kpForecast?.value(at: hour.time)
        )
    }

    var currentAssessment: FlightAssessment {
        guard let inputs = currentInputs else { return FlightAssessment(condition: .poor, factors: []) }
        return FlightAssessment.evaluate(inputs, limits: limits)
    }

    /// One assessment per forecast hour. The first slot is "now" and uses the current
    /// conditions, so the band never contradicts the verdict above it.
    var hourAssessments: [HourAssessment] {
        let current = currentAssessment
        return hourlyForecasts.enumerated().map { index, hour in
            HourAssessment(
                forecast: hour,
                assessment: index == 0 ? current : FlightAssessment.evaluate(inputs(for: hour), limits: limits)
            )
        }
    }

    /// One line on when conditions change, e.g. "Good until 16:00" or "Good from 09:00".
    func windowSummary(_ hours: [HourAssessment]) -> String? {
        guard hours.count > 1 else { return nil }
        let now = hours[0].assessment.condition

        // Read as a continuation of the verdict above it: "Good to fly / Until 6:00 PM".
        if now == .good {
            if let change = hours.first(where: { $0.assessment.condition != .good }) {
                return String(format: NSLocalizedString("Until %@", comment: "Under the 'Good to fly' verdict: conditions stay good until a time"), WeatherFormat.dayTime(change.forecast.time, in: timeZone))
            }
            return NSLocalizedString("For the next 24 hours", comment: "Under the 'Good to fly' verdict: good for the whole forecast")
        }

        if let good = hours.first(where: { $0.assessment.condition == .good }) {
            return String(format: NSLocalizedString("Better from %@", comment: "Under a caution or no-fly verdict: good conditions start at a time"), WeatherFormat.dayTime(good.forecast.time, in: timeZone))
        }
        if let better = hours.first(where: { $0.assessment.condition < now }) {
            return String(format: NSLocalizedString("Improves at %@", comment: "Flight window: conditions get better at a time"), WeatherFormat.dayTime(better.forecast.time, in: timeZone))
        }
        return NSLocalizedString("No good window in the next 24 hours", comment: "Flight window: no good hours")
    }
}

extension Array {
    func element(at index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

// MARK: - Preview

#Preview {
    NavigationStack {
        WeatherView()
    }
    .environmentObject(DroneSettings())
    .environmentObject(WeatherViewModel())
}
