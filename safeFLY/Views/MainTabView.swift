//
//  MainTabView.swift
//  safeFLY
//
//  Created by Jan Grüttefien on 17.11.25.
//

import SwiftUI
import WidgetKit
import Combine
import CoreLocation
import MapKit

// One row of the search list. `id` carries the rank so duplicate place names can never
// collide inside a ForEach, and the title is pre-rendered with the completer's highlight
// ranges so the part the user actually typed reads bold.
struct SearchSuggestion: Identifiable, Hashable {
    let id: String
    let title: AttributedString
    let subtitle: String
    let completion: MKLocalSearchCompletion

    static func == (lhs: SearchSuggestion, rhs: SearchSuggestion) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

class SearchManager: NSObject, ObservableObject, MKLocalSearchCompleterDelegate {
    @Published private(set) var suggestions: [SearchSuggestion] = []
    // True between accepting a query fragment and the completer answering, so the list can
    // show a spinner instead of flashing the "no results" state on every keystroke.
    @Published private(set) var isLoading = false

    private var completer = MKLocalSearchCompleter()
    private var activeSearch: MKLocalSearch?

    // Fixed subtitle indicators per covered country (keyed by `ProviderCountry.id`). Subtitles
    // for German results often show the state, so every Bundesland is listed. Country names in
    // the app's languages come from `localizedCountryNames` below; this list only adds the
    // local and alternative spellings Foundation does not produce.
    private static let indicatorsByCountry: [String: [String]] = [
        "DE": ["Deutschland", "Germany", "Baden-Württemberg", "Bayern", "Berlin", "Brandenburg",
               "Bremen", "Hamburg", "Hessen", "Mecklenburg-Vorpommern", "Niedersachsen",
               "Nordrhein-Westfalen", "Rheinland-Pfalz", "Saarland", "Sachsen",
               "Sachsen-Anhalt", "Schleswig-Holstein", "Thüringen"],
        "FR": ["Frankreich", "France"],
        "AT": ["Österreich", "Austria"],
        "NL": ["Niederlande", "Netherlands", "Nederland", "Pays Bas", "Olanda"],
        // Switzerland (+ Liechtenstein, which the Swiss provider also covers)
        "CH": ["Schweiz", "Switzerland", "Suisse", "Svizzera", "Svizra", "Liechtenstein"],
        "LU": ["Luxemburg", "Luxembourg", "Lëtzebuerg"],
        "CZ": ["Tschechien", "Czechia", "Czech Republic", "Česko", "Česká republika",
               "République tchèque", "República Checa", "Repubblica Ceca", "Republica Cehă",
               "Τσεχική Δημοκρατία"],
        "BE": ["Belgien", "Belgium", "België", "Belgique"],
        "DK": ["Dänemark", "Denmark", "Danmark"],
        "SE": ["Schweden", "Sweden", "Sverige"],
        "FI": ["Finnland", "Finland", "Suomi", "Åland"],
        "NO": ["Norwegen", "Norway", "Norge", "Noreg"],
        "IE": ["Irland", "Ireland", "Éire"],
        "EE": ["Estland", "Estonia", "Eesti", "Republiken Estland"],
        "BG": ["Bulgarien", "Bulgaria", "България"],
        "SK": ["Slowakei", "Slovakia", "Slovensko"],
        "IS": ["Island", "Iceland", "Ísland"],
        "RO": ["Rumänien", "Romania", "România"],
        "LV": ["Lettland", "Latvia", "Latvija"],
        "SI": ["Slowenien", "Slovenia", "Slovenija"],
        "ES": ["Spanien", "Spain", "España", "Canarias", "Illes Balears", "Islas Baleares"],
        "CY": ["Zypern", "Cyprus", "Κύπρος", "Kıbrıs"]
    ]

    // Indicators that also occur inside places outside the covered country ("Island" in
    // "Long Island", "Ireland" in "Northern Ireland", "Irland" in "Irlanda del Norte"), so they
    // only count as a whole comma-separated part of the subtitle. Everything else stays a
    // substring match, which German subtitles need ("10115 Berlin").
    private static let wholeComponentIndicators: Set<String> = ["Island", "Ireland", "Irland"]

    // Region codes behind each covered country. Liechtenstein has no provider of its own: the
    // Swiss FOCA feed covers it, so it is searchable whenever Switzerland is.
    private static let regionCodesByCountry: [String: [String]] = ["CH": ["CH", "LI"]]

