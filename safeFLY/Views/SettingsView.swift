//
//  SettingsView.swift
//  safeFLY
//
//  Created by Jan Grüttefien on 17.11.25.
//

import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var droneSettings: DroneSettings
    @EnvironmentObject var providersStore: ProvidersStore
    @EnvironmentObject private var offlineMapStore: OfflineMapStore
    @Environment(\.openURL) private var openURL
    @AppStorage("hasCompletedOnboarding") private var hasCompletedOnboarding = false
    /// Closed with its X: the support card never comes back.
    @AppStorage("support.cardClosed") private var supportCardClosed = false
    @State private var showsPassForScreenshot = false
    @State private var providerForScreenshot: String?

    var appVersion: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "Unknown"
        return "\(version)"
    }

    var versionText: String {
        String.localizedStringWithFormat(
            NSLocalizedString("App Version %@", comment: "App version label, e.g. \"App Version 1.4.0\""),
            appVersion
        )
    }

    var copyrightText: String {
        // Plain string, not a number, so the year is never grouped (e.g. "2.026" in de).
        let year = String(Calendar.current.component(.year, from: Date()))
        return String.localizedStringWithFormat(
            NSLocalizedString("© %@ Jan Grüttefien and safeFLY contributors", comment: "Copyright notice with current year"),
            year
        )
    }

    private var showsSupportCard: Bool {
        #if DEBUG
        // Screenshots show the card only when asked for.
        if ScreenshotMode.isActive { return ScreenshotMode.forcesSupportCard }
        #endif
        return !supportCardClosed
    }

    private func t(_ key: String, _ comment: String = "") -> String {
        NSLocalizedString(key, comment: comment)
    }

    // Its own tab, bottom right. Built like TimeSpent's settings: a display title instead of a
    // navigation title, the settings grouped on cards.
    var body: some View {
        NavigationStack {
            SheetPage(
                title: t("Settings"),
                detail: t("SETTINGS_SUBTITLE", "Second title line of the Settings sheet"),
                topPadding: 0
            ) {
                // First thing on the page: safeFLY is free and lives on donations.
                if showsSupportCard {
                    SupportCard {
                        withAnimation(.snappy) { supportCardClosed = true }
                    }
                    .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .top)))
                }
                droneGroup
                GoldenHourSettingsGroup()
                countriesGroup
                mapsGroup
                resourcesGroup
                footer
            }
            .navigationDestination(isPresented: $showsPassForScreenshot) { DronePassView() }
            .navigationDestination(item: $providerForScreenshot) { id in
                if let session = providersStore.providerSession(for: id) {
                    ProviderDetailView(providerSession: session)
                }
            }
            #if DEBUG
            .task {
                guard ScreenshotMode.opensPass || ScreenshotMode.providerPage != nil else { return }
                // Pushed once the tab has settled, the way a tap would.
                try? await Task.sleep(for: .seconds(1.0))
                if let id = ScreenshotMode.providerPage {
                    providerForScreenshot = id
                } else {
                    showsPassForScreenshot = true
                }
            }
            #endif
        }
    }

    // MARK: Groups

    private var droneGroup: some View {
        VStack(alignment: .leading, spacing: 10) {
            SheetGroupTitle(text: t("Drone Information"))
            CardGroup {
                DroneModelMenuRow()
                FlightHeightMenuRow()
                DroneClassMenuRow()

                // The e-ID is edited on the drone pass page, which shows it as a pass.
                NavigationLink {
                    DronePassView()
                } label: {
                    SettingsRow(
                        title: t("PASS_TITLE", "Drone pass page title"),
                        detail: droneSettings.operatorID.isEmpty
                            ? t("PASS_SETTINGS_SUBTITLE", "Settings row subtitle when no UAV e-ID is saved yet")
                            : droneSettings.operatorID,
                        detailColor: droneSettings.operatorID.isEmpty ? DS.Palette.muted : DS.Palette.secondaryInk,
                        detailFont: droneSettings.operatorID.isEmpty ? .dsLabel : .dsLabel.monospaced()
                    ) {
                        RowSymbol(name: "person.text.rectangle")
                    }
                }
                .buttonStyle(.plain)
            }
            SheetNote(text: t("The model sets the wind limits, the class the rules. The class is printed on your drone. The weather is rated with the wind at your flight height. Gusts are only forecast for 10 m and are often stronger higher up.", "Footer under the drone settings"))
        }
    }

    private var countriesGroup: some View {
        VStack(alignment: .leading, spacing: 10) {
            SheetGroupTitle(text: t("Countries", "Countries section title"))
            CardGroup {
                ForEach(ProviderCountries.all) { country in
                    NavigationLink {
                        CountrySettingsView(country: country)
                    } label: {
                        CountrySummaryRow(
                            country: country,
                            status: providersStore.countryStatus(for: country)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            SheetNote(text: t(
                "Pick a country to manage the providers that cover it. Enable the ones you need for where you plan to fly.",
                "Countries section footer"
            ))
        }
    }

    private var mapsGroup: some View {
        VStack(alignment: .leading, spacing: 10) {
            SheetGroupTitle(text: t("Maps", "Maps section title"))
            CardGroup {
                NavigationLink {
                    OfflineMapsSettingsView()
                } label: {
                    SettingsRow(
                        title: t("Offline Maps", "Offline maps navigation label"),
                        detail: offlineMapStore.totalStorageBytes > 0
                            ? ByteCountFormatter.string(fromByteCount: offlineMapStore.totalStorageBytes, countStyle: .file)
                            : nil
                    ) {
                        RowSymbol(name: "map")
                    }
                }
                .buttonStyle(.plain)
            }
            SheetNote(text: t("OFFLINE_MAPS_FOOTER", "Offline maps section footer"))
        }
    }

    private var resourcesGroup: some View {
        VStack(alignment: .leading, spacing: 10) {
            SheetGroupTitle(text: t("Resources"))
            CardGroup {
                // Stays when the card above is closed, so donating is always one tap away.
                linkRow(t("Support the Developer"), symbol: "cup.and.saucer", url: SupportLink.url.absoluteString)
                linkRow(t("App Webpage & Status"), symbol: "globe", url: "https://gruettecloud.com/safeFLY")
                linkRow(t("Contact & Feedback"), symbol: "envelope", url: "mailto:info@gruettecloud.com")
                linkRow("GitHub", symbol: "chevron.left.forwardslash.chevron.right", url: "https://github.com/xelemir/safeFLY")
                Button {
                    droneSettings.activeTab = 0
                    hasCompletedOnboarding = false
                } label: {
                    SettingsRow(title: t("Play App Introduction Again")) {
                        RowSymbol(name: "play")
                    }
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func linkRow(_ title: String, symbol: String, url: String) -> some View {
        Link(destination: URL(string: url)!) {
            SettingsRow(title: title) {
                RowSymbol(name: symbol)
            } trailing: {
                RowChevron(symbol: "arrow.up.right")
            }
        }
        .buttonStyle(.plain)
    }

    private var footer: some View {
        Button {
            openURL(URL(string: "https://jan.gruettefien.com")!)
        } label: {
            VStack(spacing: 4) {
                Text(copyrightText)
                Text(versionText)
                    .foregroundStyle(DS.Palette.muted)
            }
            .font(.dsCaption)
            .foregroundStyle(DS.Palette.secondaryInk)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.top, 12)
        }
        .buttonStyle(.plain)
    }
}

#Preview {
    SettingsView()
        .environmentObject(DroneSettings())
        .environmentObject(ProvidersStore(registrations: BuiltInProviders.all))
        .environmentObject(OfflineMapStore())
}
