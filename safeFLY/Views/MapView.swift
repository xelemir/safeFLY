//
//  MapView.swift
//  safeFLY
//
//  Created by Jan Grüttefien on 17.11.25.
//

import SwiftUI
import MapKit
import StoreKit
import UIKit
import MapLibre


struct MapView: View {
    @Environment(\.requestReview) private var requestReview
    @AppStorage("sheetClosedCount") private var sheetClosedCount = 0
    @AppStorage("hasCompletedOnboarding") private var hasCompletedOnboarding = false
    @AppStorage("hasShownRatingPrompt") private var hasShownRatingPrompt = false

    @EnvironmentObject private var providersStore: ProvidersStore
    @EnvironmentObject var droneSettings: DroneSettings
    @EnvironmentObject private var locationManager: LocationManager
    @Environment(\.openURL) private var openURL
    @State private var region: MKCoordinateRegion = MapView.initialSavedRegion()
    @AppStorage("selectedMapStyle") private var selectedMapStyle: Int = 0
    @State private var cameraPosition: MapCameraPosition = MapView.initialSavedCamera()
    @State private var tappedLocation: CLLocationCoordinate2D?
    @State private var showZoneInfo = false
    @State private var centerOnUser = false
    @State private var centersOnceAuthorized = false
    @State private var currentViewSize: CGSize = .zero
    @State private var updateTask: Task<Void, Never>?
    @State private var isInitialLoad = true
    @State private var hasCompletedInitialSetup = false
    @State private var showSearch = false
    @AppStorage("showsFlightWeather") private var showsFlightWeather = false
    @StateObject private var flightWeather = FlightWeatherMap()
    @State private var showDownloadSheet = false
    @State private var downloadAreaName = ""
    @EnvironmentObject var offlineMapStore: OfflineMapStore


    private var mapStyle: MapStyle {
        switch selectedMapStyle {
        case 1: return .hybrid
        case 2: return .imagery
        default: return .standard
        }
    }

    private var providerAttributionText: String {
        let visibleProviderNames = providersStore.enabledSessions
            .filter { $0.provider.intersects(MapRegion(region)) }
            .map { $0.provider.attributionName }
            .joined(separator: ", ")
        guard !visibleProviderNames.isEmpty else {
            if providersStore.enabledSessions.isEmpty {
                return NSLocalizedString("Source geodata: No enabled providers", comment: "Map attribution when no providers are enabled")
            }
            // Providers are enabled, but none of them cover the area currently in view.
            return NSLocalizedString("Source geodata: No coverage in this area", comment: "Map attribution when enabled providers don't cover the visible map")
        }

        return String.localizedStringWithFormat(
            NSLocalizedString("Source geodata: %@", comment: "Map attribution for enabled providers"),
            visibleProviderNames
        )
    }
    
    // Only show geozones when zoomed in enough
    private var shouldShowGeozones: Bool {
        region.span.latitudeDelta < 0.8 && region.span.longitudeDelta < 0.8
    }

    // The coverage dim is shown from full zoom-in all the way out to a near-global view, and
    // only hidden once the map is essentially showing the whole world. The native overlay is
    // world-anchored, so there is no floating-rectangle artefact at any zoom in between.
    private var coverageMaskVisible: Bool {
        region.span.latitudeDelta < 90 && region.span.longitudeDelta < 120
    }

    // The tint is a native MapKit overlay, so the offline map goes without it.
    private var flightWeatherVisible: Bool { showsFlightWeather && selectedMapStyle != 3 }

    private var renderPayloads: [WMSRenderPayload] {
        providersStore.renderPayloads.compactMap { payload in
            guard case .wmsImage(let wmsPayload) = payload else {
                return nil
            }

            return wmsPayload
        }
    }

    // Coverage state for the dim mask: every provider that declares a country outline, tagged
    // with whether the user has it enabled. Recomputed when the enabled set changes.
    private var coverageMasks: [ProviderCoverageMask] {
        providersStore.sessions.compactMap { session in
            guard let coverage = session.provider.coverage else { return nil }
            return ProviderCoverageMask(
                providerID: session.provider.id,
                // "Active" mirrors the test that decides whether the provider renders, so the
                // dim mask and the actual overlays never disagree.
                isActive: providersStore.isProviderActive(session.provider.id),
                polygons: coverage.polygons
            )
        }
    }

    private var polygonRenderPayloads: [PolygonRenderPayload] {
        providersStore.renderPayloads.compactMap { payload in
            guard case .polygon(let polygonPayload) = payload else {
                return nil
            }

            return polygonPayload
        }
    }


    var body: some View {
        navigationStackView
            .onChange(of: droneSettings.searchedCoordinate) { _, newValue in
                handleSearchedCoordinate(newValue)
            }
            // Reloads now and then while the layer is on, so it never shows old weather.
            .task(id: flightWeatherVisible) {
                guard flightWeatherVisible else { return flightWeather.stop() }
                while !Task.isCancelled {
                    flightWeather.update(for: region)
                    try? await Task.sleep(for: .seconds(300))
                }
            }
            .onChange(of: locationManager.isAuthorized) { _, isAuthorized in
                guard isAuthorized, centersOnceAuthorized else { return }
                centersOnceAuthorized = false
                centerMapOnUser()
            }
    }
    
    // MARK: - Main Navigation Stack
    
    private var navigationStackView: some View {
        NavigationStack {
            navigationContent
        }
    }

    // The map fills the screen, so there is no navigation title and both parts of the
    // Liquid Glass top chrome are suppressed: the bar's own glass background and the
    // progressive scroll edge blur that would otherwise wash out the tiles. The toolbar
    // buttons keep their own glass capsules, so they stay legible over satellite imagery.
    @ViewBuilder
    private var navigationContent: some View {
        let content = contentWithSheet
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                toolbarContent
            }
            .toolbarBackground(.hidden, for: .navigationBar)
            .onAppear {
                handleViewAppear()
            }