    // Apple Maps writes the country in the app's language ("Alemania", "Κύπρος", "Kypr"), so
    // every covered country's name is generated in each language the app ships and the user
    // prefers. Matched as a whole comma-separated part only: names like "Irlanda" also start
    // places elsewhere ("Irlanda del Norte").
    private static let localizedCountryNames: [String: Set<String>] = {
        let languages = Set(Bundle.main.localizations + Locale.preferredLanguages).subtracting(["Base"])
        var names: [String: Set<String>] = [:]
        for country in ProviderCountries.all {
            let codes = regionCodesByCountry[country.id] ?? [country.id]
            names[country.id] = Set(languages.flatMap { language in
                codes.compactMap { Locale(identifier: language).localizedString(forRegionCode: $0) }
            })
        }
        return names
    }()

    // Countries the search currently accepts results from. Kept in sync with the countries
    // that have at least one enabled provider, so search availability always matches the
    // countries turned on in Settings.
    private var activeIndicators: [String] = SearchManager.indicators(for: nil)
    private var activeCountryNames: Set<String> = SearchManager.countryNames(for: nil)

    override init() {
        super.init()
        completer.delegate = self
        completer.region = MKCoordinateRegion.supportedCountries
        completer.resultTypes = [.address, .pointOfInterest]
    }

    // `nil` or an empty set falls back to every covered country, so search never goes
    // completely dead while the user is still setting providers up.
    private static func indicators(for countryIDs: Set<String>?) -> [String] {
        let ids: [String]
        if let countryIDs, !countryIDs.isEmpty {
            ids = ProviderCountries.all.map(\.id).filter { countryIDs.contains($0) }
        } else {
            ids = ProviderCountries.all.map(\.id)
        }
        return ids.flatMap { indicatorsByCountry[$0] ?? [] }
    }

    private static func countryNames(for countryIDs: Set<String>?) -> Set<String> {
        let ids = countryIDs.flatMap { $0.isEmpty ? nil : $0 } ?? Set(ProviderCountries.all.map(\.id))
        return Set(ids.flatMap { localizedCountryNames[$0] ?? [] })
    }

    // Whether a completer subtitle ("Calle Arrecife, 35010 Las Palmas, España") lies in one of
    // the active countries: a whole part equal to a country name, or a fixed indicator.
    static func subtitle(_ subtitle: String, matchesIndicators indicators: [String],
                         countryNames: Set<String>) -> Bool {
        let components = subtitle
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
        if components.contains(where: countryNames.contains) { return true }
        return indicators.contains { indicator in
            wholeComponentIndicators.contains(indicator)
                ? components.contains(indicator)
                : subtitle.contains(indicator)
        }
    }

    // Exposed for tests: the indicators and country names search accepts for these countries.
    static func filterTerms(for countryIDs: Set<String>) -> (indicators: [String], countryNames: Set<String>) {
        (indicators(for: countryIDs), countryNames(for: countryIDs))
    }

    func updateEnabledCountries(_ countryIDs: Set<String>) {
        activeIndicators = SearchManager.indicators(for: countryIDs)
        activeCountryNames = SearchManager.countryNames(for: countryIDs)
    }

    func updateQuery(_ query: String) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        // An empty field must also empty the results. Without this the completer simply
        // stops answering and the last query's rows stay on screen.
        guard !trimmed.isEmpty else {
            clear()
            return
        }
        isLoading = true
        completer.queryFragment = trimmed
    }

    // Drops every result and cancels work in flight. Called when the field is cleared and
    // after a result is picked, so returning to the tab never shows a stale list.
    func clear() {
        activeSearch?.cancel()
        activeSearch = nil
        completer.cancel()
        suggestions = []
        isLoading = false
    }

    // Turns a completion into real coordinates. Any previous lookup is cancelled first, so
    // quickly tapping two rows can't have the loser's response win the race.
    @MainActor
    func resolve(_ suggestion: SearchSuggestion) async -> SearchCoordinate? {
        activeSearch?.cancel()
        let localSearch = MKLocalSearch(request: MKLocalSearch.Request(completion: suggestion.completion))
        activeSearch = localSearch
        defer { if activeSearch === localSearch { activeSearch = nil } }

        guard let item = try? await localSearch.start().mapItems.first else { return nil }
        let coordinate = item.placemark.coordinate
        return SearchCoordinate(latitude: coordinate.latitude, longitude: coordinate.longitude)
    }

