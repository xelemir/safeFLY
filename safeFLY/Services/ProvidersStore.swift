//
//  ProvidersStore.swift
//  safeFLY
//

import Foundation
import Combine

struct ProviderRegistration {
    let provider: any GeospatialProvider
    let normalizer: any ZoneFeatureNormalizing
}

enum BuiltInProviders {
    static let all: [ProviderRegistration] = [
        ProviderRegistration(provider: DIPULProvider(), normalizer: DIPULZoneNormalizer()),
        ProviderRegistration(provider: DIPULOfflineProvider(), normalizer: DIPULOfflineZoneNormalizer()),
        ProviderRegistration(provider: FranceProvider(), normalizer: FranceZoneNormalizer()),
        ProviderRegistration(provider: SwitzerlandProvider(), normalizer: SwitzerlandZoneNormalizer()),
        // Czechia (ŘLP ČR DroneMap) ships its own nature, power, rail and road layers, so it needs
        // no EU nature backfill. Licence note: the ŘLP ČR terms restrict derived/public use; it is
        // registered at the owner's request, with the open question tracked outside the code.
        ProviderRegistration(provider: CzechProvider(), normalizer: CzechZoneNormalizer()),
        // Sweden (LFV Drönarkartan) is plain CC BY 4.0 per LFV's own product specification at
        // daim.lfv.se/echarts/dronechart/API/ ("For licence terms ... see the following Creative
        // Commons licence: creativecommons.org/licenses/by/4.0/"). No NC and no ND clause, so
        // attribution is the only obligation and nothing here rests on the app being free.
        ProviderRegistration(provider: BelgiumProvider(), normalizer: BelgiumZoneNormalizer()),
        ProviderRegistration(provider: DenmarkProvider(), normalizer: DenmarkZoneNormalizer()),
        ProviderRegistration(provider: FinlandProvider(), normalizer: FinlandZoneNormalizer()),
        // Norway (Luftfartstilsynet / dronesoner.no) fetches its static GeoJSON layers directly,
        // carrying its own nature reserves, so it needs no EU nature backfill.
        ProviderRegistration(provider: NorwayProvider(), normalizer: NorwayZoneNormalizer()),
        ProviderRegistration(provider: SwedenProvider(), normalizer: SwedenZoneNormalizer()),
        // Estonia, Iceland and Slovenia carry their own nature drone zones; Bulgaria, Ireland,
        // Latvia, Romania and Slovakia are backfilled by the EU layer below.
        ProviderRegistration(provider: EstoniaProvider(), normalizer: EstoniaZoneNormalizer()),
        ProviderRegistration(provider: IcelandProvider(), normalizer: IcelandZoneNormalizer()),
        ProviderRegistration(provider: SloveniaProvider(), normalizer: SloveniaZoneNormalizer()),
        ProviderRegistration(provider: BulgariaProvider(), normalizer: BulgariaZoneNormalizer()),
        ProviderRegistration(provider: IrelandProvider(), normalizer: IrelandZoneNormalizer()),
        ProviderRegistration(provider: LatviaProvider(), normalizer: LatviaZoneNormalizer()),
        ProviderRegistration(provider: RomaniaProvider(), normalizer: RomaniaZoneNormalizer()),
        ProviderRegistration(provider: SlovakiaProvider(), normalizer: SlovakiaZoneNormalizer()),
        // Spain (ENAIRE, live ArcGIS) and Cyprus (DCA, offline ED-269 file) carry no nature
        // reserves either; both are backfilled by the EU layer below.
        ProviderRegistration(provider: SpainProvider(), normalizer: SpainZoneNormalizer()),
        ProviderRegistration(provider: CyprusProvider(), normalizer: CyprusZoneNormalizer()),
        // The countries whose national feed carries no nature reserves, grouped at the bottom,
        // with the EU nature-reserve layer that backfills them placed last of all.
        ProviderRegistration(provider: AustriaProvider(), normalizer: AustriaZoneNormalizer()),
        ProviderRegistration(provider: NetherlandsProvider(), normalizer: NetherlandsZoneNormalizer()),
        ProviderRegistration(provider: LuxembourgProvider(), normalizer: LuxembourgZoneNormalizer()),
        // The EU nature-reserve layer, one independently-toggleable instance per backfilled country.
        ProviderRegistration(provider: ProtectedAreasProvider.austria(), normalizer: ProtectedAreasZoneNormalizer()),
        ProviderRegistration(provider: ProtectedAreasProvider.belgium(), normalizer: ProtectedAreasZoneNormalizer()),
        ProviderRegistration(provider: ProtectedAreasProvider.netherlands(), normalizer: ProtectedAreasZoneNormalizer()),
        ProviderRegistration(provider: ProtectedAreasProvider.sweden(), normalizer: ProtectedAreasZoneNormalizer()),
        ProviderRegistration(provider: ProtectedAreasProvider.ireland(), normalizer: ProtectedAreasZoneNormalizer()),
        ProviderRegistration(provider: ProtectedAreasProvider.bulgaria(), normalizer: ProtectedAreasZoneNormalizer()),
        ProviderRegistration(provider: ProtectedAreasProvider.slovakia(), normalizer: ProtectedAreasZoneNormalizer()),
        ProviderRegistration(provider: ProtectedAreasProvider.romania(), normalizer: ProtectedAreasZoneNormalizer()),
        ProviderRegistration(provider: ProtectedAreasProvider.latvia(), normalizer: ProtectedAreasZoneNormalizer()),
        ProviderRegistration(provider: ProtectedAreasProvider.spain(), normalizer: ProtectedAreasZoneNormalizer()),
        ProviderRegistration(provider: ProtectedAreasProvider.cyprus(), normalizer: ProtectedAreasZoneNormalizer())
    ]
}