        if #available(iOS 26.0, *) {
            content.scrollEdgeEffectHidden(true, for: .top)
        } else {
            content
        }
    }
    
    private var contentWithSheet: some View {
        mapContentView
            .sheet(isPresented: $showZoneInfo, onDismiss: handleSheetDismiss) {
                zoneInfoSheet
            }
            .onChange(of: showZoneInfo) { _, isPresented in
                // Clear the tapped-location marker the instant dismissal begins. Doing this
                // in the sheet's onDismiss instead made the pin linger, because onDismiss
                // only fires once the slide-down animation has fully finished.
                if !isPresented {
                    tappedLocation = nil
                    providersStore.clearZoneQueryResult()
                }
            }
            // Place search lives here, on the map it moves: a sheet from the top bar.
            .sheet(isPresented: $showSearch) {
                SearchSheet()
                    .presentationDetents([.large])
                    .dsSheetStyle()
            }
            .onChange(of: providersStore.configurationRevision) { _, _ in
                refreshOverlay()
            }
            .onChange(of: droneSettings.simulatedTapCoordinate) { _, newValue in
                if let searchCoord = newValue {
                    handleMapTap(at: searchCoord.coordinate, viewSize: currentViewSize)
                    droneSettings.simulatedTapCoordinate = nil
                }
            }
            .onChange(of: droneSettings.simulatedCameraUpdate) { _, newValue in
                if let update = newValue {
                    let center = CLLocationCoordinate2D(latitude: update.latitude, longitude: update.longitude)
                    // Same distance↔span approximation used when leaving the offline map, so
                    // the MapLibre view lands at the equivalent zoom.
                    let spanDelta = update.distance / 111000.0
                    withAnimation(.easeInOut(duration: 0.85)) {
                        region = MKCoordinateRegion(
                            center: center,
                            span: MKCoordinateSpan(latitudeDelta: spanDelta, longitudeDelta: spanDelta)
                        )
                        cameraPosition = .camera(
                            MapCamera(
                                centerCoordinate: center,
                                distance: update.distance,
                                heading: 0,
                                pitch: 0
                            )
                        )
                    }
                    droneSettings.simulatedCameraUpdate = nil
                }
            }
            .onChange(of: selectedMapStyle) { oldValue, newValue in
                // Hand the camera back to MapKit when leaving the offline style: while the
                // MapLibre view is up only `region` tracks the user's panning, so without this
                // the MapKit map would restore wherever it last was.
                if oldValue == 3 && newValue != 3 {
                    cameraPosition = .region(region)
                }
            }
            .onChange(of: droneSettings.dismissActiveSheet) { _, newValue in
                if newValue {
                    // Marker and query result are cleared by onChange(of: showZoneInfo).
                    showZoneInfo = false
                    droneSettings.dismissActiveSheet = false
                }
            }
    }
    
    // MARK: - View Components
    
    private var mapContentView: some View {
        GeometryReader { geometry in
            ZStack {
                mapView

                if selectedMapStyle != 3 {
                    CoverageMaskNativeOverlay(masks: coverageMasks, isVisible: coverageMaskVisible)
                    .allowsHitTesting(false)
                    .ignoresSafeArea()
                }

                if flightWeatherVisible {
                    FlightWeatherLayer(map: flightWeather)
                    .allowsHitTesting(false)
                    .ignoresSafeArea()
                }

                if selectedMapStyle != 3 {
                    WMSNativeOverlay(payloads: shouldShowGeozones ? renderPayloads : [])
                    .allowsHitTesting(false)
                    .ignoresSafeArea()
                }
                
                if shouldShowGeozones {
                    attributionView
                }

                if flightWeatherVisible {
                    FlightWeatherLegend(map: flightWeather)
                }

                if offlineMapStore.activeDownload != nil {
                    centeredDownloadOrProgressView
                } else if !shouldShowGeozones {
                    zoomHintView
                } else if selectedMapStyle == 3 {
                    centeredDownloadOrProgressView
                }
            }
            .onAppear {
                currentViewSize = geometry.size
            }
            .onChange(of: geometry.size) { _, newSize in
                currentViewSize = newSize
            }
        }
    }
    
    @ViewBuilder
    private var mapView: some View {
        if selectedMapStyle == 3 {
            OfflineMapLibreView(
                region: $region,
                centerOnUser: $centerOnUser,
                wmsPayloads: shouldShowGeozones ? renderPayloads : [],
                polygonPayloads: shouldShowGeozones ? polygonRenderPayloads : [],
                tappedLocation: tappedLocation,
                onboardingPinCoordinate: droneSettings.onboardingPinCoordinate,
                onTap: { coordinate in
                    handleMapTap(at: coordinate, viewSize: currentViewSize)
                },
                onCameraChange: { newRegion in
                    region = newRegion
                },
                onCameraChangeEnd: { newRegion in
                    region = newRegion
                    droneSettings.lastCameraLatitude = newRegion.center.latitude
                    droneSettings.lastCameraLongitude = newRegion.center.longitude
                    droneSettings.lastCameraLatitudeDelta = newRegion.span.latitudeDelta
                    droneSettings.lastCameraLongitudeDelta = newRegion.span.longitudeDelta
                    droneSettings.lastCameraDistance = newRegion.span.latitudeDelta * 111000.0

                    if !hasCompletedInitialSetup { return }
                    if shouldShowGeozones {
                        updateOverlay(size: currentViewSize)
                    } else {
                        providersStore.clearRenderPayloads()
                    }
                }
            )
            .ignoresSafeArea()
        } else {
            MapReader { proxy in
            Map(position: $cameraPosition, interactionModes: .all.subtracting(.rotate).subtracting(.pitch)) {
                // The coverage dim mask is a native MKOverlay drawn beneath the labels (see
                // CoverageMaskNativeOverlay); only the geozones and annotations live here.
                UserAnnotation()

                ForEach(shouldShowGeozones ? polygonRenderPayloads : []) { payload in
                    MapPolygon(coordinates: payload.coordinates.map(\.clLocationCoordinate2D))
                        .stroke(color(hex: payload.strokeColorHex, opacity: payload.strokeOpacity), lineWidth: payload.lineWidth)
                        .foregroundStyle(color(hex: payload.fillColorHex, opacity: payload.fillOpacity))
                }
                 
                if let location = tappedLocation {
                    Annotation("", coordinate: location) {
                        if #available(iOS 26.0, *) {
                            Image(systemName: "dot.crosshair")
                                .font(.title2)
                                .foregroundStyle(.red)
                        } else {
                            Image(systemName: "mappin.circle.fill")
                                .font(.title)
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(.white, .blue)
                        }
                    }
                }
                
                if let onboardingPin = droneSettings.onboardingPinCoordinate {
                    Annotation("", coordinate: onboardingPin.coordinate) {
                        Image(systemName: "mappin.circle.fill")
                            .font(.title)
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(.white, .red)
                            .shadow(radius: 4)
                    }
                }
            }
            .mapStyle(mapStyle)
            .mapControls {
                MapScaleView()
            }
            .onMapCameraChange(frequency: .continuous) { context in
                handleContinuousCameraChange(context)
            }
            .onMapCameraChange(frequency: .onEnd) { context in
                handleCameraChangeEnd(context)
            }
            .simultaneousGesture(
                SpatialTapGesture()
                    .onEnded { value in
                        if let coordinate = proxy.convert(value.location, from: .local) {
                            handleMapTap(at: coordinate, viewSize: currentViewSize)
                        }
                    }
            )
        }
        .ignoresSafeArea()
        }
    }
    

    
    private var zoomHintView: some View {
        VStack {
            Spacer()
            if #available(iOS 26.0, *) {
                Text("Zoom in to see geozones")
                    .font(.dsCaption.weight(.medium))
                    .foregroundStyle(DS.Palette.secondaryInk)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .glassEffect()
            } else {
                Text("Zoom in to see geozones")
                    .font(.dsCaption.weight(.medium))
                    .foregroundStyle(DS.Palette.secondaryInk)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
            }
            Spacer()
        }
    }
    
    private var attributionView: some View {
        VStack {
            Spacer()
            HStack {
                Spacer()
                if #available(iOS 26.0, *) {
                    Text(providerAttributionText)
                        .font(.caption2)
                        .foregroundStyle(DS.Palette.secondaryInk)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .glassEffect()
                } else {
                    Text(providerAttributionText)
                        .font(.caption2)
                        .foregroundStyle(DS.Palette.secondaryInk)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
                }
            }
            .padding(.trailing, 16)
            .padding(.bottom, 8)
        }
        .allowsHitTesting(false)
    }
    
    private var zoneInfoSheet: some View {
        // Closed by swiping it down; the marker and query result are cleared as it goes.
        ZoneInfoSheet(
            result: sheetResult,
            coordinate: tappedLocation,
            droneClass: droneSettings.droneClass
        )
        .presentationDetents([.medium, .large])
        .dsSheetStyle()
        .background(
            // Swipe-to-dismiss is interactive: SwiftUI only flips `showZoneInfo` (and runs
            // onDismiss) once the slide-out animation finishes, so clearing the marker there
            // makes it linger. The detector fires the moment the swipe is released and
            // committed, so the pin clears in step with the gesture.
            SheetInteractiveDismissDetector {
                tappedLocation = nil
            }
        )
    }
    
    private var sheetResult: ZoneQueryResult? {
        #if DEBUG
        if ScreenshotMode.holdsSheetLoading { return nil }
        #endif
        return providersStore.zoneQueryResult
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Menu {
                Picker("Map Style", selection: $selectedMapStyle) {
                    Label("Standard", systemImage: "map").tag(0)
                    Label("Hybrid", systemImage: "square.3.layers.3d").tag(1)
                    Label("Satellite", systemImage: "globe.europe.africa.fill").tag(2)
                    Label(NSLocalizedString("Offline", comment: "Offline map style label"),
                          systemImage: "arrow.down.circle").tag(3)
                }
            } label: {
                Image(systemName: "map")
            }
            .sensoryFeedback(.selection, trigger: selectedMapStyle)
        }

        if selectedMapStyle != 3 {
            ToolbarItem(placement: .topBarLeading) {
                Toggle(isOn: $showsFlightWeather) {
                    Label(NSLocalizedString("Flight weather", comment: "Map layer that tints the map by the flight weather verdict"), systemImage: "wind")
                }
                .sensoryFeedback(.selection, trigger: showsFlightWeather)
            }
        }

        ToolbarItem(placement: .topBarTrailing) {
            Button {
                Haptics.tap()
                handleLocationTap()
            } label: {
                Image(systemName: locationManager.isAuthorized ? "location" : "location.slash")
            }
            .accessibilityLabel(Text("ONBOARDING.BUTTON.ACTIVATE_LOCATION"), isEnabled: !locationManager.isAuthorized)
        }

        ToolbarItem(placement: .topBarTrailing) {
            Button {
                Haptics.tap()
                showSearch = true
            } label: {
                Image(systemName: "magnifyingglass")
            }
            .accessibilityLabel(Text("Search"))
        }
    }
    
    // MARK: - Helper Methods

    private func handleLocationTap() {
        if locationManager.isAuthorized {
            centerMapOnUser()
        } else if locationManager.authorizationStatus == .notDetermined {
            // Never asked: the Settings page has no location row yet, so show the system prompt.
            centersOnceAuthorized = true
            locationManager.requestPermission()
        } else if let settingsURL = URL(string: UIApplication.openSettingsURLString) {
            openURL(settingsURL)
        }
    }

    private func centerMapOnUser() {
        if selectedMapStyle == 3 {
            centerOnUser = true
        } else {
            cameraPosition = .userLocation(fallback: .automatic)
        }
    }

    private func handleSheetDismiss() {
        // Marker/query-result clearing is handled eagerly in onChange(of: showZoneInfo) so
        // the pin doesn't linger through the dismiss animation; this only runs the
        // rating-prompt bookkeeping once the sheet has fully closed.
        if sheetClosedCount < 2 {
            sheetClosedCount += 1
        }

        if sheetClosedCount == 2 && !hasShownRatingPrompt {
            requestReview()
            hasShownRatingPrompt = true
        }
    }
    
    private func handleViewAppear() {
        guard isInitialLoad else { return }
        isInitialLoad = false

        #if DEBUG
        if ScreenshotMode.searchQuery != nil { showSearch = true }
        #endif
        
        let useStuttgart = !hasCompletedOnboarding
        let startLatitude = useStuttgart ? 48.7758 : droneSettings.lastCameraLatitude
        let startLongitude = useStuttgart ? 9.1829 : droneSettings.lastCameraLongitude
        let startDistance = useStuttgart ? 35000 : droneSettings.lastCameraDistance
        let startLatDelta = useStuttgart ? 0.5 : droneSettings.lastCameraLatitudeDelta
        let startLonDelta = useStuttgart ? 0.5 : droneSettings.lastCameraLongitudeDelta

        let savedCoordinate = CLLocationCoordinate2D(
            latitude: startLatitude,
            longitude: startLongitude
        )
        cameraPosition = .camera(
            MapCamera(
                centerCoordinate: savedCoordinate,
                distance: startDistance,
                heading: 0,
                pitch: 0
            )
        )

        region = MKCoordinateRegion(
            center: savedCoordinate,
            span: MKCoordinateSpan(latitudeDelta: startLatDelta, longitudeDelta: startLonDelta)
        )

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            hasCompletedInitialSetup = true

            if shouldShowGeozones && currentViewSize != .zero {
                updateOverlay(size: currentViewSize)
            }
        }
    }
    
    private func handleContinuousCameraChange(_ context: MapCameraUpdateContext) {
        region = context.region
        
        if context.camera.heading != 0 || context.camera.pitch != 0 {
            cameraPosition = .camera(
                MapCamera(
                    centerCoordinate: context.camera.centerCoordinate,
                    distance: context.camera.distance,
                    heading: 0,
                    pitch: 0
                )
            )
        }
    }
    
    private func handleCameraChangeEnd(_ context: MapCameraUpdateContext) {
        region = context.region
        if flightWeatherVisible { flightWeather.update(for: context.region) }

        droneSettings.lastCameraLatitude = context.camera.centerCoordinate.latitude
        droneSettings.lastCameraLongitude = context.camera.centerCoordinate.longitude
        droneSettings.lastCameraDistance = context.camera.distance
        droneSettings.lastCameraLatitudeDelta = context.region.span.latitudeDelta
        droneSettings.lastCameraLongitudeDelta = context.region.span.longitudeDelta
        
        if !hasCompletedInitialSetup {
            return
        }
        
        if shouldShowGeozones {
            updateOverlay(size: currentViewSize)
        } else {
            providersStore.clearRenderPayloads()
        }
    }
    

    
    private func handleSearchedCoordinate(_ searchCoord: SearchCoordinate?) {
        if let searchCoord = searchCoord {
            let coord = searchCoord.coordinate
            let target = MKCoordinateRegion(center: coord, span: MKCoordinateSpan(latitudeDelta: 0.01, longitudeDelta: 0.01))
            // Drive both engines: `cameraPosition` moves the MapKit map, `region` is the
            // binding the offline MapLibre view follows.
            region = target
            cameraPosition = .region(target)
            droneSettings.searchedCoordinate = nil
        }
    }
    
    func updateOverlay(size: CGSize) {
        updateTask?.cancel()

        guard shouldShowGeozones, size.width > 0, size.height > 0 else {
            providersStore.clearRenderPayloads()
            return
        }

        updateTask = Task {
            try? await Task.sleep(nanoseconds: 300_000_000)

            guard !Task.isCancelled else { return }

            await providersStore.refreshRenderPayloads(for: providerRenderRequest(viewSize: size))
        }
    }

    func refreshOverlay() {
        guard hasCompletedInitialSetup, shouldShowGeozones, currentViewSize != .zero else { return }
        updateOverlay(size: currentViewSize)
    }

    func handleMapTap(at coordinate: CLLocationCoordinate2D, viewSize: CGSize) {
        guard shouldShowGeozones, viewSize.width > 0, viewSize.height > 0 else { return }

        tappedLocation = coordinate

        let verticalOffset = region.span.latitudeDelta * (0.5 - 0.25)
        let newCenter = CLLocationCoordinate2D(
            latitude: coordinate.latitude - verticalOffset,
            longitude: coordinate.longitude
        )

        withAnimation(.easeInOut(duration: 0.3)) {
            region.center = newCenter
            cameraPosition = .camera(
                MapCamera(
                    centerCoordinate: newCenter,
                    distance: droneSettings.lastCameraDistance,
                    heading: 0,
                    pitch: 0
                )
            )
        }

        Task {
            await providersStore.queryLocation(
                for: ProviderPointQueryRequest(
                    coordinate: MapCoordinate(coordinate),
                    region: MapRegion(region),
                    viewportSize: MapViewportSize(viewSize)
                ),
                isOfflineMapStyle: selectedMapStyle == 3
            )
        }
        showZoneInfo = true
    }

    private func providerRenderRequest(viewSize: CGSize) -> ProviderRenderRequest {
        ProviderRenderRequest(region: MapRegion(region), viewportSize: MapViewportSize(viewSize))
    }

    // MARK: - Saved Camera Bootstrap

    private static let onboardingStartCenter = CLLocationCoordinate2D(latitude: 48.7758, longitude: 9.1829)

    private static func savedDouble(_ key: String, fallback: Double) -> Double {
        let value = UserDefaults.standard.double(forKey: key)
        return value != 0 ? value : fallback
    }

    private static func initialSavedCenter() -> CLLocationCoordinate2D {
        guard UserDefaults.standard.bool(forKey: "hasCompletedOnboarding") else {
            return onboardingStartCenter
        }
        return CLLocationCoordinate2D(
            latitude: savedDouble("lastCameraLatitude", fallback: 51.1657),
            longitude: savedDouble("lastCameraLongitude", fallback: 10.4515)
        )
    }

    private static func initialSavedRegion() -> MKCoordinateRegion {
        let hasCompletedOnboarding = UserDefaults.standard.bool(forKey: "hasCompletedOnboarding")
        let span = hasCompletedOnboarding
            ? MKCoordinateSpan(
                latitudeDelta: savedDouble("lastCameraLatitudeDelta", fallback: 0.5),
                longitudeDelta: savedDouble("lastCameraLongitudeDelta", fallback: 0.5)
            )
            : MKCoordinateSpan(latitudeDelta: 0.5, longitudeDelta: 0.5)
        return MKCoordinateRegion(center: initialSavedCenter(), span: span)
    }

    private static func initialSavedCamera() -> MapCameraPosition {
        let hasCompletedOnboarding = UserDefaults.standard.bool(forKey: "hasCompletedOnboarding")
        let distance = hasCompletedOnboarding ? savedDouble("lastCameraDistance", fallback: 1000000) : 35000
        return .camera(
            MapCamera(
                centerCoordinate: initialSavedCenter(),
                distance: distance,
                heading: 0,
                pitch: 0
            )
        )
    }

    // MARK: - Offline Download UI

    @ViewBuilder
    private var centeredDownloadOrProgressView: some View {
        if let download = offlineMapStore.activeDownload {
            VStack {
                Spacer()
                if #available(iOS 26.0, *) {
                    HStack(spacing: 8) {
                        ProgressView(value: download.progress)
                            .frame(maxWidth: 120)
                        Text("\(Int(download.progress * 100))%")
                            .font(.dsCaption.weight(.medium))
                            .monospacedDigit()
                            .foregroundStyle(DS.Palette.secondaryInk)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .glassEffect()
                } else {
                    HStack(spacing: 8) {
                        ProgressView(value: download.progress)
                            .frame(maxWidth: 120)
                        Text("\(Int(download.progress * 100))%")
                            .font(.dsCaption.weight(.medium))
                            .monospacedDigit()
                            .foregroundStyle(DS.Palette.secondaryInk)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
                }
                Spacer()
            }
        } else if !offlineMapStore.isWithinDownloadedArea(region) {
            VStack {
                Spacer()
                Button {
                    Haptics.tap()
                    downloadAreaName = ""
                    showDownloadSheet = true
                } label: {
                    if #available(iOS 26.0, *) {
                        Text(NSLocalizedString("Download Visible Map", comment: "Download map area centered button"))
                            .font(.dsCaption.weight(.medium))
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .glassEffect()
                    } else {
                        Text(NSLocalizedString("Download Visible Map", comment: "Download map area centered button"))
                            .font(.dsCaption.weight(.medium))
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
                    }
                }
                .buttonStyle(.plain)
                Spacer()
            }
            .alert(
                NSLocalizedString("Download Area", comment: "Download area alert title"),
                isPresented: $showDownloadSheet
            ) {
                TextField(
                    NSLocalizedString("Area Name", comment: "Area name text field placeholder"),
                    text: $downloadAreaName
                )
                Button(NSLocalizedString("Download", comment: "Download button")) {
                    startDownload()
                }
                Button(NSLocalizedString("Cancel", comment: "Cancel button"), role: .cancel) {}
            } message: {
                Text(NSLocalizedString("Enter a name for this area", comment: "Download area alert message"))
            }
        }
    }

    private func startDownload() {
        let name = downloadAreaName.isEmpty
            ? NSLocalizedString("Unnamed Area", comment: "Default offline area name")
            : downloadAreaName

        let bounds = MLNCoordinateBounds(
            sw: CLLocationCoordinate2D(
                latitude: region.center.latitude - region.span.latitudeDelta / 2,
                longitude: region.center.longitude - region.span.longitudeDelta / 2
            ),
            ne: CLLocationCoordinate2D(
                latitude: region.center.latitude + region.span.latitudeDelta / 2,
                longitude: region.center.longitude + region.span.longitudeDelta / 2
            )
        )

        offlineMapStore.downloadRegion(name: name, bounds: bounds)
    }
}

