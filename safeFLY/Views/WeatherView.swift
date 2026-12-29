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

// MARK: - View

struct WeatherView: View {
    @EnvironmentObject private var viewModel: WeatherViewModel
    @Environment(\.colorScheme) private var colorScheme
    @EnvironmentObject private var locationManager: LocationManager
    @Environment(\.openURL) private var openURL
    @AppStorage(WeatherPlace.storageKey) private var storedPlace: String?
    @ObservedObject private var network = NetworkMonitor.shared
    @State private var selectedHour = 0
    @State private var showsKpInfo = false

    private var timeZone: TimeZone { viewModel.timeZone }

    private var place: WeatherPlace { .chosen(storedPlace, isAuthorized: locationManager.isAuthorized) }

    private var hasLocation: Bool {
        locationManager.isAuthorized && (locationManager.lastLocation ?? SharedStore.lastLocation) != nil
    }

    /// Space above the first line of every weather state, under the bar.
    static let topPadding: CGFloat = 8

    var body: some View {
        // The page's own header is the title; the bar holds the choice of the place, at hand in
        // every state of the page.
        content
            .navigationTitle(NSLocalizedString("Weather", comment: "Weather navigation title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Picker(NSLocalizedString("Weather for", comment: "Accessibility label of the choice between the pilot's location and the map centre"), selection: Binding(
                        get: { place },
                        set: { storedPlace = $0.rawValue }
                    )) {
                        ForEach(WeatherPlace.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .fixedSize()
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
        if place == .mine, !hasLocation {
            if locationManager.isAuthorized, !locationManager.hasFailed {
                WeatherSkeletonView()
            } else {
                locationNeededView
            }
        } else if let weather = viewModel.currentWeather {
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

                if place == .mine, locationManager.lastLocation == nil, locationManager.hasFailed {
                    InfoNote(text: NSLocalizedString("Your location can't be found right now. This is the weather at your last known one.", comment: "Weather tab: note above weather for an older location"), symbol: "location.slash")
                }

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

    private var placeName: String {
        viewModel.locationName ?? NSLocalizedString("Unknown Location", comment: "Unknown location placeholder")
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
                Text(placeName)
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
        let ratedWind = viewModel.ratedWind(for: forecast)
        let wind = ratedWind?.speed
        let windTitle = ratedWind.map {
            String(format: NSLocalizedString("Wind (%ld m)", comment: "Wind speed at a height above ground, short"), $0.heightMeters)
        } ?? NSLocalizedString("Wind", comment: "Wind metric")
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
                format: viewModel.droneModel == nil
                    ? NSLocalizedString("Rated for %@ drones: caution from %@ m/s wind, not recommended from %@ m/s. Change your drone class in Settings.", comment: "Explains how the flight verdict is calculated")
                    : NSLocalizedString("Rated for the %@: caution from %@ m/s wind, not recommended from %@ m/s. Change your drone in Settings.", comment: "Explains how the flight verdict is calculated for a drone model"),
                viewModel.droneModel?.name ?? viewModel.droneClass.rawValue,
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
            message: error.message,
            place: placeName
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
            message: NSLocalizedString("Move the map to see weather conditions", comment: "Move map instruction"),
            place: placeName
        ) {
            EmptyView()
        }
    }

    /// "My Location" is chosen, but there is none: not allowed, or not found.
    private var locationNeededView: some View {
        statePage(
            symbol: "location.slash",
            color: DS.Palette.secondaryInk,
            title: NSLocalizedString("No Location", comment: "Weather tab: title when the pilot's location is unknown"),
            message: locationManager.isAuthorized
                ? NSLocalizedString("Your location can't be found right now. Try again, or choose the map centre above.", comment: "Weather tab: location services gave no location")
                : NSLocalizedString("Allow access to your location, or choose the map centre above.", comment: "Weather tab: no permission to use the location"),
            place: nil
        ) {
            Button {
                Haptics.tap()
                if locationManager.isAuthorized {
                    locationManager.refresh()
                } else if locationManager.authorizationStatus == .notDetermined {
                    locationManager.requestPermission()
                } else if let settings = URL(string: UIApplication.openSettingsURLString) {
                    openURL(settings)
                }
            } label: {
                if locationManager.isAuthorized {
                    Label(NSLocalizedString("Try Again", comment: "Retry loading the weather"), systemImage: "arrow.clockwise")
                } else {
                    Label(NSLocalizedString("ONBOARDING.BUTTON.ACTIVATE_LOCATION", comment: "Button that asks for location access"), systemImage: "location")
                }
            }
            .buttonStyle(.pill)
        }
    }

    /// The frame of every screen without a forecast: the same header as the forecast, at
    /// the same place, so switching between states doesn't move anything.
    private func statePage<Actions: View>(
        symbol: String,
        color: Color,
        title: String,
        message: String,
        place: String?,
        @ViewBuilder actions: () -> Actions
    ) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DS.Space.section) {
                VerdictHeader(
                    badge: VerdictBadge(symbol: symbol, color: color, filled: false),
                    title: title,
                    message: message
                ) {
                    if let place { Text(place) }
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

// MARK: - Preview

#Preview {
    NavigationStack {
        WeatherView()
    }
    .environmentObject(DroneSettings())
    .environmentObject(WeatherViewModel())
}