@MainActor
final class ProvidersStore: ObservableObject {
    @Published private(set) var sessions: [ProviderSession]
    @Published private(set) var renderPayloads: [ProviderRenderPayload] = []
    @Published private(set) var zoneQueryResult: ZoneQueryResult?
    @Published private(set) var isLoading = false
    @Published private(set) var configurationRevision = 0
    // Flips once the launch-time status probe has answered (or had nothing to probe). The
    // launch screen waits on it so the map opens with real provider states, not "unknown".
    @Published private(set) var hasFinishedInitialStatusRefresh = false
    @Published var enabledProviderIDs: Set<String> {
        didSet {
            invalidateRenderGeneration()
            invalidateQueryGeneration()
            persistEnabledProviderIDs()
            clearZoneQueryResult()
            configurationRevision += 1
        }
    }

    private let enabledProvidersStorageKey = "providers.enabled"
    private var renderGeneration = 0
    private var queryGeneration = 0

    init(registrations: [ProviderRegistration]) {
        let sessions = registrations.map {
            ProviderSession(provider: $0.provider, normalizer: $0.normalizer, autoRefreshStatus: false)
        }

        self.sessions = sessions
        self.enabledProviderIDs = Self.loadEnabledProviderIDs(
            storageKey: "providers.enabled",
            providers: sessions.map { $0.provider }
        )

        Task {
            await refreshAllStatuses()
            hasFinishedInitialStatusRefresh = true
        }
    }

    // Providers that actually contribute to rendering/queries: switched on by the user.
    var enabledSessions: [ProviderSession] {
        sessions.filter { enabledProviderIDs.contains($0.provider.id) }
    }

    func isProviderEnabled(_ providerID: String) -> Bool {
        enabledProviderIDs.contains(providerID)
    }

    // Whether a provider actually contributes to the map and queries. Kept as a distinct
    // name because callers (coverage dim, search scope) ask "does this render?", which is
    // conceptually broader than the raw toggle even though they now coincide.
    func isProviderActive(_ providerID: String) -> Bool {
        isProviderEnabled(providerID)
    }

    func providerSession(for providerID: String) -> ProviderSession? {
        sessions.first { $0.provider.id == providerID }
    }

