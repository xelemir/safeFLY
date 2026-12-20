//
//  DesignSystem.swift
//  safeFLY
//
//  The one place the app's look is defined. The zone sheet, the weather tab, search and
//  onboarding all build from these tokens and parts instead of picking sizes and colours
//  on the spot.
//
//  Type: SF Pro only, never the rounded design. Seven text styles, every one tied to Dynamic
//  Type (see `Font` below). Text is either primary or secondary; nothing in between.
//
//  Colour means one thing each:
//  - green, orange, red: the flight verdict (allowed, with conditions, not allowed) and the
//    matching data status. Red also marks destructive actions. A zone's icon takes the colour
//    of its own verdict, not of its category.
//  - the accent colour: controls only (switches, the selected tab). Links and tappable rows
//    keep the colour of the text around them.
//  - everything else is primary or secondary. An icon that only labels something is secondary.
//
//  No coloured washes behind screens: the verdict shows in the badge, the title and the zone
//  icons, on TimeSpent's plain canvas.
//
//  Titles are two-tone: the verdict in primary, then one secondary line that adds context
//  ("Good to fly / Until 6:00 PM", "Allowed with conditions / 2 geozones here").
//

import SwiftUI

// MARK: - Tokens

enum DS {
    enum Space {
        /// Screen and sheet side inset.
        static let gutter: CGFloat = 20
        /// Between the sections of a screen.
        static let section: CGFloat = 32
        /// Between cards in a section, and from a section title to its content.
        static let stack: CGFloat = 12
        /// Inside a card.
        static let card: CGFloat = 22
        /// Sheets: the first element sits this far below the sheet's top edge.
        static let sheetTop: CGFloat = 28
    }

    enum Radius {
        /// Every card (continuous corners).
        static let card: CGFloat = 28
        /// Every sheet.
        static let sheet: CGFloat = 36
        /// Small tiles in a grid.
        static let tile: CGFloat = 18
        /// Icon tiles.
        static let icon: CGFloat = 12
    }

    /// TimeSpent's warm neutrals, with dark counterparts of the same warmth (TimeSpent itself is
    /// light only).
    enum Palette {
        /// Screen and sheet background.
        static let canvas = dynamic(light: 0xECEBE8, dark: 0x0F0F0E)
        /// Card surface.
        static let card = dynamic(light: 0xF8F8F6, dark: 0x1F1F1D)
        /// Primary text.
        static let ink = dynamic(light: 0x070D07, dark: 0xF4F3F0)
        /// Supporting text: details, notes, captions. 5.7:1 on canvas in light mode.
        static let secondaryInk = dynamic(light: 0x5E5B57, dark: 0xA8A49E)
        /// The second line of a display title, chevrons, idle icons. Not for text that has to be
        /// read on its own.
        static let muted = dynamic(light: 0x8A8681, dark: 0x7D7973)
        /// Icon circles and fills inside a card: one step back from the card.
        static let fill = dynamic(light: 0xECEBE8, dark: 0x2C2C29)

        private static func dynamic(light: UInt32, dark: UInt32) -> Color {
            Color(UIColor { traits in
                UIColor(hex: traits.userInterfaceStyle == .dark ? dark : light)
            })
        }
    }

    /// The flight verdict colours. The only place green, orange and red come from.
    enum Verdict {
        static let good = Color.green
        static let caution = Color.orange
        static let stop = Color.red
    }
}

extension Font {
    /// Section headings ("Next 24 hours", "Geozones found").
    static var dsSection: Font { .title3.weight(.semibold) }
    /// Headline numbers: wind, gusts, today's tiles.
    static var dsFigure: Font { .title2.weight(.semibold) }
    /// The title of a card or a list row.
    static var dsCardTitle: Font { .headline }
    /// Running text: verdict explanations, zone rules.
    static var dsBody: Font { .callout }
    /// Subtitles, row labels and, in semibold, small values.
    static var dsLabel: Font { .subheadline }
    /// Meta lines, facts, legends and notes.
    static var dsCaption: Font { .footnote }
}

