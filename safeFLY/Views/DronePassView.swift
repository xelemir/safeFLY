//
//  DronePassView.swift
//  safeFLY
//
//  The saved UAV e-ID as a small holographic pass. Purely decorative: it shows what the pilot
//  typed in, and says so, so it is never mistaken for an official document.
//

import CoreMotion
import SwiftUI

// MARK: - Page

/// Pushed from Settings. The pass on top, the fields that fill it below.
struct DronePassView: View {
    @EnvironmentObject private var droneSettings: DroneSettings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    private func t(_ key: String, _ comment: String = "") -> String {
        NSLocalizedString(key, comment: comment)
    }

    var body: some View {
        SheetPage(title: t("PASS_TITLE", "Title of the drone pass page"), detail: t("UAV e-ID")) {
            DronePassCard(
                operatorID: droneSettings.operatorID,
                droneClass: droneSettings.droneClass,
                reveal: shown
            )
            .modifier(PassRevealModifier(progress: shown || reduceMotion ? 1 : 0))
            .opacity(shown ? 1 : 0)
            .padding(.top, 4)

            Text(t("PASS_TILT_HINT", "Hint under the drone pass"))
                .font(.dsCaption)
                .foregroundStyle(DS.Palette.muted)
                .frame(maxWidth: .infinity)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 10) {
                CardGroup {
                    DroneClassMenuRow()
                    OperatorIDFieldRow()
                }
                SheetNote(text: t("EID_PRIVACY_NOTE", "Note under the e-ID field: it stays on this iPhone"))
                SheetNote(text: t("PASS_NOTE", "Footnote: the drone pass is not an official document"))
            }
            .padding(.top, 8)
        }
        .onAppear {
            guard !shown else { return }
            // After the push has settled, so the flip is not lost in the slide.
            withAnimation(reduceMotion ? .easeOut(duration: 0.2) : .spring(response: 0.75, dampingFraction: 0.78).delay(0.2)) {
                shown = true
            }
        }
    }
}

// MARK: - Rows

/// The drone class as a menu row, shared by Settings and the pass page.
struct DroneModelMenuRow: View {
    @EnvironmentObject private var droneSettings: DroneSettings

    private var otherModel: String { NSLocalizedString("Other model", comment: "Drone model not in the list") }

    var body: some View {
        Menu {
            Picker(NSLocalizedString("Drone model", comment: "Drone model picker"), selection: $droneSettings.droneModel) {
                Text(otherModel).tag(DroneModel?.none)
                ForEach(DroneModel.allCases, id: \.self) { model in
                    Text(verbatim: model.name).tag(DroneModel?.some(model))
                }
            }
        } label: {
            SettingsRow(
                title: NSLocalizedString("Drone model", comment: "Drone model picker"),
                detail: droneSettings.droneModel?.name ?? otherModel
            ) {
                RowSymbol(name: "wind")
            } trailing: {
                RowChevron(symbol: "chevron.up.chevron.down")
            }
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.selection, trigger: droneSettings.droneModel)
    }
}

struct FlightHeightMenuRow: View {
    @EnvironmentObject private var droneSettings: DroneSettings

    var body: some View {
        Menu {
            Picker(NSLocalizedString("Flight height", comment: "Height the wind is rated at"), selection: $droneSettings.flightHeight) {
                ForEach(DroneSettings.flightHeights, id: \.self) { Text(verbatim: "\($0) m").tag($0) }
            }
        } label: {
            SettingsRow(
                title: NSLocalizedString("Flight height", comment: "Height the wind is rated at"),
                detail: "\(droneSettings.flightHeight) m"
            ) {
                RowSymbol(name: "arrow.up.and.down")
            } trailing: {
                RowChevron(symbol: "chevron.up.chevron.down")
            }
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.selection, trigger: droneSettings.flightHeight)
    }
}

struct DroneClassMenuRow: View {
    @EnvironmentObject private var droneSettings: DroneSettings

    var body: some View {
        Menu {
            Picker(NSLocalizedString("Drone Class", comment: ""), selection: $droneSettings.droneClass) {
                ForEach(DroneClass.allCases, id: \.self) { droneClass in
                    Text(droneClass.description).tag(droneClass)
                }
            }
        } label: {
            SettingsRow(
                title: NSLocalizedString("Drone Class", comment: ""),
                detail: droneSettings.droneClass.description
            ) {
                RowSymbol(name: "DroneIcon", isAsset: true)
            } trailing: {
                RowChevron(symbol: "chevron.up.chevron.down")
            }
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.selection, trigger: droneSettings.droneClass)
    }
}

