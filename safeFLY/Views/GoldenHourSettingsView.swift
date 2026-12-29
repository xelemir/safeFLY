//
//  GoldenHourSettingsView.swift
//  safeFLY
//
//  Switches for the golden hour notification, and what the last check found.
//

import SwiftUI

struct GoldenHourSettingsGroup: View {
    @ObservedObject private var alerts = GoldenHourAlerts.shared
    @Environment(\.openURL) private var openURL

    private func t(_ key: String, _ comment: String = "") -> String { NSLocalizedString(key, comment: comment) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SheetGroupTitle(text: t("Golden hour", "Golden hour heading"))
            CardGroup {
                SettingsToggle(title: t("Notify in the morning", "Golden hour switch"), isOn: $alerts.mornings)
                SettingsToggle(title: t("Notify in the evening", "Golden hour switch"), isOn: $alerts.evenings)
                if alerts.isOn {
                    Menu {
                        Picker(t("Lead time", "Golden hour: how long before"), selection: $alerts.leadMinutes) {
                            ForEach(GoldenHourAlerts.leadOptions, id: \.self) { Text(lead($0)).tag($0) }
                        }
                    } label: {
                        SettingsRow(title: t("Lead time", "Golden hour: how long before"), detail: lead(alerts.leadMinutes)) {
                            RowSymbol(name: "clock")
                        } trailing: {
                            RowChevron(symbol: "chevron.up.chevron.down")
                        }
                    }
                    .buttonStyle(.plain)
                    status
                }
            }
            if alerts.isOn, alerts.isDenied {
                Button(t("Notifications are off. Open Settings", "Golden hour: permission was denied")) {
                    if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
                }
                .font(.dsLabel)
                .padding(.horizontal, 6)
            }
            SheetNote(text: t(
                "Only when clouds, rain and visibility promise nice light. Uses your last known position. iOS decides when the forecast is checked in the background.",
                "Golden hour section footer"
            ))
        }
        .onChange(of: [alerts.mornings, alerts.evenings]) { _, _ in Task { await alerts.settingsChanged() } }
        .onChange(of: alerts.leadMinutes) { _, _ in Task { await alerts.settingsChanged() } }
    }

    @ViewBuilder
    private var status: some View {
        if let next = alerts.next, next.end > .now, let checked = alerts.checkedAt {
            SettingsRow(
                title: "\(WeatherFormat.dayTimeTitle(next.start, in: .current)) – \(WeatherFormat.time(next.end, in: .current))",
                detail: "\(next.light.title) · " + String(format: t("As of %@", "Widget: time the forecast was loaded"), checked.formatted(date: .omitted, time: .shortened))
            ) {
                RowSymbol(name: next.light.isPromising ? "sun.horizon.fill" : "sun.horizon")
            } trailing: {
                EmptyView()
            }
        } else {
            SettingsRow(title: t("Not checked yet", "Golden hour: no result so far")) {
                RowSymbol(name: "sun.horizon")
            } trailing: {
                EmptyView()
            }
        }
    }

    private func lead(_ minutes: Int) -> String {
        Duration.seconds(minutes * 60).formatted(.units(allowed: [.minutes], width: .wide))
    }
}