extension UIColor {
    convenience init(hex: UInt32) {
        self.init(
            red: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }
}

extension FlightAssessmentOutcome {
    /// The verdict colour of a single zone, used for its icon.
    var color: Color {
        switch self {
        case .allowed: return DS.Verdict.good
        case .conditional: return DS.Verdict.caution
        case .prohibited: return DS.Verdict.stop
        }
    }
}

// MARK: - Surfaces

extension View {
    /// The card surface used on every screen.
    func dsCard(cornerRadius: CGFloat = DS.Radius.card) -> some View {
        modifier(CardBackground(cornerRadius: cornerRadius))
    }
}

/// TimeSpent's card: a solid surface one step lighter than the canvas.
private struct CardBackground: ViewModifier {
    let cornerRadius: CGFloat

    func body(content: Content) -> some View {
        content.background(
            DS.Palette.card,
            in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        )
    }
}

// MARK: - Titles

/// TimeSpent's stacked display title: the main line in ink, then one muted line that adds
/// context ("Good to fly / Until 6:00 PM", "Settings / Your drone, your data"). The lines are
/// pulled together so they read as one statement. Long lines wrap to two and then shrink a
/// little rather than running on.
struct DisplayTitle: View {
    let title: String
    var detail: String? = nil
    /// 34 on verdict screens, 36 at the top of a sheet page (as in TimeSpent).
    var size: CGFloat = 34

    @ScaledMetric(relativeTo: .largeTitle) private var scale: CGFloat = 1

    var body: some View {
        let size = size * scale
        VStack(alignment: .leading, spacing: -size * 0.1) {
            Text(title)
                .foregroundStyle(DS.Palette.ink)
            if let detail {
                Text(detail)
                    .foregroundStyle(DS.Palette.muted)
                    .contentTransition(.numericText())
            }
        }
        .font(.system(size: size, weight: .bold))
        .tracking(-size * 0.035)
        .lineSpacing(-size * 0.08)
        .lineLimit(2)
        .minimumScaleFactor(0.75)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// The verdict glyph: a white mark on a filled badge of the verdict colour. Glyphs without a
/// filled form (connection errors and the like) are tinted instead.
struct VerdictBadge: View {
    let symbol: String
    let color: Color
    var filled: Bool = true

    var body: some View {
        Group {
            if filled {
                Image(systemName: symbol)
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, color)
            } else {
                Image(systemName: symbol)
                    .foregroundStyle(color)
            }
        }
        .font(.title3.weight(.semibold))
        .accessibilityHidden(true)
    }
}

/// The top of a verdict screen. One line of context with the badge (where, and a trailing
/// accessory such as the temperature), the two-tone title, then an optional explanation.
struct VerdictHeader<Context: View, Trailing: View>: View {
    let badge: VerdictBadge
    let title: String
    var detail: String? = nil
    var message: String? = nil
    @ViewBuilder let context: Context
    @ViewBuilder let trailing: Trailing

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 8) {
                badge
                context
                    .font(.dsLabel.weight(.medium))
                    .foregroundStyle(DS.Palette.secondaryInk)
                    .lineLimit(1)
                Spacer(minLength: 12)
                trailing
            }

            DisplayTitle(title: title, detail: detail)

            if let message {
                Text(message)
                    .font(.dsBody)
                    .foregroundStyle(DS.Palette.secondaryInk)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .contentTransition(.opacity)
    }
}

/// A section: its title with an optional trailing note, then the content.
struct DSSection<Content: View>: View {
    let title: String
    var trailing: String? = nil
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.stack) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(.dsSection)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                if let trailing {
                    Text(trailing)
                        .font(.dsLabel)
                        .foregroundStyle(DS.Palette.secondaryInk)
                        .contentTransition(.numericText())
                }
            }
            .padding(.horizontal, 4)

            content
        }
    }
}

// MARK: - Small parts

/// A symbol on a soft square of its colour: the leading mark of a card or a list row.
struct IconTile: View {
    let symbol: String
    var tint: Color = .secondary
    var size: CGFloat = 40

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.42, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: size, height: size)
            .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: DS.Radius.icon, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// Fine print with a leading symbol: notes under a list, footnotes in a card.