// MARK: - Zone Info Sheet

/// The sheet shown after tapping the map. Built like the weather tab: the verdict leads, the
/// zones behind it follow as cards, the fine print sits at the bottom.
struct ZoneInfoSheet: View {
    let result: ZoneQueryResult?
    let coordinate: CLLocationCoordinate2D?
    let droneClass: DroneClass

    @Environment(\.openURL) private var openURL

    // The map clears its tapped location as soon as a swipe-down is committed, while the sheet
    // is still sliding out. Holding the last one keeps the content from collapsing on the way.
    @State private var heldCoordinate: CLLocationCoordinate2D?

    private var shownCoordinate: CLLocationCoordinate2D? {
        coordinate ?? heldCoordinate
    }

    /// Equatable stand-in for `coordinate`, to watch it for changes.
    private var coordinateKey: MapCoordinate? {
        coordinate.map { MapCoordinate($0) }
    }

    // Static rules-over-housing footnote for the countries that publish no residential geometry,
    // written for the pilot's own drone class. It matters most exactly when the verdict is
    // "clear": no data does not mean no rule.
    private var residentialNote: String? {
        guard let coordinate = shownCoordinate else { return nil }
        return ResidentialRuleNotes.note(for: MapCoordinate(coordinate), droneClass: droneClass)
    }

