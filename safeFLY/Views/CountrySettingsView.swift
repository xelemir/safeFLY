//
//  CountrySettingsView.swift
//  safeFLY
//
//  The per-country provider submenu reached from Settings, plus the summary row that
//  represents a country in the main settings list.
//

import SwiftUI

struct CountrySettingsView: View {
    @EnvironmentObject private var providersStore: ProvidersStore
    let country: ProviderCountry

    private var sessions: [ProviderSession] {
        country.providerIDs.compactMap { providersStore.providerSession(for: $0) }
    }

    var body: some View {
        SheetPage(title: country.localizedPageTitle, detail: NSLocalizedString("COUNTRY_PAGE_SUBTITLE", comment: "Second title line of a country page: the zone data sources listed on it")) {
            CardGroup {
                ForEach(sessions) { session in
                    NavigationLink {
                        ProviderDetailView(providerSession: session)
                    } label: {
                        ProviderSummaryRow(
                            providerSession: session,
                            isEnabled: providersStore.isProviderEnabled(session.provider.id)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            SheetNote(text: NSLocalizedString(
                "Enable provider explanatory text",
                comment: "Country submenu footer explaining that providers can overlap or add data"
            ))
        }
    }
}

// One row in the settings list, standing in for a whole country: its flag in the icon circle,
// the providers' rolled-up status as the detail line and a status dot before the chevron.
struct CountrySummaryRow: View {
    let country: ProviderCountry
    let status: CountryProviderStatus

    var body: some View {
        SettingsRow(title: country.localizedName, detail: caption) {
            Text(country.flag)
                .font(.system(size: 20))
        } trailing: {
            StatusDotChevron(color: dotColor)
        }
    }

    private var caption: String {
        switch status {
        case .rollup(let providerStatus):
            return providerStatus.displayTitle
        case .off:
            return NSLocalizedString("Off", comment: "Country has no enabled providers")
        }
    }

    private var dotColor: Color {
        switch status {
        case .rollup(let providerStatus):
            return providerStatus.color
        case .off:
            return DS.Palette.muted
        }
    }
}

/// A small status dot in front of the row's chevron.
struct StatusDotChevron: View {
    let color: Color

    var body: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(color)
                .frame(width: 8, height: 8)
            RowChevron()
        }
    }
}

#Preview {
    NavigationStack {
        CountrySettingsView(country: ProviderCountries.all[0])
            .environmentObject(ProvidersStore(registrations: BuiltInProviders.all))
    }
}