/// The editable UAV e-ID.
private struct OperatorIDFieldRow: View {
    @EnvironmentObject private var droneSettings: DroneSettings

    var body: some View {
        HStack(spacing: 14) {
            RowSymbol(name: "person.text.rectangle")
                .frame(width: 38, height: 38)
                .background(DS.Palette.fill, in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text("UAV e-ID")
                    .font(.body.weight(.medium))
                    .foregroundStyle(DS.Palette.ink)
                TextField(
                    "",
                    text: $droneSettings.operatorID,
                    prompt: Text(NSLocalizedString("UAV_EID_PLACEHOLDER", comment: ""))
                        .foregroundStyle(DS.Palette.muted)
                )
                    // Monospaced once there is an ID to read; the placeholder stays in the
                    // normal face.
                    .font(droneSettings.operatorID.isEmpty ? .dsLabel : .dsLabel.monospaced())
                    .foregroundStyle(DS.Palette.ink)
                    .submitLabel(.done)
                    .textContentType(.none)
                    // Operator numbers mix cases (DEU3otef849kry8h): type them as they are.
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .accessibilityLabel("UAV e-ID")
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 10)
    }
}

// MARK: - Card

/// The pass itself: ID-card proportions, brand indigo, guilloche print, a foil seal and a sheen
/// that follows the phone's tilt or a finger. Tapping sends a glint across.
struct DronePassCard: View {
    let operatorID: String
    let droneClass: DroneClass
    /// Scramble the ID and sweep a shine across once this turns true.
    var reveal: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Finger tilt, each axis −1…1. Springs back to zero on release.
    @State private var dragTilt: CGPoint = .zero
    @State private var shine: CGFloat = -1.2
    @State private var taps = 0

    static let cornerRadius: CGFloat = 24

    private func t(_ key: String, _ comment: String = "") -> String {
        NSLocalizedString(key, comment: comment)
    }

    var body: some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .aspectRatio(85.6 / 54, contentMode: .fit)
            .background { PassHologram(dragTilt: dragTilt) }
            .overlay { shineLayer }
            .clipShape(RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
                    .strokeBorder(.white.opacity(0.22), lineWidth: 1)
            }
            .compositingGroup()
            .shadow(color: PassHologram.deep.opacity(0.35), radius: 22, y: 14)
            .rotation3DEffect(.degrees(reduceMotion ? 0 : Double(dragTilt.x) * 12), axis: (x: 0, y: 1, z: 0), perspective: 0.5)
            .rotation3DEffect(.degrees(reduceMotion ? 0 : Double(-dragTilt.y) * 12), axis: (x: 1, y: 0, z: 0), perspective: 0.5)
            .gesture(tiltGesture)
            .sensoryFeedback(.impact(flexibility: .soft, intensity: 0.7), trigger: taps)
            .onChange(of: reveal, initial: true) { _, reveal in
                if reveal { sweep(delay: 0.45) }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilityText)
            .accessibilityAddTraits(.isImage)
    }

    // MARK: Content

