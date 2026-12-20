//
//  MainTabView.swift
//  safeFLY
//
//  Created by Jan Grüttefien on 17.11.25.
//

import SwiftUI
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

    // Subtitle indicators per covered country (keyed by `ProviderCountry.id`). Subtitles for
    // German results usually show the state rather than the country, so every Bundesland is
    // listed; everywhere else the country name (German + English + local) is enough.
    private static let indicatorsByCountry: [String: [String]] = [
        "DE": ["Deutschland", "Germany", "Baden-Württemberg", "Bayern", "Berlin", "Brandenburg",
               "Bremen", "Hamburg", "Hessen", "Mecklenburg-Vorpommern", "Niedersachsen",
               "Nordrhein-Westfalen", "Rheinland-Pfalz", "Saarland", "Sachsen",
               "Sachsen-Anhalt", "Schleswig-Holstein", "Thüringen"],
        "FR": ["Frankreich", "France"],
        "AT": ["Österreich", "Austria"],
        "NL": ["Niederlande", "Netherlands", "Nederland"],
        // Switzerland (+ Liechtenstein, which the Swiss provider also covers)
        "CH": ["Schweiz", "Switzerland", "Suisse", "Svizzera", "Svizra", "Liechtenstein"],
        "LU": ["Luxemburg", "Luxembourg", "Lëtzebuerg"],
        // CZ search aliases removed with its country row (licence restrictions); the provider
        // file stays in the repo — re-add when the country returns.
        "BE": ["Belgien", "Belgium", "België", "Belgique"],
        "DK": ["Dänemark", "Denmark", "Danmark"],
        "SE": ["Schweden", "Sweden", "Sverige"],
        "FI": ["Finnland", "Finland", "Suomi", "Åland"],
        "NO": ["Norwegen", "Norway", "Norge", "Noreg"],
        "IE": ["Irland", "Ireland", "Éire"],
        "EE": ["Estland", "Estonia", "Eesti"],
        "BG": ["Bulgarien", "Bulgaria", "България"],
        "PT": ["Portugal"],
        "SK": ["Slowakei", "Slovakia", "Slovensko"],
        "IS": ["Island", "Iceland", "Ísland"],
        "RO": ["Rumänien", "Romania", "România"],
        "LV": ["Lettland", "Latvia", "Latvija"],
        "SI": ["Slowenien", "Slovenia", "Slovenija"]
    ]

    // Indicators that also occur inside places outside the covered country ("Island" in
    // "Long Island", "Ireland" in "Northern Ireland"), so they only count as a whole
    // comma-separated part of the subtitle. Everything else stays a substring match, which
    // German subtitles need ("10115 Berlin").
    private static let wholeComponentIndicators: Set<String> = ["Island", "Ireland"]

    // Countries the search currently accepts results from. Kept in sync with the countries
    // that have at least one enabled provider, so search availability always matches the
    // countries turned on in Settings.
    private var activeIndicators: [String] = SearchManager.indicators(for: nil)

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

    func updateEnabledCountries(_ countryIDs: Set<String>) {
        activeIndicators = SearchManager.indicators(for: countryIDs)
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
            let components = completion.subtitle
                .split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespaces) }
            return activeIndicators.contains { indicator in
                SearchManager.wholeComponentIndicators.contains(indicator)
                    ? components.contains(indicator)
                    : completion.subtitle.contains(indicator)
            }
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
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    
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
        }
        .environmentObject(droneSettings)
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
            updateWeatherIfNeeded()
        }
        // Weather follows the map centre, fetched only while the weather tab is open.
        .onChange(of: droneSettings.lastCameraLatitude) { _, _ in updateWeatherIfNeeded() }
        .onChange(of: droneSettings.lastCameraLongitude) { _, _ in updateWeatherIfNeeded() }
        .onChange(of: droneSettings.activeTab) { _, _ in updateWeatherIfNeeded() }
        .onChange(of: droneSettings.droneClass) { _, newValue in weather.droneClass = newValue }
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
                Task {
                    await providersStore.refreshAllStatuses(force: true)
                }
                // Silently keep downloaded offline datasets (NL, AT) up to date, at most
                // once a day per provider. Fully in the background; invisible to the user.
                providersStore.refreshDownloadableDatasetsInBackground()
                weather.refreshIfStale()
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

    private func updateWeatherIfNeeded() {
        guard droneSettings.activeTab == 1 else { return }
        weather.update(for: CLLocationCoordinate2D(
            latitude: droneSettings.lastCameraLatitude,
            longitude: droneSettings.lastCameraLongitude
        ))
    }
}

#Preview {
    MainTabView()
}