    // Condenses a country's providers into the single status shown on its settings row. Only
    // enabled providers count toward the roll-up (a disabled provider isn't "degraded", it
    // just isn't contributing); the worst of those wins so one failing layer pulls the
    // country off "Available".
    func countryStatus(for country: ProviderCountry) -> CountryProviderStatus {
        let countrySessions = country.providerIDs.compactMap { providerSession(for: $0) }

        let contributing = countrySessions.filter {
            enabledProviderIDs.contains($0.id)
        }

        guard !contributing.isEmpty else {
            return .off
        }

        // If we have both offline and online providers contributing for a country,
        // and the online one is unavailable but the offline one is available, we roll up
        // as degraded (partial offline coverage) instead of fully unavailable.
        let statuses = contributing.map(\.statusSnapshot.providerStatus)
        if statuses.contains(.available) && statuses.contains(.unavailable) {
            let hasAvailableOffline = contributing.contains { session in
                session.provider.downloadURL != nil && session.statusSnapshot.providerStatus == .available
            }
            let hasUnavailableOnline = contributing.contains { session in
                session.provider.downloadURL == nil && session.statusSnapshot.providerStatus == .unavailable
            }
            if hasAvailableOffline && hasUnavailableOnline {
                return .rollup(.degraded)
            }
        }

        let worst = contributing
            .map(\.statusSnapshot.providerStatus)
            .max { $0.severity < $1.severity } ?? .unknown
        return .rollup(worst)
    }

    func setProviderEnabled(_ providerID: String, isEnabled: Bool) {
        if isEnabled {
            let wasEnabled = enabledProviderIDs.contains(providerID)
            enabledProviderIDs.insert(providerID)
            // Probe a provider the moment it is turned on so its status reflects reality
            // instead of staying stale until the next app foreground. Download-backed
            // providers also refresh their local package immediately when it is due.
            if !wasEnabled {
                let session = providerSession(for: providerID)
                let provider = session?.provider
                // Live (online) providers have no local data to check, so reflect "available"
                // immediately rather than leaving the status "unknown" until the real probe
                // returns. The probe below then corrects it if a layer is actually down.
                if let session, let provider, provider.downloadURL == nil {
                    session.applyOptimisticAvailableStatus()
                    configurationRevision += 1
                }
                Task {
                    if let session, let provider, shouldRefreshDownloadableDataset(provider) {
                        try? await session.downloadPackage()
                        markConfigurationChanged()
                    }
                    await refreshStatus(for: providerID)
                }
            }
        } else {
            enabledProviderIDs.remove(providerID)
        }
    }

    func refreshAllStatuses(force: Bool = false) async {
        // Only probe enabled providers: a disabled provider is unused, so it must not
        // reach out to its backend or report a "last tried just now" status.
        let candidateSessions = enabledSessions
        let sessionsToRefresh = force ? candidateSessions : candidateSessions.filter { $0.needsStatusRefresh() }
        guard !sessionsToRefresh.isEmpty else {
            return
        }

        let jobs = sessionsToRefresh.map { $0.makeStatusRefreshJob() }
        let snapshotsByProviderID = await withTaskGroup(of: (String, ProviderStatusSnapshot).self, returning: [String: ProviderStatusSnapshot].self) { group in
            for job in jobs {
                group.addTask {
                    if job.supportsStatusRefresh {
                        let snapshot = await job.provider.refreshStatus()
                        return (job.providerID, snapshot)
                    }

                    return (job.providerID, job.fallbackSnapshot)
                }
            }

            var snapshots: [String: ProviderStatusSnapshot] = [:]
            for await (providerID, snapshot) in group {
                snapshots[providerID] = snapshot
            }
            return snapshots
        }

        for session in sessions {
            if let snapshot = snapshotsByProviderID[session.id] {
                session.applyStatusSnapshot(snapshot)
            }
        }

        configurationRevision += 1
    }

    // Keeps already-downloaded offline datasets (Netherlands, Austria, …) fresh without the
    // user noticing. Runs at most once per the provider's refresh interval, fully in the
    // background: each download is detached and replaces its provider's parsed data atomically,
    // so the map never flickers or blanks. Failures are silent and leave the existing local copy
    // in place. The only UI state it publishes is the refreshed package snapshot, so a settings
    // screen open at the time shows the new size and date instead of the pre-update ones.
    func refreshDownloadableDatasetsInBackground(now: Date = Date()) {
        // Respect provider enablement: disabled providers stay completely idle.
        for session in enabledSessions {
            let provider = session.provider

            if !shouldRefreshDownloadableDataset(provider, now: now) {
                continue
            }

            Task.detached(priority: .background) {
                // Silent: a failed refresh keeps the existing local dataset and is retried on
                // the next app open. The download stays off the main actor (it parses the whole
                // payload to validate it); only the snapshot re-read hops back.
                try? await provider.downloadData()
                await session.refreshPackageSnapshot()
            }
        }
    }