    private var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image("AppIconLogo")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 30, height: 30)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(.white.opacity(0.35), lineWidth: 0.5))
                Text(verbatim: "safeFLY")
                    .font(.system(size: 17, weight: .bold))
                    .tracking(-0.3)
                Spacer(minLength: 8)
                Text(t("PASS_TITLE").uppercased())
                    .font(.system(size: 11, weight: .bold))
                    .tracking(1.8)
                    .opacity(0.75)
                    .lineLimit(1)
            }

            Spacer(minLength: 10)

            caption(t("UAV e-ID"))
            Group {
                if operatorID.isEmpty {
                    Text(t("PASS_EMPTY_ID", "Shown on the drone pass when no e-ID is saved"))
                        .font(.system(size: 20, weight: .semibold))
                        .opacity(0.6)
                } else {
                    // As typed, unsplit: the country code at the start reads as one with the rest.
                    ScrambleText(text: operatorID, animate: reveal && !reduceMotion)
                        .font(.system(size: 22, weight: .bold, design: .monospaced))
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.55)
            .padding(.top, 3)

            Spacer(minLength: 10)

            HStack(alignment: .top, spacing: 26) {
                field(t("PASS_CLASS", "Drone pass: drone class label"), droneClass.rawValue)
                field(t("PASS_WEIGHT", "Drone pass: maximum take-off mass label"), droneClass.passWeight)
            }
        }
        .padding(20)
        .foregroundStyle(.white)
    }

    private func caption(_ text: String) -> some View {
        Text(text.uppercased())
            .font(.system(size: 10, weight: .bold))
            .tracking(1.6)
            .opacity(0.7)
            .lineLimit(1)
    }

    private func field(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            caption(title)
            Text(value)
                .font(.system(size: 17, weight: .semibold))
                .monospacedDigit()
                .contentTransition(.numericText())
                .animation(.snappy, value: value)
        }
    }

    private var accessibilityText: String {
        let id = operatorID.isEmpty ? t("PASS_EMPTY_ID") : operatorID
        return "\(t("PASS_TITLE")), \(t("UAV e-ID")) \(id), \(t("PASS_CLASS")) \(droneClass.rawValue)"
    }

    // MARK: Interaction

    private var tiltGesture: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                let clamp: (CGFloat) -> CGFloat = { max(-1, min(1, $0)) }
                withAnimation(.interactiveSpring) {
                    dragTilt = CGPoint(x: clamp(value.translation.width / 140), y: clamp(value.translation.height / 110))
                }
            }
            .onEnded { value in
                withAnimation(.spring(response: 0.55, dampingFraction: 0.5)) { dragTilt = .zero }
                // A touch that barely moved is a tap: send a glint across.
                if abs(value.translation.width) < 6, abs(value.translation.height) < 6 {
                    taps += 1
                    sweep(delay: 0)
                }
            }
    }

    private func sweep(delay: Double) {
        shine = -1.2
        withAnimation(.easeInOut(duration: 1.0).delay(delay)) { shine = 1.6 }
    }

    /// A soft diagonal gloss that sweeps across on reveal and on tap.
    private var shineLayer: some View {
        GeometryReader { geo in
            LinearGradient(
                colors: [.white.opacity(0), .white.opacity(0.45), .white.opacity(0)],
                startPoint: .leading,
                endPoint: .trailing
            )
            .frame(width: geo.size.width * 0.5)
            .rotationEffect(.degrees(20))
            .offset(x: geo.size.width * shine, y: 0)
            .frame(maxHeight: .infinity)
            .blendMode(.plusLighter)
        }
        .allowsHitTesting(false)
    }
}

extension DroneClass {
    /// The class's mass limit, as printed on the pass.
    var passWeight: String {
        switch self {
        case .c0: return "< 250\u{00A0}g"
        case .c1: return "< 900\u{00A0}g"
        case .c2: return "< 4\u{00A0}kg"
        case .c3, .c4: return "< 25\u{00A0}kg"
        }
    }
}

// MARK: - Hologram

/// The phone's tilt, read each frame by `PassHologram`. Device motion needs no permission and
/// never leaves the phone.
final class PassTiltReader {
    private let manager = CMMotionManager()

    /// Left/right and forward/back tilt, each roughly −1…1. Zero on the simulator.
    var tilt: CGPoint {
        guard let attitude = manager.deviceMotion?.attitude else { return .zero }
        // About ±35° covers the whole effect; held at a reading angle counts as level.
        return CGPoint(x: max(-1, min(1, attitude.roll / 0.6)),
                       y: max(-1, min(1, (attitude.pitch - 0.7) / 0.6)))
    }

    func start() {
        guard manager.isDeviceMotionAvailable, !manager.isDeviceMotionActive else { return }
        manager.deviceMotionUpdateInterval = 1 / 60
        manager.startDeviceMotionUpdates()
    }

    func stop() { manager.stopDeviceMotionUpdates() }
}

/// Security print like on an ID card: brand indigo, fine guilloche lines, an iridescent sheen and
/// glint that slide with the tilt (and drift slowly on their own), a foil seal and a quadcopter
/// watermark.
private struct PassHologram: View {
    var dragTilt: CGPoint
    @State private var reader = PassTiltReader()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// From the app icon's lavender to the accent indigo.
    static let light = Color(red: 0.56, green: 0.54, blue: 0.97)
    static let deep = Color(red: 0.27, green: 0.23, blue: 0.78)

