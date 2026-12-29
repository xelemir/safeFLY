//
//  WeatherViewModel.swift
//  safeFLY
//
//  Loads the forecast and turns it into hourly verdicts, for the weather tab and the widget.
//

import SwiftUI
import Combine
import CoreLocation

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
    @Published var droneModel: DroneModel?
    /// Metres above ground the wind is rated at.
    @Published var flightHeight = 100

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
        if currentWeather != nil, isSameSpot(lastFetchedCoordinate, coordinate) {
            // Back to the place on screen while another one is still loading: drop that one.
            if !isSameSpot(lastCoordinate, coordinate) {
                fetchTask?.cancel()
                generation += 1
                isLoading = false
            }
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

    /// One forecast for one place, without the map: for the widget and the golden hour check.
    func load(for coordinate: CLLocationCoordinate2D) async -> Bool {
        lastCoordinate = coordinate
        await fetchWeatherAndLocation()
        await kpTask?.value
        return currentWeather != nil && loadError == nil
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
    func updateKpIfNeeded() {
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
        /// Wind at every height the forecast has for this hour, DIPUL's or Open-Meteo's.
        let winds: [DIPULWeatherData.WindAtHeight]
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
                winds: dipulSlot?.winds.isEmpty == false ? dipulSlot!.winds : openMeteoWinds(h, at: index),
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
        let winds = openMeteoWinds(h, at: index)
        // A ladder with one rung says nothing the hero doesn't already.
        return winds.count > 1 ? winds : []
    }

    private func openMeteoWinds(_ h: WeatherResponse.Hourly, at index: Int) -> [DIPULWeatherData.WindAtHeight] {
        var winds: [DIPULWeatherData.WindAtHeight] = []
        func add(_ height: Int, _ speeds: [Double]?, _ directions: [Double]?, gust: Double? = nil) {
            guard let speed = speeds?.element(at: index), let direction = directions?.element(at: index) else { return }
            winds.append(DIPULWeatherData.WindAtHeight(heightMeters: height, speed: speed, directionDegrees: direction, gust: gust))
        }
        add(10, h.windspeed10m, h.winddirection10m, gust: h.windgusts10m?.element(at: index))
        add(80, h.windspeed80m, h.winddirection80m)
        add(120, h.windspeed120m, h.winddirection120m)
        return winds
    }

    /// The wind at `height`: the forecast's own value, or one worked out between the heights
    /// around it. Wind grows with the logarithm of the height near the ground, so that is how
    /// the gap from 10 m up to 80 m is filled; above, in a straight line. nil outside the data.
    nonisolated static func wind(at height: Int, in winds: [DIPULWeatherData.WindAtHeight]) -> DIPULWeatherData.WindAtHeight? {
        if let exact = winds.first(where: { $0.heightMeters == height }) { return exact }
        guard let below = winds.filter({ $0.heightMeters < height }).max(by: { $0.heightMeters < $1.heightMeters }),
              let above = winds.filter({ $0.heightMeters > height }).min(by: { $0.heightMeters < $1.heightMeters }),
              below.heightMeters > 0 else { return nil }
        let (h, low, high) = (Double(height), Double(below.heightMeters), Double(above.heightMeters))
        let share = high <= 80 ? log(h / low) / log(high / low) : (h - low) / (high - low)
        return DIPULWeatherData.WindAtHeight(
            heightMeters: height,
            speed: below.speed + (above.speed - below.speed) * share,
            directionDegrees: share < 0.5 ? below.directionDegrees : above.directionDegrees,
            gust: nil
        )
    }

    /// The wind the verdict is based on: at the flight height, or at 10 m when the forecast has
    /// nothing aloft.
    func ratedWind(for hour: HourlyForecast) -> DIPULWeatherData.WindAtHeight? {
        if let wind = Self.wind(at: flightHeight, in: hour.winds) { return wind }
        guard let speed = hour.windspeed else { return nil }
        return DIPULWeatherData.WindAtHeight(heightMeters: 10, speed: speed, directionDegrees: hour.winddirection ?? 0, gust: nil)
    }

    var currentWind: (speed: Double, direction: Double, heightMeters: Int)? {
        let winds = dipulWeather?.current?.winds ?? []
        if let w = Self.wind(at: flightHeight, in: winds.isEmpty ? openMeteoWindProfile(at: nil) : winds) {
            return (w.speed, w.directionDegrees, w.heightMeters)
        }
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

    var limits: FlightLimits { droneModel.map(FlightLimits.forModel) ?? .forClass(droneClass) }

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
            wind: ratedWind(for: hour)?.speed ?? 0,
            windHeight: ratedWind(for: hour)?.heightMeters ?? 10,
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
    func windowSummary(_ hours: [HourAssessment], at date: Date = WeatherClock.now) -> String? {
        guard hours.count > 1 else { return nil }
        let now = hours[0].assessment.condition

        // Read as a continuation of the verdict above it: "Good to fly / Until 6:00 PM".
        if now == .good {
            if let change = hours.first(where: { $0.assessment.condition != .good }) {
                return String(format: NSLocalizedString("Until %@", comment: "Under the 'Good to fly' verdict: conditions stay good until a time"), WeatherFormat.dayTime(change.forecast.time, in: timeZone, now: date))
            }
            return NSLocalizedString("For the next 24 hours", comment: "Under the 'Good to fly' verdict: good for the whole forecast")
        }

        if let good = hours.first(where: { $0.assessment.condition == .good }) {
            return String(format: NSLocalizedString("Better from %@", comment: "Under a caution or no-fly verdict: good conditions start at a time"), WeatherFormat.dayTime(good.forecast.time, in: timeZone, now: date))
        }
        if let better = hours.first(where: { $0.assessment.condition < now }) {
            return String(format: NSLocalizedString("Improves at %@", comment: "Flight window: conditions get better at a time"), WeatherFormat.dayTime(better.forecast.time, in: timeZone, now: date))
        }
        return NSLocalizedString("No good window in the next 24 hours", comment: "Flight window: no good hours")
    }
}

extension Array {
    func element(at index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
