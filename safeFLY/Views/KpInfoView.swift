//
//  KpInfoView.swift
//  safeFLY
//
//  The short explanation behind the info button next to the Kp index on the weather screen:
//  what it measures, how to read the scale, what it means for a flight.
//

import SwiftUI

struct KpInfoView: View {
    var body: some View {
        SheetPage(
            title: NSLocalizedString("TILE_KP", comment: "Kp index (geomagnetic activity) title"),
            detail: NSLocalizedString("KP_INFO_SUBTITLE", comment: "Second title line of the Kp index explanation")
        ) {
            VStack(alignment: .leading, spacing: 20) {
                row("sun.max.fill", NSLocalizedString("KP_INFO_WHAT", comment: "Kp explanation: what the index measures"))
                row("gauge.with.needle.fill", NSLocalizedString("KP_INFO_SCALE", comment: "Kp explanation: how to read the 0 to 9 scale"))
                row("location.fill", NSLocalizedString("KP_INFO_FLIGHT", comment: "Kp explanation: what a storm means for a drone flight"))
            }

            Text(NSLocalizedString("KP_INFO_SOURCE", comment: "Kp explanation: data source, and from which value the flight verdict turns to caution"))
                .font(.dsLabel)
                .foregroundStyle(DS.Palette.secondaryInk)
                .fixedSize(horizontal: false, vertical: true)
        }
        .presentationDetents([.medium, .large])
        .dsSheetStyle()
    }

    private func row(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: symbol)
                .foregroundStyle(DS.Palette.secondaryInk)
                .frame(width: 24)
                .accessibilityHidden(true)
            Text(text)
                .font(.dsBody)
                .foregroundStyle(DS.Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

#Preview {
    KpInfoView()
}