    /// Foil pastels that read as "hologram" on indigo.
    private static let sheen: [Color] = [
        Color(red: 0.62, green: 0.91, blue: 0.85), Color(red: 0.73, green: 0.83, blue: 1.0),
        Color(red: 0.96, green: 0.78, blue: 0.91), Color(red: 1.0, green: 0.91, blue: 0.64),
        Color(red: 0.62, green: 0.91, blue: 0.85),
    ]

    var body: some View {
        TimelineView(.animation(minimumInterval: nil, paused: reduceMotion)) { context in
            let time = reduceMotion ? 0 : context.date.timeIntervalSinceReferenceDate
            let motion = reader.tilt
            // Always a little movement, even lying flat on the table.
            let drift = reduceMotion ? 0 : 0.3
            let p = CGPoint(x: motion.x + dragTilt.x + sin(time * 0.55) * drift,
                            y: motion.y + dragTilt.y + cos(time * 0.41) * drift * 0.7)

            ZStack {
                LinearGradient(colors: [Self.light, Self.deep], startPoint: .topLeading, endPoint: .bottomTrailing)

                Guilloche(phase: time * 0.25)
                    .stroke(.white.opacity(0.10), lineWidth: 0.7)

                // Hub hole is a separate counter-wound subpath: even-odd keeps it punched out.
                QuadcopterMark()
                    .fill(.white.opacity(0.12), style: FillStyle(eoFill: true))
                    .frame(width: 158, height: 158)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .offset(x: 20, y: 28)

                // Rainbow sheen: shifts with the tilt like foil.
                LinearGradient(colors: Self.sheen,
                               startPoint: UnitPoint(x: -0.6 + p.x * 0.7, y: -0.2 + p.y * 0.5),
                               endPoint: UnitPoint(x: 1.6 + p.x * 0.7, y: 1.2 + p.y * 0.5))
                    .opacity(0.42)
                    .blendMode(.overlay)

                // The bright glint that runs across when the card moves.
                LinearGradient(stops: [.init(color: .white.opacity(0), location: 0.38),
                                       .init(color: .white.opacity(0.28), location: 0.5),
                                       .init(color: .white.opacity(0), location: 0.62)],
                               startPoint: UnitPoint(x: -0.5 + p.x * 0.9, y: 0),
                               endPoint: UnitPoint(x: 0.9 + p.x * 0.9, y: 1))
                    .blendMode(.plusLighter)

                // Beside the class and mass, clear of the ID.
                seal(p: p, time: time)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .padding(18)
            }
        }
        .onAppear { reader.start() }
        .onDisappear { reader.stop() }
        .accessibilityHidden(true)
    }

    /// A round foil sticker whose colours turn with the tilt.
    private func seal(p: CGPoint, time: Double) -> some View {
        ZStack {
            Circle()
                .fill(AngularGradient(colors: Self.sheen, center: .center,
                                      angle: .degrees(p.x * 140 + p.y * 60 + time * 12)))
            Rosette(rotation: .degrees(p.x * 40 + time * 6))
                .stroke(.white.opacity(0.7), lineWidth: 0.6)
                .padding(4)
            Image(systemName: "checkmark.shield.fill")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(Self.deep.opacity(0.8))
        }
        .frame(width: 54, height: 54)
        .overlay(Circle().strokeBorder(.white.opacity(0.6), lineWidth: 1))
        .shadow(color: .black.opacity(0.15), radius: 4, y: 2)
    }
}

/// Wavy parallel lines, like the background print of a banknote.
nonisolated private struct Guilloche: Shape {
    var phase: Double

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let lines = 16
        for i in 0..<lines {
            let y0 = rect.height * (Double(i) + 0.5) / Double(lines)
            let shift = Double(i) * 0.42 + phase
            path.move(to: CGPoint(x: rect.minX, y: y0 + sin(shift) * 6))
            for x in stride(from: 0.0, through: rect.width, by: 4) {
                let wave = sin(x / rect.width * .pi * 5 + shift) * 6 + sin(x / rect.width * .pi * 11 - shift) * 2
                path.addLine(to: CGPoint(x: rect.minX + x, y: y0 + wave))
            }
        }
        return path
    }
}

/// A seal of overlapping ellipses.
nonisolated private struct Rosette: Shape {
    var rotation: Angle

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let petals = 12
        for i in 0..<petals {
            let angle = rotation.radians + Double(i) * .pi / Double(petals)
            let ellipse = Path(ellipseIn: CGRect(x: -rect.width / 2, y: -rect.height / 5, width: rect.width, height: rect.height / 2.5))
            path.addPath(ellipse, transform: CGAffineTransform(translationX: center.x, y: center.y).rotated(by: angle))
        }
        return path
    }
}

