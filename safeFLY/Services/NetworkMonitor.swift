//
//  NetworkMonitor.swift
//  safeFLY
//
//  Whether the iPhone currently has a usable internet connection. Screens that need the
//  network (place search, weather) read it to say so up front instead of failing quietly,
//  and to load again by themselves once the connection is back.
//

import Foundation
import Network
import Combine

final class NetworkMonitor: ObservableObject {
    static let shared = NetworkMonitor()

    /// Optimistic until the first path update arrives, so nothing flashes "offline" at launch.
    @Published private(set) var isOnline = true

    /// The offline map's name for the same thing.
    var isConnected: Bool { isOnline }

    private let monitor = NWPathMonitor()

    private init() {
        #if DEBUG
        if ScreenshotMode.forcesOffline {
            isOnline = false
            return
        }
        #endif
        // The handler runs on the monitor's own queue, so it must not inherit the main
        // actor; it hops back to publish.
        monitor.pathUpdateHandler = { @Sendable [weak self] path in
            let online = path.status == .satisfied
            Task { @MainActor [weak self] in
                guard let self, self.isOnline != online else { return }
                self.isOnline = online
            }
        }
        monitor.start(queue: DispatchQueue(label: "safeFLY.network-monitor", qos: .utility))
    }
}
