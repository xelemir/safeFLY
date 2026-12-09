//
//  VerdictStyle.swift
//  safeFLY
//
//  Shared look of the two "can I fly here?" screens, the weather tab and the zone sheet:
//  a verdict-coloured wash behind the top, white cards on the grouped background, and
//  plain section headers.
//

import SwiftUI

extension View {
    /// The card surface used on both screens.
    func cardBackground() -> some View {
        background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}

/// A wash of the verdict colour behind the top of a screen: the state reads from across the
/// room before any text does. Attach as a top-aligned background of the scrolling content so
/// it scrolls away with the header.
struct VerdictWash: View {
    let color: Color
    var height: CGFloat = 760
    var offset: CGFloat = -300

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        LinearGradient(
            colors: [color.opacity(colorScheme == .dark ? 0.34 : 0.24), color.opacity(0)],
            startPoint: .top,
            endPoint: .bottom
        )
        .frame(height: height)
        .offset(y: offset)
        .allowsHitTesting(false)
        .animation(.easeOut(duration: 0.5), value: color)
    }
}

/// Section title with an optional trailing note, as on the weather tab.
struct VerdictSection<Content: View>: View {
    let title: String
    var trailing: String? = nil
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(.title3.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                if let trailing {
                    Text(trailing)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .contentTransition(.numericText())
                }
            }
            .padding(.horizontal, 4)

            content
        }
    }
}

/// The verdict headline with its badge. One line when it fits; otherwise it wraps to two
/// lines at the same size ("Unter Auflagen erlaubt", "Keine Einschränkungen") and the
/// badge centres on both lines instead of hanging off the first.
struct VerdictTitle<Icon: View>: View {
    let text: String
    var style: Font.TextStyle = .title2
    @ViewBuilder let icon: Icon

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            icon
            Text(text)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.system(style, design: .rounded, weight: .bold))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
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