    func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        let filtered = completer.results.filter { completion in
            SearchManager.subtitle(completion.subtitle, matchesIndicators: activeIndicators,
                                   countryNames: activeCountryNames)
        }
        suggestions = filtered.prefix(14).enumerated().map { index, completion in
            SearchSuggestion(
                id: "\(index)\u{1F}\(completion.title)\u{1F}\(completion.subtitle)",
                title: SearchManager.highlighted(completion.title, ranges: completion.titleHighlightRanges),
                subtitle: completion.subtitle,
                completion: completion
            )
        }
        isLoading = false
    }

    func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {
        suggestions = []
        isLoading = false
    }

    // Bolds the substrings the completer matched against the query.
    private static func highlighted(_ text: String, ranges: [NSValue]) -> AttributedString {
        var attributed = AttributedString(text)
        for value in ranges {
            guard let range = Range(value.rangeValue, in: text),
                  let lower = AttributedString.Index(range.lowerBound, within: attributed),
                  let upper = AttributedString.Index(range.upperBound, within: attributed),
                  lower < upper else { continue }
            attributed[lower..<upper].inlinePresentationIntent = .stronglyEmphasized
        }
        return attributed
    }
}

struct MainTabView: View {
    @StateObject private var droneSettings = DroneSettings()
    @StateObject private var locationManager = LocationManager()
    @StateObject private var searchManager = SearchManager()
    @StateObject private var providersStore = ProvidersStore(registrations: BuiltInProviders.all)
    @StateObject private var offlineMapStore = OfflineMapStore()
    // Owned here so the forecast survives tab switches and can refresh on foregrounding.
    @StateObject private var weather = WeatherViewModel()
    @AppStorage("hasCompletedOnboarding") private var hasCompletedOnboarding = false
    @AppStorage(WeatherPlace.storageKey) private var weatherPlace: String?
    // The launch screen covers the app until the first provider check has answered.
    @State private var isLaunching = Self.showsLaunchScreen
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static var showsLaunchScreen: Bool {
        #if DEBUG
        return !ScreenshotMode.isActive
        #else
        return true
        #endif
    }
    