    /// The zones as the pilot sees them: one card per distinct zone. Providers sometimes list
    /// the same site more than once (a Natura 2000 area in both its bird and habitat datasets,
    /// a zone split into several polygons), and those would show as identical cards.
    private static func distinctFeatures(_ features: [ZoneFeature]) -> [ZoneFeature] {
        var seen = Set<ZoneCardKey>()
        return features.filter { seen.insert(ZoneCardKey(feature: $0)).inserted }
    }

    /// The zones that decide the verdict come first, then the usual category order.
    private var sortedFeatures: [ZoneFeature] {
        guard case .matches(let features, _) = result else { return [] }
        return Self.distinctFeatures(features).sorted { lhs, rhs in
            if lhs.restrictionLevel.severityRank != rhs.restrictionLevel.severityRank {
                return lhs.restrictionLevel.severityRank > rhs.restrictionLevel.severityRank
            }
            if lhs.category.displayPriority != rhs.category.displayPriority {
                return lhs.category.displayPriority < rhs.category.displayPriority
            }
            return lhs.id < rhs.id
        }
    }

    private var ceiling: Int? {
        guard case .matches(let features, _) = result else { return nil }
        return HeightCeiling.lowest(in: features)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DS.Space.section) {
                if let result {
                    hero(ZoneQueryPresentation.header(for: result), result: result)

                    if let shownCoordinate {
                        SpotWeatherSection(coordinate: shownCoordinate, ceiling: ceiling)
                    }

                    let note = showsResidentialNote(for: result) ? residentialNote : nil
                    if !sortedFeatures.isEmpty || note != nil {
                        notesSection(residentialNote: note)
                    }
                } else {
                    loadingView
                }
            }
            .padding(.horizontal, DS.Space.gutter)
            .padding(.top, 28)
            .padding(.bottom, 40)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        // No navigation bar and no close button: the sheet is dismissed by swiping it down,
        // so the verdict gets the full width and the top of the medium detent.
        .background(DS.Palette.canvas)
        .onChange(of: coordinateKey, initial: true) {
            if let coordinate { heldCoordinate = coordinate }
        }
        // The verdict can be felt as well as seen: a success, warning or error tap the moment
        // the answer for a spot arrives.
        .sensoryFeedback(trigger: verdictHapticKey) { _, _ in verdictHaptic }
    }

    // MARK: Hero

    /// The verdict over how many zones are here, then the badge with the tapped coordinates.
    /// For a real answer the zone cards below say what applies, so no explanation repeats it
    /// here; the states without an answer keep theirs, as it is the only text saying why.
    private func hero(_ presentation: ZoneResultHeaderPresentation, result: ZoneQueryResult) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            DisplayTitle(title: presentation.title, detail: zoneCountLine(result))

            HStack(spacing: 8) {
                badge(presentation)
                if let coordinate = shownCoordinate {
                    coordinateMenu(coordinate)
                        .font(.dsLabel.weight(.medium))
                        .lineLimit(1)
                }
            }

            // "Offline data": the answer comes from a downloaded dataset.
            if let subtitle = presentation.subtitle {
                InfoNote(text: subtitle, symbol: "arrow.down.circle")
            }

            if let message = presentation.message, !isAnswer(result) {
                Text(message)
                    .font(.dsBody)
                    .foregroundStyle(DS.Palette.secondaryInk)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .contentTransition(.opacity)
    }

    /// Changes once per spot and answer, so the haptic plays once when the result arrives.
    private var verdictHapticKey: String {
        guard let result, let shownCoordinate else { return "" }
        return "\(shownCoordinate.latitude),\(shownCoordinate.longitude)|\(verdictHapticName(result))"
    }

    private var verdictHaptic: SensoryFeedback? {
        guard let result else { return nil }
        switch result {
        case .clear: return .success
        case .matches(_, let assessment):
            switch assessment {
            case .allowed: return .success
            case .conditional: return .warning
            case .prohibited: return .error
            }
        case .nonAssessment, .unavailable: return .impact(weight: .light)
        }
    }

    private func verdictHapticName(_ result: ZoneQueryResult) -> String {
        switch result {
        case .clear: return "clear"
        case .matches(_, let assessment): return "matches-\(assessment)"
        case .nonAssessment: return "none"
        case .unavailable: return "unavailable"
        }
    }

    private func isAnswer(_ result: ZoneQueryResult) -> Bool {
        switch result {
        case .clear, .matches: return true
        case .nonAssessment, .unavailable: return false
        }
    }

    /// The filled badge for the three verdicts; other states keep their own glyph, tinted.
    private func badge(_ presentation: ZoneResultHeaderPresentation) -> VerdictBadge {
        switch presentation.iconName {
        case "checkmark": VerdictBadge(symbol: "checkmark.circle.fill", color: presentation.color)
        case "xmark": VerdictBadge(symbol: "xmark.octagon.fill", color: presentation.color)
        case "exclamationmark.triangle.fill": VerdictBadge(symbol: "exclamationmark.triangle.fill", color: presentation.color)
        default: VerdictBadge(symbol: presentation.iconName, color: presentation.color, filled: false)
        }
    }

    /// The secondary title line: how many zones the verdict is made of. Only for real answers.
    private func zoneCountLine(_ result: ZoneQueryResult) -> String? {
        switch result {
        case .clear:
            return NSLocalizedString("ZONE_COUNT_NONE", comment: "Second title line of a clear result: no geozones at the tapped spot")
        case .matches(let features, _):
            // Counts the cards below, so duplicates folded together count once.
            let count = Self.distinctFeatures(features).count
            return count == 1
                ? NSLocalizedString("ZONE_COUNT_ONE", comment: "Second title line: one geozone at the tapped spot")
                : String(format: NSLocalizedString("ZONE_COUNT_MANY %ld", comment: "Second title line: several geozones at the tapped spot"), count)
        case .nonAssessment, .unavailable:
            return nil
        }
    }

    private func coordinateMenu(_ coordinate: CLLocationCoordinate2D) -> some View {
        Menu {
            Button {
                openInAppleMaps(coordinate)
            } label: {
                Label(NSLocalizedString("Open in Apple Maps", comment: "Coordinate menu: show the tapped spot in Apple Maps"), systemImage: "map")
            }
            Button {
                if let url = Self.googleMapsURL(coordinate) { openURL(url) }
            } label: {
                Label(NSLocalizedString("Open in Google Maps", comment: "Coordinate menu: show the tapped spot in Google Maps"), systemImage: "globe")
            }
            Divider()
            Button {
                UIPasteboard.general.string = Self.decimal(coordinate)
                Haptics.success()
            } label: {
                Label(NSLocalizedString("Copy Coordinates", comment: "Coordinate menu: copy the tapped spot's coordinates"), systemImage: "doc.on.doc")
            }
        } label: {
            Text(Self.formatted(coordinate))
                .monospacedDigit()
                .foregroundStyle(DS.Palette.secondaryInk)
        }
        .accessibilityHint(NSLocalizedString("Opens the spot in a maps app or copies its coordinates", comment: "Accessibility hint of the coordinate menu"))
    }

    private func openInAppleMaps(_ coordinate: CLLocationCoordinate2D) {
        let mapItem: MKMapItem
        if #available(iOS 26.0, *) {
            mapItem = MKMapItem(location: CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude), address: nil)
        } else {
            mapItem = MKMapItem(placemark: MKPlacemark(coordinate: coordinate))
        }
        mapItem.name = Self.formatted(coordinate)
        mapItem.openInMaps()
    }

    /// Google's universal link: opens the Google Maps app when it is installed, the website
    /// otherwise, so no URL scheme has to be declared.
    private static func googleMapsURL(_ coordinate: CLLocationCoordinate2D) -> URL? {
        var components = URLComponents(string: "https://www.google.com/maps/search/")
        components?.queryItems = [
            URLQueryItem(name: "api", value: "1"),
            URLQueryItem(name: "query", value: decimal(coordinate)),
        ]
        return components?.url
    }

    /// Plain decimal degrees with a dot, the form other apps and websites accept.
    private static func decimal(_ coordinate: CLLocationCoordinate2D) -> String {
        String(format: "%.5f, %.5f", locale: Locale(identifier: "en_US_POSIX"), coordinate.latitude, coordinate.longitude)
    }

    private static func formatted(_ coordinate: CLLocationCoordinate2D) -> String {
        let style = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(5))
        let lat = "\(abs(coordinate.latitude).formatted(style))° \(coordinate.latitude >= 0 ? "N" : "S")"
        let lon = "\(abs(coordinate.longitude).formatted(style))° \(coordinate.longitude >= 0 ? "E" : "W")"
        return "\(lat), \(lon)"
    }

    // MARK: Zones

    /// Everything that applies here: the zones first, then the rules over housing for the
    /// countries that publish no residential geometry, as a card of the same kind.
    private func notesSection(residentialNote: String?) -> some View {
        DSSection(title: NSLocalizedString("ZONES_SECTION_TITLE", comment: "Section of the zone sheet listing the geozones and rules that apply at the tapped spot")) {
            VStack(spacing: DS.Space.stack) {
                // Positional identity: overlapping zones can share the same content-derived
                // feature.id, and a shared identity would mix up their state. The list is a
                // static snapshot, so the index is stable.
                ForEach(Array(sortedFeatures.enumerated()), id: \.offset) { _, feature in
                    ZoneCard(feature: feature)
                }

                if let residentialNote {
                    NoteCard(
                        symbol: "house",
                        title: NSLocalizedString("RESIDENTIAL_CARD_TITLE", comment: "Title of the card explaining the rules over residential areas"),
                        text: residentialNote
                    )
                }
            }
        }
    }

    // MARK: Footnote and states

    private func showsResidentialNote(for result: ZoneQueryResult) -> Bool {
        switch result {
        case .clear, .matches: return true
        // No usable answer was produced, so a footnote about it would be noise.
        case .nonAssessment, .unavailable: return false
        }
    }

    /// The sheet's shape while the spot is checked: title lines, the badge row (with the real
    /// coordinates, known already) and one zone card, so the answer lands without a jump.
    private var loadingView: some View {
        VStack(alignment: .leading, spacing: DS.Space.section) {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    SkeletonBlock(width: 250, height: 32, cornerRadius: 8)
                    SkeletonBlock(width: 140, height: 32, cornerRadius: 8)
                }
                .skeletonPulse()

                HStack(spacing: 10) {
                    SkeletonBlock(width: 22, height: 22, cornerRadius: 11)
                        .skeletonPulse()
                    if let shownCoordinate {
                        Text(Self.formatted(shownCoordinate))
                            .font(.dsLabel.weight(.medium))
                            .monospacedDigit()
                            .foregroundStyle(DS.Palette.secondaryInk)
                    }
                }
            }

            VStack(alignment: .leading, spacing: DS.Space.stack) {
                SkeletonBlock(width: 120, height: 20)
                    .padding(.horizontal, 4)
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 14) {
                        SkeletonBlock(width: 40, height: 40, cornerRadius: DS.Radius.icon)
                        VStack(alignment: .leading, spacing: 6) {
                            SkeletonBlock(width: 150, height: 15)
                            SkeletonBlock(width: 190, height: 12)
                        }
                    }
                    VStack(alignment: .leading, spacing: 7) {
                        SkeletonBlock(height: 12)
                        SkeletonBlock(height: 12)
                        SkeletonBlock(width: 180, height: 12)
                    }
                    Divider()
                    SkeletonBlock(width: 130, height: 12)
                }
                .padding(DS.Space.card)
                .frame(maxWidth: .infinity, alignment: .leading)
                .dsCard()
            }
            .skeletonPulse()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(NSLocalizedString("Checking this spot…", comment: "Loading state of the zone sheet"))
    }
}

