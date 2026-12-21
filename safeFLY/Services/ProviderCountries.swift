//
//  ProviderCountries.swift
//  safeFLY
//
//  Groups providers by the country a user actually flies in. Settings shows this list of
//  countries first; each country drills into the providers responsible for it. A provider may
//  belong to several countries (the EU nature-reserve layer backfills Austria, Belgium,
//  Luxembourg, the Netherlands and Sweden), so `providerIDs` is intentionally not a partition
//  of the provider set.
//

import Foundation

struct ProviderCountry: Identifiable, Sendable {
    let id: String            // Stable ISO-3166 alpha-2 key; also the settings navigation id.
    let flag: String          // Emoji flag, shown in the country row.
    let nameKey: String       // Localization key for the country's display name.
    let providerIDs: [String] // Providers responsible for this country, in display order.
    // Title of the country's own page when it covers more than the country itself (the Swiss
    // FOCA data includes Liechtenstein). The settings row keeps the short name and single flag.
    var pageTitleKey: String? = nil

    var localizedName: String {
        NSLocalizedString(nameKey, comment: "Country name in provider settings")
    }

    var localizedPageTitle: String {
        pageTitleKey.map { NSLocalizedString($0, comment: "Country page title naming every territory it covers") }
            ?? localizedName
    }
}

enum ProviderCountries {
    // Germany leads as the free anchor; the rest follow alphabetically by English name. The EU
    // nature-reserve layer is registered as a separate instance per country (one id each), so
    // enabling it in one country does not switch it on in the others.
    static let all: [ProviderCountry] = [
        ProviderCountry(id: "DE", flag: "🇩🇪", nameKey: "country.germany",
                        providerIDs: [DIPULProvider.providerID, DIPULOfflineProvider.providerID]),
        ProviderCountry(id: "AT", flag: "🇦🇹", nameKey: "country.austria",
                        providerIDs: [AustriaProvider.providerID, ProtectedAreasProvider.austriaID]),
        ProviderCountry(id: "BE", flag: "🇧🇪", nameKey: "country.belgium",
                        providerIDs: [BelgiumProvider.providerID, ProtectedAreasProvider.belgiumID]),
        ProviderCountry(id: "BG", flag: "🇧🇬", nameKey: "country.bulgaria",
                        providerIDs: [BulgariaProvider.providerID, ProtectedAreasProvider.bulgariaID]),
        ProviderCountry(id: "CY", flag: "🇨🇾", nameKey: "country.cyprus",
                        providerIDs: [CyprusProvider.providerID, ProtectedAreasProvider.cyprusID]),
        ProviderCountry(id: "CZ", flag: "🇨🇿", nameKey: "country.czech",
                        providerIDs: [CzechProvider.providerID]),
        ProviderCountry(id: "DK", flag: "🇩🇰", nameKey: "country.denmark",
                        providerIDs: [DenmarkProvider.providerID]),
        ProviderCountry(id: "EE", flag: "🇪🇪", nameKey: "country.estonia",
                        providerIDs: [EstoniaProvider.providerID]),
        ProviderCountry(id: "FI", flag: "🇫🇮", nameKey: "country.finland",
                        providerIDs: [FinlandProvider.providerID]),
        ProviderCountry(id: "FR", flag: "🇫🇷", nameKey: "country.france",
                        providerIDs: [FranceProvider.providerID]),
        ProviderCountry(id: "IS", flag: "🇮🇸", nameKey: "country.iceland",
                        providerIDs: [IcelandProvider.providerID]),
        ProviderCountry(id: "IE", flag: "🇮🇪", nameKey: "country.ireland",
                        providerIDs: [IrelandProvider.providerID, ProtectedAreasProvider.irelandID]),
        ProviderCountry(id: "LV", flag: "🇱🇻", nameKey: "country.latvia",
                        providerIDs: [LatviaProvider.providerID, ProtectedAreasProvider.latviaID]),
        ProviderCountry(id: "LU", flag: "🇱🇺", nameKey: "country.luxembourg",
                        providerIDs: [LuxembourgProvider.providerID]),
        ProviderCountry(id: "NL", flag: "🇳🇱", nameKey: "country.netherlands",
                        providerIDs: [NetherlandsProvider.providerID, ProtectedAreasProvider.netherlandsID]),
        // Norway carries its own nature reserves (dronesoner.no), so it does not use the EU
        // protected-areas backfill layer.
        ProviderCountry(id: "NO", flag: "🇳🇴", nameKey: "country.norway",
                        providerIDs: [NorwayProvider.providerID]),
        ProviderCountry(id: "RO", flag: "🇷🇴", nameKey: "country.romania",
                        providerIDs: [RomaniaProvider.providerID, ProtectedAreasProvider.romaniaID]),
        ProviderCountry(id: "SK", flag: "🇸🇰", nameKey: "country.slovakia",
                        providerIDs: [SlovakiaProvider.providerID, ProtectedAreasProvider.slovakiaID]),
        ProviderCountry(id: "SI", flag: "🇸🇮", nameKey: "country.slovenia",
                        providerIDs: [SloveniaProvider.providerID]),
        ProviderCountry(id: "ES", flag: "🇪🇸", nameKey: "country.spain",
                        providerIDs: [SpainProvider.providerID, ProtectedAreasProvider.spainID]),
        ProviderCountry(id: "SE", flag: "🇸🇪", nameKey: "country.sweden",
                        providerIDs: [SwedenProvider.providerID, ProtectedAreasProvider.swedenID]),
        // FOCA's drone map covers Liechtenstein too (Swiss aviation law applies there under the
        // customs treaty), so the page says so; the row stays "Switzerland" with one flag.
        ProviderCountry(id: "CH", flag: "🇨🇭", nameKey: "country.switzerland",
                        providerIDs: [SwitzerlandProvider.providerID],
                        pageTitleKey: "country.switzerland.page")
    ]
}

// Aggregate state shown on a country's row in the main settings list, condensing that
// country's individual provider statuses into one line.
enum CountryProviderStatus: Equatable {
    // At least one provider is on; the worst status among the enabled providers.
    // "All green" surfaces as `.rollup(.available)`.
    case rollup(ProviderAvailabilityStatus)
    // Providers exist but none are enabled.
    case off
}

extension ProviderAvailabilityStatus {
    // Ordering for the country roll-up: the worst (highest) status wins, so a single failing
    // provider pulls the whole country off "Available".
    var severity: Int {
        switch self {
        case .available:        return 0
        case .unknown:          return 1
        case .degraded:         return 2
        case .downloadRequired: return 3
        case .unavailable:      return 4
        }
    }
}