struct InfoNote: View {
    let text: String
    var symbol: String = "info.circle"

    var body: some View {
        Label {
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: symbol)
        }
        .font(.dsCaption)
        .foregroundStyle(DS.Palette.secondaryInk)
    }
}

/// A grey placeholder bar for loading skeletons. Without a width it fills the row.
struct SkeletonBlock: View {
    var width: CGFloat? = nil
    var height: CGFloat
    var cornerRadius: CGFloat = 6

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(Color(.tertiarySystemFill))
            .frame(width: width, height: height)
            .frame(maxWidth: width == nil ? .infinity : nil, alignment: .leading)
    }
}

extension View {
    /// The slow breathing of a loading skeleton. Still with Reduce Motion.
    func skeletonPulse() -> some View { modifier(SkeletonPulse()) }
}

private struct SkeletonPulse: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dimmed = false

    func body(content: Content) -> some View {
        content
            .opacity(dimmed ? 0.55 : 1)
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                    dimmed = true
                }
            }
    }
}

// MARK: - Haptics

/// One-off taps for actions with no state to hang `.sensoryFeedback` on: toolbar buttons,
/// copying, closing a card. State changes (a verdict arriving, a download finishing) use
/// `.sensoryFeedback` on the view instead.
enum Haptics {
    static func tap() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    static func impact() { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
    static func selection() { UISelectionFeedbackGenerator().selectionChanged() }
    static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    static func error() { UINotificationFeedbackGenerator().notificationOccurred(.error) }
}

// MARK: - Sheets

extension View {
    /// Every sheet looks the same, as in TimeSpent: no grabber (a swipe down closes it), the
    /// same corners, the canvas behind it.
    func dsSheetStyle() -> some View {
        presentationDragIndicator(.hidden)
            .presentationCornerRadius(DS.Radius.sheet)
            .presentationBackground(DS.Palette.canvas)
    }
}

/// A page of a sheet: a scrolling column on the canvas with the sheet insets, led by a
/// display title. Used for Settings and the pages it opens. Inside a navigation stack the bar
/// shows only the back button (labelled with the previous page's title); the title itself
/// lives in the page.
struct SheetPage<Content: View>: View {
    let title: String
    var detail: String? = nil
    /// Space above the title. The first page of a tab sits under an empty bar (kept rather
    /// than hidden: hiding it here and showing it on pushed pages makes UIKit lay those out
    /// too high at first), so it needs less than a sheet's top.
    var topPadding: CGFloat = DS.Space.sheetTop
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                DisplayTitle(title: title, detail: detail, size: 36)
                    .padding(.bottom, 4)
                content
            }
            .padding(.horizontal, DS.Space.gutter)
            .padding(.top, topPadding)
            .padding(.bottom, 32)
            .frame(maxWidth: 680, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(DS.Palette.canvas.ignoresSafeArea())
        // The title names the page in the next page's back button; the bar itself stays empty
        // because the display title above already says it.
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Color.clear.frame(width: 1, height: 1).accessibilityHidden(true)
            }
        }
        .tint(DS.Palette.ink)
    }
}

/// A group of rows on one card, separated by hairlines that start after the icon.
struct CardGroup<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Group(subviews: content) { rows in
                ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                    row
                    if index < rows.count - 1 {
                        Divider().padding(.leading, 6)
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dsCard()
    }
}

