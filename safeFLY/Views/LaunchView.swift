//
//  LaunchView.swift
//  safeFLY
//
//  The screen between the system launch screen and the app: the app icon and the name on the
//  same canvas colour the system screen ends on (the LaunchBackground colour set and
//  UILaunchScreen in Info.plist). It stays until the launch-time provider check has answered,
//  so the map opens with real provider states instead of "unknown", but never longer than
//  `maximumDuration`.
//
//  The logo is the real icon (Drone.icon) exported with Icon Composer's ictool into the
//  LaunchLogo image set, light and dark renditions. Re-export it when the icon changes:
//    ictool safeFLY/Drone.icon --export-image --output-file <file> --platform iOS
//      --rendition Default|Dark --width 120 --height 120 --scale 2|3
//

import SwiftUI
import Combine

struct LaunchView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false

    var body: some View {
        ZStack {
            DS.Palette.canvas
                .ignoresSafeArea()

            VStack(spacing: 20) {
                Image("LaunchLogo")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 120, height: 120)
                    .accessibilityHidden(true)

                Text(verbatim: "safeFLY")
                    .font(.system(size: 34, weight: .bold))
                    .tracking(-1)
                    .foregroundStyle(DS.Palette.ink)
            }
            .scaleEffect(appeared || reduceMotion ? 1 : 0.94)
            .opacity(appeared ? 1 : 0)
            // Sits a little above centre, where the eye lands first.
            .offset(y: -24)
        }
        .accessibilityElement(children: .combine)
        .onAppear {
            withAnimation(.easeOut(duration: 0.45)) { appeared = true }
        }
    }

    // MARK: - Timing

    /// Long enough that the screen reads as intended rather than as a flash.
    static let minimumDuration: Duration = .milliseconds(900)
    /// The most the app ever waits on providers before opening anyway.
    static let maximumDuration: Duration = .seconds(3)

    /// Returns once the store's first status check is done (or `maximumDuration` has passed),
    /// but never before `minimumDuration`.
    @MainActor
    static func waitUntilReady(_ store: ProvidersStore) async {
        let clock = ContinuousClock()
        let start = clock.now

        await withTaskGroup(of: Void.self) { group in
            group.addTask { @MainActor in
                for await finished in store.$hasFinishedInitialStatusRefresh.values where finished {
                    return
                }
            }
            group.addTask {
                try? await Task.sleep(for: maximumDuration)
            }
            await group.next()
            group.cancelAll()
        }

        let remaining = minimumDuration - (clock.now - start)
        if remaining > .zero {
            try? await Task.sleep(for: remaining)
        }
    }
}

#Preview {
    LaunchView()
}