/// The quadcopter watermark, drawn like the one on the website's pass: four rotor discs on
/// rounded arms around a hub with a punched-out centre. Traced from the same outline
/// (normalised to a unit square), so the app and the web card show one drone.
nonisolated private struct QuadcopterMark: Shape {
    func path(in rect: CGRect) -> Path {
        let s = min(rect.width, rect.height)
        let origin = CGPoint(x: rect.midX - s / 2, y: rect.midY - s / 2)
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: origin.x + x * s, y: origin.y + y * s)
        }

        var path = Path()
        path.move(to: p(0.22375, 1.00000))
        path.addQuadCurve(to: p(0.06500, 0.93375), control: p(0.13000, 1.00000))
        path.addQuadCurve(to: p(0.00000, 0.77375), control: p(0.00000, 0.86750))
        path.addQuadCurve(to: p(0.06500, 0.61500), control: p(0.00000, 0.68000))
        path.addQuadCurve(to: p(0.22375, 0.55000), control: p(0.13000, 0.55000))
        path.addQuadCurve(to: p(0.27687, 0.55625), control: p(0.25125, 0.55000))
        path.addQuadCurve(to: p(0.32500, 0.57375), control: p(0.30250, 0.56250))
        path.addQuadCurve(to: p(0.34375, 0.49875), control: p(0.34250, 0.53750))
        path.addQuadCurve(to: p(0.33000, 0.42375), control: p(0.34500, 0.46000))
        path.addQuadCurve(to: p(0.28000, 0.44250), control: p(0.30625, 0.43625))
        path.addQuadCurve(to: p(0.22500, 0.44875), control: p(0.25375, 0.44875))
        path.addQuadCurve(to: p(0.06563, 0.38312), control: p(0.13125, 0.44875))
        path.addQuadCurve(to: p(0.00000, 0.22375), control: p(0.00000, 0.31750))
        path.addQuadCurve(to: p(0.06563, 0.06500), control: p(0.00000, 0.13000))
        path.addQuadCurve(to: p(0.22500, 0.00000), control: p(0.13125, 0.00000))
        path.addQuadCurve(to: p(0.38438, 0.06500), control: p(0.31875, 0.00000))
        path.addQuadCurve(to: p(0.45000, 0.22375), control: p(0.45000, 0.13000))
        path.addQuadCurve(to: p(0.44312, 0.27875), control: p(0.45000, 0.25250))
        path.addQuadCurve(to: p(0.42375, 0.32875), control: p(0.43625, 0.30500))
        path.addQuadCurve(to: p(0.49875, 0.34313), control: p(0.46000, 0.34375))
        path.addQuadCurve(to: p(0.57375, 0.32500), control: p(0.53750, 0.34250))
        path.addQuadCurve(to: p(0.55625, 0.27687), control: p(0.56250, 0.30250))
        path.addQuadCurve(to: p(0.55000, 0.22375), control: p(0.55000, 0.25125))
        path.addQuadCurve(to: p(0.61500, 0.06500), control: p(0.55000, 0.13000))
        path.addQuadCurve(to: p(0.77375, 0.00000), control: p(0.68000, 0.00000))
        path.addQuadCurve(to: p(0.93375, 0.06500), control: p(0.86750, 0.00000))
        path.addQuadCurve(to: p(1.00000, 0.22375), control: p(1.00000, 0.13000))
        path.addQuadCurve(to: p(0.93375, 0.38375), control: p(1.00000, 0.31750))
        path.addQuadCurve(to: p(0.77375, 0.45000), control: p(0.86750, 0.45000))
        path.addQuadCurve(to: p(0.71688, 0.44250), control: p(0.74375, 0.45000))
        path.addQuadCurve(to: p(0.66500, 0.42125), control: p(0.69000, 0.43500))
        path.addQuadCurve(to: p(0.65000, 0.49812), control: p(0.64875, 0.45875))
        path.addQuadCurve(to: p(0.66875, 0.57625), control: p(0.65125, 0.53750))
        path.addQuadCurve(to: p(0.71875, 0.55688), control: p(0.69250, 0.56375))
        path.addQuadCurve(to: p(0.77375, 0.55000), control: p(0.74500, 0.55000))
        path.addQuadCurve(to: p(0.93375, 0.61500), control: p(0.86750, 0.55000))
        path.addQuadCurve(to: p(1.00000, 0.77375), control: p(1.00000, 0.68000))
        path.addQuadCurve(to: p(0.93375, 0.93375), control: p(1.00000, 0.86750))
        path.addQuadCurve(to: p(0.77375, 1.00000), control: p(0.86750, 1.00000))
        path.addQuadCurve(to: p(0.61500, 0.93375), control: p(0.68000, 1.00000))
        path.addQuadCurve(to: p(0.55000, 0.77375), control: p(0.55000, 0.86750))
        path.addQuadCurve(to: p(0.55688, 0.71875), control: p(0.55000, 0.74500))
        path.addQuadCurve(to: p(0.57625, 0.66875), control: p(0.56375, 0.69250))
        path.addQuadCurve(to: p(0.49812, 0.64938), control: p(0.53750, 0.65125))
        path.addQuadCurve(to: p(0.42125, 0.66375), control: p(0.45875, 0.64750))
        path.addQuadCurve(to: p(0.44250, 0.71625), control: p(0.43500, 0.68875))
        path.addQuadCurve(to: p(0.45000, 0.77375), control: p(0.45000, 0.74375))
        path.addQuadCurve(to: p(0.38375, 0.93375), control: p(0.45000, 0.86750))
        path.addQuadCurve(to: p(0.22375, 1.00000), control: p(0.31750, 1.00000))
        path.closeSubpath()
        path.move(to: p(0.50000, 0.55000))
        path.addQuadCurve(to: p(0.53563, 0.53563), control: p(0.52125, 0.55000))
        path.addQuadCurve(to: p(0.55000, 0.50000), control: p(0.55000, 0.52125))
        path.addQuadCurve(to: p(0.53563, 0.46437), control: p(0.55000, 0.47875))
        path.addQuadCurve(to: p(0.50000, 0.45000), control: p(0.52125, 0.45000))
        path.addQuadCurve(to: p(0.46437, 0.46437), control: p(0.47875, 0.45000))
        path.addQuadCurve(to: p(0.45000, 0.50000), control: p(0.45000, 0.47875))
        path.addQuadCurve(to: p(0.46437, 0.53563), control: p(0.45000, 0.52125))
        path.addQuadCurve(to: p(0.50000, 0.55000), control: p(0.47875, 0.55000))
        path.closeSubpath()
        return path
    }
}

