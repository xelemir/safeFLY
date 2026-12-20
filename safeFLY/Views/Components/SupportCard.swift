//
//  SupportCard.swift
//  safeFLY
//
//  safeFLY is free and runs on donations. The ask sits at the top of Settings until the pilot
//  closes it with the X; after that it is gone for good, and the plain "Support the Developer"
//  link under Resources remains.
//

import SwiftUI

enum SupportLink {
    static let url = URL(string: "https://buymeacoffee.com/jan04")!
}

/// The ask: a card like the zone cards, with one clear button in the app's purple. `onClose`
/// adds the X in the corner.
struct SupportCard: View {
    var onClose: (() -> Void)? = nil

    @Environment(\.openURL) private var openURL

    private func t(_ key: String, _ comment: String) -> String {
        NSLocalizedString(key, comment: comment)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 14) {
                IconTile(symbol: "heart.fill", tint: .accentColor)
                Text(t("SUPPORT_CARD_TITLE", "Support card title: the app is free"))
                    .font(.dsCardTitle)
                    .foregroundStyle(DS.Palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if let onClose {
                    Button {
                        Haptics.tap()
                        onClose()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(DS.Palette.secondaryInk)
                            .frame(width: 30, height: 30)
                            .background(DS.Palette.fill, in: Circle())
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    // Pulled into the card's corner padding so the X sits near the edge.
                    .padding(.trailing, -8)
                    .accessibilityLabel(t("SUPPORT_CARD_CLOSE", "Accessibility label of the X that closes the support card for good"))
                }
            }

            Text(t("SUPPORT_CARD_TEXT", "Support card text: why a donation helps"))
                .font(.dsBody)
                .foregroundStyle(DS.Palette.ink)
                .fixedSize(horizontal: false, vertical: true)

            Button {
                Haptics.tap()
                openURL(SupportLink.url)
            } label: {
                Label(t("SUPPORT_CARD_BUTTON", "Support card button that opens the donation page"), systemImage: "arrow.up.right")
                    .lineLimit(1)
            }
            // Opens the donation page in Safari; nothing in the app depends on it.
            // The app's purple, with the canvas colour on it: readable in light and dark.
            .buttonStyle(.pill(.accentColor, DS.Palette.canvas))
            .padding(.top, 2)
        }
        .padding(DS.Space.card)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dsCard()
    }
}

#Preview {
    VStack(spacing: 20) {
        SupportCard(onClose: {})
    }
    .padding()
    .background(DS.Palette.canvas)
}