    // Eligibility + staleness gate for silent package refreshes (foreground re-enable and
    // app-activation background pass share the exact same policy).
    private func shouldRefreshDownloadableDataset(_ provider: any GeospatialProvider, now: Date = Date()) -> Bool {
        guard provider.downloadURL != nil,
              provider.isDataDownloaded || provider.autoDownloadsDataset else {
            return false
        }

        // Throttle on the local dataset timestamp itself so manual updates and silent updates
        // naturally share one source of truth.
        if let lastUpdated = provider.datasetLastUpdated,
           now.timeIntervalSince(lastUpdated) < provider.datasetRefreshInterval {
            return false
        }

        return true
    }

    func refreshStatus(for providerID: String) async {
        guard let session = providerSession(for: providerID) else {
            return
        }

        await session.refreshStatus()
        configurationRevision += 1
    }

    func refreshRenderPayloads(for request: ProviderRenderRequest) async {
        let generation = nextRenderGeneration()
        let enabledSessions = enabledSessions
        // Only render providers whose country is actually in view: no point requesting German
        // WMS tiles while looking at Paris.
        let renderOrderedSessions = Array(enabledSessions.reversed())
            .filter { $0.provider.intersects(request.region) }
        let renderingProviderIDs = Set(renderOrderedSessions.map { $0.id })

        // Clear payloads for everything not contributing this pass: disabled providers and
        // enabled-but-out-of-view ones.
        for session in sessions where !renderingProviderIDs.contains(session.id) {
            session.clearRenderPayloads()
        }

        let jobs = renderOrderedSessions.compactMap { session -> ProviderRenderJob? in
            let job = session.makeRenderJob(for: request)
            if job == nil {
                session.clearRenderPayloads()
            }
            return job
        }

        let payloadsByProviderID = await withTaskGroup(of: (String, [ProviderRenderPayload]).self, returning: [String: [ProviderRenderPayload]].self) { group in
            for job in jobs {
                group.addTask {
                    let payloads = await job.provider.renderPayloads(
                        for: job.request,
                        selectedDatasetIDs: job.selectedDatasetIDs,
                        status: job.statusSnapshot
                    )
                    return (job.providerID, payloads)
                }
            }

            var payloads: [String: [ProviderRenderPayload]] = [:]
            for await (providerID, providerPayloads) in group {
                payloads[providerID] = providerPayloads
            }
            return payloads
        }

        guard generation == renderGeneration else {
            return
        }

        for session in renderOrderedSessions {
            session.applyRenderPayloads(payloadsByProviderID[session.id] ?? [])
        }

        renderPayloads = renderOrderedSessions.flatMap { payloadsByProviderID[$0.id] ?? [] }
    }

    func queryLocation(for request: ProviderPointQueryRequest, isOfflineMapStyle: Bool = false) async {
        let generation = nextQueryGeneration()
        let enabledSessions = enabledSessions

        guard !enabledSessions.isEmpty else {
            isLoading = false
            zoneQueryResult = .nonAssessment(reason: .noEnabledLayers)
            return
        }

        isLoading = true
        zoneQueryResult = nil

        for session in sessions where !enabledProviderIDs.contains(session.provider.id) {
            session.clearZoneQueryResult()
        }

        let jobs = enabledSessions.compactMap { session -> ProviderQueryJob? in
            let job = session.makeQueryJob(for: request)
            if job == nil {
                session.applyNonAssessmentNoEnabledLayers()
            }
            return job
        }

        let outcomesByProviderID = await withTaskGroup(of: (String, ProviderQueryOutcome).self, returning: [String: ProviderQueryOutcome].self) { group in
            for job in jobs {
                group.addTask {
                    let outcome = await job.provider.query(
                        for: job.request,
                        selectedDatasetIDs: job.selectedDatasetIDs,
                        status: job.statusSnapshot
                    )
                    return (job.providerID, outcome)
                }
            }

            var outcomes: [String: ProviderQueryOutcome] = [:]
            for await (providerID, outcome) in group {
                outcomes[providerID] = outcome
            }
            return outcomes
        }

        guard generation == queryGeneration else {
            return
        }

        for session in enabledSessions {
            if let outcome = outcomesByProviderID[session.id] {
                session.applyQueryOutcome(outcome)
            }
        }

        zoneQueryResult = aggregateZoneQueryResult(from: enabledSessions, isOfflineMapStyle: isOfflineMapStyle)
        isLoading = false
    }