// MARK: - Reveal

/// Flips the pass down from its top edge, like a card coming out of a printer.
private struct PassRevealModifier: ViewModifier {
    var progress: Double

    func body(content: Content) -> some View {
        content
            .rotation3DEffect(.degrees((1 - progress) * 70), axis: (x: 1, y: 0, z: 0), anchor: .top, perspective: 0.6)
            .scaleEffect(0.9 + 0.1 * progress, anchor: .top)
            .offset(y: (1 - progress) * 24)
    }
}

/// Shows random characters that settle into `text` from left to right, once. Later changes (the
/// pilot typing) show straight away.
private struct ScrambleText: View {
    let text: String
    var animate: Bool
    @State private var shown: String?
    @State private var played = false

    private static let pool = Array("ABCDEFGHJKLMNPQRSTUVWXYZabcdefghjkmnpqrstuvwxyz23456789")

    var body: some View {
        Text(shown ?? text)
            .accessibilityLabel(text)
            .task(id: TaskKey(text: text, animate: animate)) {
                guard animate, !played, text.count <= 24 else { shown = nil; return }
                played = true
                shown = Self.scrambled(text)
                try? await Task.sleep(for: .milliseconds(380))
                let chars = Array(text)
                for settled in 0...chars.count {
                    for _ in 0..<2 {
                        shown = String(chars.prefix(settled)) + Self.scrambled(String(chars.dropFirst(settled)))
                        try? await Task.sleep(for: .milliseconds(30))
                    }
                }
                shown = nil
            }
    }

    private struct TaskKey: Equatable {
        let text: String
        let animate: Bool
    }

    private static func scrambled(_ s: String) -> String {
        String(s.map { $0 == " " || $0 == "-" ? $0 : pool.randomElement()! })
    }
}

#Preview {
    NavigationStack {
        DronePassView()
    }
    .environmentObject(DroneSettings())
}