/// TimeSpent's settings row: a round icon, a title with a detail line, a trailing accessory
/// (a chevron by default). The icon can be any small view, e.g. a flag.
struct SettingsRow<Icon: View, Trailing: View>: View {
    let title: String
    var detail: String? = nil
    var detailColor: Color = DS.Palette.secondaryInk
    var detailFont: Font = .dsLabel
    /// A tighter row for long lists of items: smaller icon, one line each for title and detail.
    var compact = false
    @ViewBuilder let icon: Icon
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(spacing: compact ? 12 : 14) {
            icon
                .frame(width: compact ? 32 : 38, height: compact ? 32 : 38)
                .background(DS.Palette.fill, in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(compact ? .callout.weight(.medium) : .body.weight(.medium))
                    .foregroundStyle(DS.Palette.ink)
                    .lineLimit(compact ? 1 : nil)
                if let detail {
                    Text(detail)
                        .font(compact ? .dsCaption : detailFont)
                        .foregroundStyle(detailColor)
                        .lineLimit(compact ? 1 : 2)
                }
            }
            Spacer(minLength: 8)
            trailing
        }
        .padding(.horizontal, 6)
        .padding(.vertical, compact ? 7 : 10)
        .contentShape(Rectangle())
    }
}

extension SettingsRow where Trailing == RowChevron {
    init(title: String, detail: String? = nil, detailColor: Color = DS.Palette.secondaryInk, detailFont: Font = .dsLabel, @ViewBuilder icon: () -> Icon) {
        self.init(title: title, detail: detail, detailColor: detailColor, detailFont: detailFont, icon: icon) { RowChevron() }
    }
}

/// The symbol in a settings row's icon circle.
struct RowSymbol: View {
    let name: String
    var color: Color = DS.Palette.ink
    /// `name` is a template image in the asset catalog rather than an SF Symbol.
    var isAsset = false

    var body: some View {
        if isAsset {
            Image(name)
                .renderingMode(.template)
                .resizable()
                .scaledToFit()
                .frame(width: 26, height: 26)
                .foregroundStyle(color)
        } else {
            Image(systemName: name)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(color)
        }
    }
}

struct RowChevron: View {
    var symbol: String = "chevron.right"

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(DS.Palette.muted)
    }
}

/// A toggle with a bold title and a muted explanation, as in TimeSpent's privacy sheet.
struct SettingsToggle: View {
    let title: String
    var detail: String? = nil
    /// A status dot in front of the detail, e.g. for a dataset that is down.
    var detailDot: Color? = nil
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.body)
                    .foregroundStyle(DS.Palette.ink)
                if let detail {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        if let detailDot {
                            Circle()
                                .fill(detailDot)
                                .frame(width: 8, height: 8)
                                .accessibilityHidden(true)
                        }
                        Text(detail)
                            .font(.dsLabel)
                            .foregroundStyle(DS.Palette.secondaryInk)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .tint(.accentColor)
        .padding(.horizontal, 6)
        .padding(.vertical, 12)
    }
}

/// A plain value row inside a card: label left, value right.
struct ValueRow: View {
    let title: String
    let value: String

    var body: some View {
        HStack {
            Text(title)
                .font(.body.weight(.medium))
                .foregroundStyle(DS.Palette.ink)
            Spacer()
            Text(value)
                .font(.body)
                .monospacedDigit()
                .foregroundStyle(DS.Palette.secondaryInk)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 14)
    }
}

/// Text under a card: what a group does, in the secondary ink.
struct SheetNote: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.dsLabel)
            .foregroundStyle(DS.Palette.secondaryInk)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 6)
    }
}

/// A small heading above a card group inside a sheet page.
struct SheetGroupTitle: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.dsSection)
            .foregroundStyle(DS.Palette.ink)
            .padding(.horizontal, 6)
            .padding(.top, 8)
            .accessibilityAddTraits(.isHeader)
    }
}

/// TimeSpent's pill button: full width, 56 pt, ink by default.
struct PillButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    var background: Color = DS.Palette.ink
    var foreground: Color = DS.Palette.canvas

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .foregroundStyle(isEnabled ? foreground : DS.Palette.secondaryInk)
            .frame(maxWidth: .infinity, minHeight: 56)
            .padding(.horizontal, 20)
            .background(isEnabled ? background : DS.Palette.fill, in: Capsule())
            .opacity(configuration.isPressed ? 0.8 : 1)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == PillButtonStyle {
    static var pill: PillButtonStyle { PillButtonStyle() }
    static func pill(_ background: Color, _ foreground: Color) -> PillButtonStyle {
        PillButtonStyle(background: background, foreground: foreground)
    }
}