// MARK: - Zone Card

/// One geozone at the tapped spot. The verdict lives once, in the sheet's header (the most
/// restrictive zone wins), so a card only says what the zone is and what it requires.
/// Everything a `ZoneCard` shows. Two features with the same key render as the same card, so
/// the sheet keeps only one of them.
private struct ZoneCardKey: Hashable {
    let category: ZoneCategory
    let level: FlightAssessmentOutcome
    let title: String
    let subtitle: String?
    let text: String?
    let note: String?
    let altitude: String?
    let legalReference: String?

    init(feature: ZoneFeature) {
        category = feature.category
        level = feature.restrictionLevel
        title = ZonePresentation.title(for: feature)
        subtitle = ZonePresentation.subtitle(for: feature)
        text = ZonePresentation.explanation(for: feature)?.trimmingCharacters(in: .whitespacesAndNewlines)
        note = feature.supplementaryNote?.trimmingCharacters(in: .whitespacesAndNewlines)
        altitude = ZonePresentation.formattedAltitude(for: feature)
        legalReference = feature.legalReference
    }
}

struct ZoneCard: View {
    let feature: ZoneFeature

    // Each provider's normalizer already localizes the known advisory strings, so the card
    // simply shows the source-declared text.
    private var restrictionText: String? {
        ZonePresentation.explanation(for: feature)?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // Class-dependent residential advice or a temporary restriction's time window: always
    // already localized, shown de-emphasized beneath the restriction.
    private var supplementaryInfo: String? {
        guard let note = feature.supplementaryNote?.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty else { return nil }
        return note
    }

    private var isTemporaryRestriction: Bool {
        switch feature.category {
        case .temporaryRestrictionActive, .temporaryRestrictionInactive: return true
        default: return false
        }
    }

    private var altitudeText: String? {
        ZonePresentation.formattedAltitude(for: feature)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header

            if let restrictionText {
                Text(restrictionText)
                    .font(.dsBody)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let supplementaryInfo {
                InfoNote(text: supplementaryInfo, symbol: isTemporaryRestriction ? "clock" : "person.badge.shield.checkmark")
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(isTemporaryRestriction
                        ? NSLocalizedString("ZONE_FEATURE_TIME_WINDOW", comment: "Temporary restriction time window label")
                        : NSLocalizedString("ZONE_FEATURE_DRONE_CLASS_RULE", comment: "Drone-class-specific rule label"))
                    .accessibilityValue(supplementaryInfo)
            }

            if altitudeText != nil || feature.legalReference != nil {
                Divider()
                facts
            }
        }
        .padding(DS.Space.card)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dsCard()
    }

    /// The icon takes the colour of this zone's own verdict, so a card reads the same way as
    /// the header above it.
    private var header: some View {
        HStack(alignment: .center, spacing: 14) {
            IconTile(
                symbol: ZonePresentation.iconName(for: feature.category),
                tint: feature.restrictionLevel.color
            )

            VStack(alignment: .leading, spacing: 2) {
                Text(ZonePresentation.title(for: feature))
                    .font(.dsCardTitle)
                    .fixedSize(horizontal: false, vertical: true)

                if let subtitle = ZonePresentation.subtitle(for: feature) {
                    Text(subtitle)
                        .font(.dsLabel)
                        .foregroundStyle(DS.Palette.secondaryInk)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    /// Altitude band and legal basis: short facts at the bottom of the card. A legal basis that
    /// links to its source looks like the other facts; links take no colour of their own.
    private var facts: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let altitudeText {
                Label(altitudeText, systemImage: "arrow.up.and.down")
                    .foregroundStyle(DS.Palette.secondaryInk)
                    .accessibilityLabel(NSLocalizedString("ZONE_FEATURE_ALTITUDE", comment: "Altitude label"))
                    .accessibilityValue(altitudeText)
            }

            if let legalReference = feature.legalReference {
                Group {
                    if let url = feature.legalReferenceURL {
                        Link(destination: url) {
                            Label(legalReference, systemImage: "book.closed")
                                .multilineTextAlignment(.leading)
                        }
                        .foregroundStyle(DS.Palette.secondaryInk)
                    } else {
                        Label(legalReference, systemImage: "book.closed")
                            .foregroundStyle(DS.Palette.secondaryInk)
                    }
                }
                .accessibilityLabel(NSLocalizedString("ZONE_FEATURE_LEGAL_REFERENCE", comment: "Legal reference label"))
                .accessibilityValue(legalReference)
            }
        }
        .font(.dsCaption)
    }
}

// MARK: - Note Card

/// A rule that applies at the spot without being a zone (what you may do over housing). Built
/// like a zone card, with a neutral icon because it carries no verdict of its own.
struct NoteCard: View {
    let symbol: String
    let title: String
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 14) {
                IconTile(symbol: symbol, tint: DS.Palette.secondaryInk)
                Text(title)
                    .font(.dsCardTitle)
                    .foregroundStyle(DS.Palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
            }

            Text(text)
                .font(.dsBody)
                .foregroundStyle(DS.Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(DS.Space.card)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dsCard()
    }
}

private func color(hex: String, opacity: Double) -> Color {
    let sanitized = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
    guard sanitized.count == 6, let value = UInt64(sanitized, radix: 16) else {
        return .red.opacity(opacity)
    }

    let red = Double((value & 0xFF0000) >> 16) / 255
    let green = Double((value & 0x00FF00) >> 8) / 255
    let blue = Double(value & 0x0000FF) / 255
    return Color(.sRGB, red: red, green: green, blue: blue, opacity: opacity)
}

// MARK: - Preview

#Preview {
    MapView()
        .environmentObject(DroneSettings())
        .environmentObject(LocationManager())
        .environmentObject(ProvidersStore(registrations: BuiltInProviders.all))
        .environmentObject(OfflineMapStore())
}

// Bridges to UIKit's `presentationControllerWillDismiss`, the only callback that fires when
// an interactive (swipe-down) sheet dismissal is committed rather than after its animation
// completes — which is what SwiftUI's `onDismiss` and the isPresented binding report. It
// installs itself as the sheet's delegate and forwards every other call to SwiftUI's own
// delegate, so standard dismissal behaviour is preserved.
private struct SheetInteractiveDismissDetector: UIViewControllerRepresentable {
    let onWillDismiss: () -> Void

    func makeUIViewController(context: Context) -> UIViewController {
        UIViewController()
    }

    func updateUIViewController(_ uiViewController: UIViewController, context: Context) {
        context.coordinator.onWillDismiss = onWillDismiss

        // Walk up to the presented controller that actually owns the sheet.
        var controller: UIViewController = uiViewController
        while let parent = controller.parent { controller = parent }
        guard let sheet = controller.sheetPresentationController else { return }
        if sheet.delegate !== context.coordinator {
            context.coordinator.forwardee = sheet.delegate
            sheet.delegate = context.coordinator
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(onWillDismiss: onWillDismiss)
    }

    final class Coordinator: NSObject, UISheetPresentationControllerDelegate {
        var onWillDismiss: () -> Void
        // Touched only on the main thread (set during updateUIViewController, read while
        // forwarding delegate calls), so the nonisolated overrides can reach it safely.
        nonisolated(unsafe) weak var forwardee: (any UIAdaptivePresentationControllerDelegate)?

        init(onWillDismiss: @escaping () -> Void) {
            self.onWillDismiss = onWillDismiss
        }

        // UIKit sends this as soon as a swipe-down starts, also when the finger lifts early and
        // the sheet springs back (overscrolling the content at the top does exactly that).
        // Clearing state here would strip the coordinate from a sheet that stays open, so wait
        // for the interaction to end and act only if the dismissal went through.
        func presentationControllerWillDismiss(_ presentationController: UIPresentationController) {
            forwardee?.presentationControllerWillDismiss?(presentationController)

            guard let transition = presentationController.presentedViewController.transitionCoordinator,
                  transition.isInteractive else {
                onWillDismiss()
                return
            }
            transition.notifyWhenInteractionChanges { [weak self] context in
                guard !context.isCancelled else { return }
                self?.onWillDismiss()
            }
        }

        // Forward every other delegate call to SwiftUI's original delegate so the sheet's
        // own dismissal handling (binding sync, onDismiss, interactive-dismiss policy) stays
        // intact.
        nonisolated override func responds(to aSelector: Selector!) -> Bool {
            super.responds(to: aSelector) || (forwardee?.responds(to: aSelector) ?? false)
        }

        nonisolated override func forwardingTarget(for aSelector: Selector!) -> Any? {
            if forwardee?.responds(to: aSelector) == true {
                return forwardee
            }
            return super.forwardingTarget(for: aSelector)
        }
    }
}

private extension MapRegion {
    init(_ region: MKCoordinateRegion) {
        self.init(
            center: MapCoordinate(region.center),
            latitudeDelta: region.span.latitudeDelta,
            longitudeDelta: region.span.longitudeDelta
        )
    }
}

private extension MapViewportSize {
    init(_ size: CGSize) {
        self.init(width: Int(size.width), height: Int(size.height))
    }
}
