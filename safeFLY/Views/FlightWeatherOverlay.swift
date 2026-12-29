//
//  FlightWeatherOverlay.swift
//  safeFLY
//
//  Tints the map by the flight weather verdict, beneath the labels and the geozones. Where a
//  zone leaves only the lowest metres free, the tint shows the verdict for that height.
//

import MapKit
import SwiftUI

/// What to paint, already decided, so the renderer only fills shapes.
nonisolated struct FlightWeatherTint: Equatable, Sendable {
    struct Square: Equatable, Sendable {
        let cell: WeatherCell
        let level: Int
    }
    /// Squares inside an area whose weather is rated at its own height.
    struct Area: Equatable, Sendable {
        let meters: Int
        let rings: [[[Double]]]
        let squares: [Square]
    }

    var squares: [Square] = []
    /// Highest first, so where areas overlap the lowest one is painted last and wins.
    var areas: [Area] = []

    var isEmpty: Bool { squares.isEmpty }

    /// `point` maps a coordinate into the context's space.
    func draw(in context: CGContext, colors: [CGColor], point: (CLLocationCoordinate2D) -> CGPoint) {
        fill(squares, in: context, colors: colors, point: point)
        for area in areas {
            context.saveGState()
            context.beginPath()
            for ring in area.rings where ring.count > 2 {
                context.addLines(between: ring.map { point(CLLocationCoordinate2D(latitude: $0[1], longitude: $0[0])) })
                context.closePath()
            }
            context.clip(using: .evenOdd)
            context.setBlendMode(.clear)
            context.fill(context.boundingBoxOfClipPath)
            context.setBlendMode(.normal)
            fill(area.squares, in: context, colors: colors, point: point)
            context.restoreGState()
        }
    }

    private func fill(_ squares: [Square], in context: CGContext, colors: [CGColor], point: (CLLocationCoordinate2D) -> CGPoint) {
        // Without antialiasing, and one path per colour: neighbours share their edges, and
        // painting those twice would show the grid as fine lines.
        context.setShouldAntialias(false)
        for (level, squares) in Dictionary(grouping: squares, by: \.level) {
            context.setFillColor(colors[level])
            context.beginPath()
            context.addRects(squares.map { square in
                let a = point(CLLocationCoordinate2D(latitude: square.cell.north, longitude: square.cell.west))
                let b = point(CLLocationCoordinate2D(latitude: square.cell.south, longitude: square.cell.east))
                return CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
            })
            context.fillPath()
        }
        context.setShouldAntialias(true)
    }
}

extension FlightWeatherTint {
    init(map: FlightWeatherMap, flightHeight: Int, limits: FlightLimits, kp: Int?) {
        func rated(_ cells: [WeatherCell], at height: Int) -> [Square] {
            // A square without data stays clear.
            cells.compactMap { cell in
                map.weather[cell]?.assessment(at: height, limits: limits, kp: kp).map { Square(cell: cell, level: $0.condition.rawValue) }
            }
        }

        squares = rated(map.visibleCells, at: flightHeight)
        areas = map.ceilings.filter { $0.meters < flightHeight }.sorted { $0.meters > $1.meters }.compactMap { ceiling in
            let box = ceiling.box
            let touched = map.visibleCells.filter {
                $0.north >= box.minLat && $0.south <= box.maxLat && $0.east >= box.minLon && $0.west <= box.maxLon
            }
            return touched.isEmpty ? nil : Area(meters: ceiling.meters, rings: ceiling.rings, squares: rated(touched, at: ceiling.meters))
        }
    }
}

nonisolated final class FlightWeatherMapOverlay: NSObject, MKOverlay {
    let coordinate = CLLocationCoordinate2D(latitude: 0, longitude: 0)
    let boundingMapRect = MKMapRect.world
    let tint: FlightWeatherTint

    init(tint: FlightWeatherTint) {
        self.tint = tint
        super.init()
    }
}

nonisolated final class FlightWeatherRenderer: MKOverlayRenderer {
    /// Good, caution, stop. Light enough to read the map and the geozones through it.
    static let colors = [UIColor.systemGreen, .systemOrange, .systemRed].map { $0.withAlphaComponent(0.3).cgColor }

    override func draw(_ mapRect: MKMapRect, zoomScale: MKZoomScale, in context: CGContext) {
        guard let overlay = overlay as? FlightWeatherMapOverlay else { return }
        overlay.tint.draw(in: context, colors: Self.colors) { point(for: MKMapPoint($0)) }
    }
}

/// Hosts the tint on the SwiftUI Map's underlying MKMapView, the way CoverageMaskNativeOverlay does.
struct FlightWeatherNativeOverlay: UIViewRepresentable {
    let tint: FlightWeatherTint

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WMSOverlayHostView {
        let view = WMSOverlayHostView()
        view.onLayout = { [weak coordinator = context.coordinator] hostView in
            coordinator?.sync(in: hostView)
        }
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ uiView: WMSOverlayHostView, context: Context) {
        context.coordinator.tint = tint
        context.coordinator.sync(in: uiView)
    }

    static func dismantleUIView(_ uiView: WMSOverlayHostView, coordinator: Coordinator) {
        coordinator.removeOverlay()
    }

    final class Coordinator: NSObject {
        var tint = FlightWeatherTint()
        // MKMapView.delegate is weak: without this reference the proxy would vanish.
        private var delegateProxy: MapDelegateProxy?
        private weak var mapView: MKMapView?
        private var current: FlightWeatherMapOverlay?

        func sync(in host: WMSOverlayHostView) {
            guard let mapView = host.findMKMapView() else { return }
            self.mapView = mapView
            delegateProxy = MapDelegateProxy.installShared(on: mapView)

            let isShown = current.map { overlay in mapView.overlays.contains { $0 === overlay } } ?? tint.isEmpty
            guard !isShown || current?.tint ?? FlightWeatherTint() != tint else { return }

            removeOverlay()
            guard !tint.isEmpty else { return }
            let overlay = FlightWeatherMapOverlay(tint: tint)
            current = overlay
            mapView.addOverlay(overlay, level: .aboveRoads)
        }

        func removeOverlay() {
            if let mapView {
                mapView.removeOverlays(mapView.overlays.filter { $0 is FlightWeatherMapOverlay })
            }
            current = nil
        }
    }
}