    func clearZoneQueryResult() {
        invalidateQueryGeneration()
        isLoading = false
        zoneQueryResult = nil
        sessions.forEach { $0.clearZoneQueryResult() }
    }

    func clearRenderPayloads() {
        invalidateRenderGeneration()
        renderPayloads = []
        sessions.forEach { $0.clearRenderPayloads() }
    }

    func markConfigurationChanged() {
        invalidateRenderGeneration()
        clearZoneQueryResult()
        configurationRevision += 1
    }

    private func aggregateZoneQueryResult(from sessions: [ProviderSession], isOfflineMapStyle: Bool) -> ZoneQueryResult {
        var matchedFeatures: [ZoneFeature] = []
        var firstUnavailableReason: UnavailableReason?
        var sawClearResult = false
        var sawOfflineClearResult = false
        var sawOnlineClearResult = false

        for session in sessions {
            guard let result = session.zoneQueryResult else {
                continue
            }

            switch result {
            case .matches(let features, _):
                matchedFeatures.append(contentsOf: features)
            case .unavailable(let reason):
                // A provider that simply doesn't cover this location has no jurisdiction
                // here, so it must not mask another provider's valid result (e.g. DIPUL
                // outside Germany while the Netherlands provider reports a clear location).
                if case .outsideCoverage = reason {
                    continue
                }
                if firstUnavailableReason == nil {
                    firstUnavailableReason = reason
                }
            case .clear:
                sawClearResult = true
                if session.provider.downloadURL != nil {
                    sawOfflineClearResult = true
                } else {
                    sawOnlineClearResult = true
                }
            case .nonAssessment:
                continue
            }
        }

        if !matchedFeatures.isEmpty {
            let sortedFeatures = matchedFeatures.deduplicatedByID().sortedByDisplayPriority()
            return .matches(
                features: sortedFeatures,
                assessment: ZoneAssessmentEvaluator.evaluate(features: sortedFeatures)
            )
        }

        // If we are on the offline map style, and have a clear result from an offline provider,
        // but did NOT get any clear result from an online provider (either because online is disabled,
        // or because request failed/no connection), we show the offline safety warning.
        if isOfflineMapStyle, sawOfflineClearResult, !sawOnlineClearResult {
            return .clear(reason: .offlineOnlyNoMatchingRestrictions)
        }

        if let firstUnavailableReason {
            return .unavailable(reason: firstUnavailableReason)
        }

        if sawClearResult {
            return .clear(reason: .noMatchingRestrictions)
        }

        return .nonAssessment(reason: .noEnabledLayers)
    }

    private func persistEnabledProviderIDs() {
        UserDefaults.standard.set(Array(enabledProviderIDs).sorted(), forKey: enabledProvidersStorageKey)
    }

    private func nextRenderGeneration() -> Int {
        renderGeneration += 1
        return renderGeneration
    }

    private func nextQueryGeneration() -> Int {
        queryGeneration += 1
        return queryGeneration
    }

    private func invalidateRenderGeneration() {
        renderGeneration += 1
    }

    private func invalidateQueryGeneration() {
        queryGeneration += 1
    }

    private static func loadEnabledProviderIDs(
        storageKey: String,
        providers: [any GeospatialProvider]
    ) -> Set<String> {
        if let savedProviderIDs = UserDefaults.standard.stringArray(forKey: storageKey) {
            return Set(savedProviderIDs)
        }

        // Only DFS DIPUL is enabled by default; every other provider is opt-in.
        return providers.map(\.id).contains(DIPULProvider.providerID)
            ? [DIPULProvider.providerID]
            : []
    }
}