    var body: some View {
        ZStack {
            TabView(selection: $droneSettings.activeTab) {
            Tab(value: 0) {
                MapView()
            } label: {
                if #available(iOS 26, *) {
                    Label("Fly", image: "DroneIcon")
                } else {
                    Label("Map", image: "DroneIcon")
                }
            }

            Tab(value: 1) {
                NavigationStack {
                    WeatherView()
                }
            } label: {
                Label("Weather", systemImage: "cloud.sun.fill")
            }
            
            // Settings is a page of its own, bottom right. Search moved to the map's top bar,
            // where it opens as a sheet (SearchSheet).
            Tab(value: 2) {
                SettingsView()
            } label: {
                Label("Settings", systemImage: "gear")
            }
            }
            
            if !hasCompletedOnboarding {
                OnboardingView()
                    .transition(.opacity)
            }

            if isLaunching {
                LaunchView()
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 1.06)))
                    .zIndex(1)
            }
        }
        .task {
            guard isLaunching else { return }
            await LaunchView.waitUntilReady(providersStore)
            withAnimation(.easeOut(duration: 0.35)) { isLaunching = false }
        }
        .environmentObject(droneSettings)
        .environmentObject(locationManager)
        .environmentObject(providersStore)
        .environmentObject(offlineMapStore)
        .environmentObject(weather)
        .environmentObject(searchManager)
        // A tick when switching tabs, and a success when an offline map finishes downloading
        // (it may finish while the pilot is elsewhere in the app).
        .sensoryFeedback(.selection, trigger: droneSettings.activeTab)
        .sensoryFeedback(.success, trigger: offlineMapStore.completedDownloads)
        // Entry point for safefly:// links (the App Store in-app event card links here).
        // Every link lands on the map, where the geozones and offline maps live; the scheme
        // is registered in Info.plist under CFBundleURLTypes.
        .onOpenURL { url in
            guard url.scheme == "safefly" else { return }
            droneSettings.activeTab = 0
        }
        // Keep place search scoped to the countries that actually have a provider turned on,
        // so every enabled country is searchable (and newly enabled ones become so instantly).
        .onAppear {
            searchManager.updateEnabledCountries(enabledCountryIDs)
            weather.droneClass = droneSettings.droneClass
            SharedStore.droneClass = droneSettings.droneClass
            weather.droneModel = droneSettings.droneModel
            SharedStore.droneModel = droneSettings.droneModel
            weather.flightHeight = droneSettings.flightHeight
            SharedStore.flightHeight = droneSettings.flightHeight
            updateWeatherIfNeeded()
        }
        // Weather follows the chosen place, fetched only while the weather tab is open.
        .onChange(of: weatherPlace) { _, _ in updateWeatherIfNeeded() }
        .onChange(of: locationManager.authorizationStatus) { _, _ in updateWeatherIfNeeded() }
        .onChange(of: droneSettings.lastCameraLatitude) { _, _ in updateWeatherIfNeeded() }
        .onChange(of: droneSettings.lastCameraLongitude) { _, _ in updateWeatherIfNeeded() }
        .onChange(of: droneSettings.activeTab) { _, newTab in
            if newTab == 1 { locationManager.refresh() }
            updateWeatherIfNeeded()
        }
        .onChange(of: droneSettings.droneClass) { _, newValue in
            weather.droneClass = newValue
            SharedStore.droneClass = newValue
            droneChanged()
        }
        .onChange(of: droneSettings.droneModel) { _, newValue in
            weather.droneModel = newValue
            SharedStore.droneModel = newValue
            droneChanged()
        }
        .onChange(of: droneSettings.flightHeight) { _, newValue in
            weather.flightHeight = newValue
            SharedStore.flightHeight = newValue
            droneChanged()
        }
        // The widget and the golden hour check work with the pilot's position, not the map's.
        .onReceive(locationManager.$lastLocation) { location in
            guard let location else { return }
            // Handed over: @Published announces a value before the property holds it.
            updateWeatherIfNeeded(location: location)
            guard SharedStore.update(location: location) else { return }
            WidgetCenter.shared.reloadAllTimelines()
        }
        #if DEBUG
        .task {
            if ScreenshotMode.opensSettings { droneSettings.activeTab = 2 }
            await ScreenshotMode.run(droneSettings: droneSettings, weather: weather)
        }
        #endif
        .onChange(of: providersStore.enabledProviderIDs) { _, _ in
            searchManager.updateEnabledCountries(enabledCountryIDs)
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active {
                locationManager.refresh()
                Task {
                    await providersStore.refreshAllStatuses(force: true)
                }
                // Silently keep downloaded offline datasets (NL, AT) up to date, at most
                // once a day per provider. Fully in the background; invisible to the user.
                providersStore.refreshDownloadableDatasetsInBackground()
                weather.refreshIfStale()
                Task { await GoldenHourAlerts.shared.checkIfStale() }
            } else if newPhase == .background {
                GoldenHourAlerts.shared.scheduleBackgroundCheck()
            }
        }
    }

    // Countries with at least one enabled provider — the set place search accepts results
    // from. A country with nothing switched on renders nothing, so it isn't searchable either.
    private var enabledCountryIDs: Set<String> {
        Set(ProviderCountries.all
            .filter { country in country.providerIDs.contains { providersStore.isProviderActive($0) } }
            .map(\.id))
    }

    /// The widget and a planned golden hour notification carry a verdict for the old settings.
    private func droneChanged() {
        WidgetCenter.shared.reloadAllTimelines()
        Task { await GoldenHourAlerts.shared.check() }
    }

    private func updateWeatherIfNeeded(location: CLLocationCoordinate2D? = nil) {
        guard droneSettings.activeTab == 1 else { return }
        let isAuthorized = locationManager.isAuthorized
        guard let coordinate = WeatherPlace.chosen(weatherPlace, isAuthorized: isAuthorized).coordinate(
            isAuthorized: isAuthorized,
            location: location ?? locationManager.lastLocation,
            lastKnown: SharedStore.lastLocation,
            mapCenter: CLLocationCoordinate2D(latitude: droneSettings.lastCameraLatitude, longitude: droneSettings.lastCameraLongitude)
        ) else { return }
        weather.update(for: coordinate)
    }
}

#Preview {
    MainTabView()
}
