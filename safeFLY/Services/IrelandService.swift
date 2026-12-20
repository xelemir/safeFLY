//
//  IrelandService.swift
//  safeFLY
//
//  Ireland drone geo-zones: the Irish Aviation Authority (IAA) UAS geographical zones, the
//  dataset Aeronautical Notice U.04 ("Direction on UAS Geographical Zones", issued under
//  Art. 15(1)(a) of Regulation (EU) 2019/947 and S.I. 266/2019) makes binding. Published as one
//  GeoJSON FeatureCollection with ED-318 style properties at
//  https://www.iaa.ie/general-aviation/drones/uas-geographic-zones.
//
//  Why a proxy: the file URL is date-stamped and carries a changing CMS token
//  (".../20261208_uas_zones_ireland_v1.geojson?sfvrsn=f9d5eff3_277"; a new one per U.04 issue),
//  and the raw file is 7.4 MB because coordinates have 15 decimals. The gruettecloud daily job
//  finds the current link, validates it and serves the same GeoJSON with coordinates rounded to
//  6 decimals (1.5 MB) at `?country=IE`. The structure is the IAA's own, untouched.
//
//  Licence: none stated on the file or page. The data is published under the 2019/947 Art. 15
//  duty to make zones publicly available in a common digital format, and the AIP (ENR 5.3.1)
//  and U.04 both point to the download for the public. The iaa.ie disclaimer only excludes
//  liability. Attribution: "Irish Aviation Authority".
//
//  Verified 19 Dec 2026 against issue "20261208_UAS_Zones_Ireland_V1" (U.04 issue 30.27):
//    - 80 features, all MultiPolygon (WGS84), one zoneAuthority each.
//    - `type` (ED-318's restriction field): 72 REQ_AUTHORIZATION, 7 CONDITIONAL, 1 NO_RESTRICTION,
//      0 PROHIBITED. `variant`: 73 COMMON, 7 CUSTOMIZED (the 7 CONDITIONAL model-flying
//      exemption zones). `reason` is a plain string here (not an array): 45 AIR_TRAFFIC,
//      28 SENSITIVE, 7 OTHER. No NATURE zones at all.
//    - Vertical limits live in `geometry.layer` (ft, lower AGL, upper mostly AMSL), not in
//      properties.
//    - 4 zones carry `limitedApplicability` windows (T1 Aviva Stadium event days, T30 Garda
//      operation Dublin Castle, T52_A/B UAS testing).
//
//  Law summary (details and sources in the integration notes): EU 2019/947 applies; the national
//  S.I. 24/2023 (IAA UAS (Drones) Order) adds enforcement, privacy and accident reporting but no
//  territorial rules, so housing is the EU A1/A2/A3 baseline only. National parks (NPWS) and OPW
//  heritage sites ban or permit-gate drones as landowners; none of that is in this dataset.
//

import Foundation

struct IrelandFeatureInfoRecord: ProviderRawRecord {
    let identifier: String?
    let name: String?
    let sourceType: String?
    let message: String?
    let verdict: FlightAssessmentOutcome
    let category: ZoneCategory
    let lowerLimit: AltitudeLimit?
    let upperLimit: AltitudeLimit?
    let authority: String?
    // The applicability window that is current, or else the next one; nil for permanent zones.
    let window: IEWindow?

    nonisolated var providerID: String { IrelandProvider.providerID }
}

nonisolated struct IEWindow: Sendable {
    let start: Date
    let end: Date
}

// One zone with all regulatory interpretation done at parse time, so render and query only
// check the clock (temporary zones) and the geometry.
nonisolated struct IEZone: Sendable {
    let identifier: String?
    let name: String?
    let sourceType: String?
    let message: String?
    let verdict: FlightAssessmentOutcome
    let category: ZoneCategory
    let lowerLimit: AltitudeLimit?
    let upperLimit: AltitudeLimit?
    let authority: String?
    let windows: [IEWindow]
    let geometry: [ED269Geometry]
    let boundingBox: BoundingBox?

    func contains(_ coordinate: MapCoordinate) -> Bool { geometry.contains(coordinate) }
}

// `reason` is a bare string in the IAA file but an array in ED-318 proper; accept both.
nonisolated struct IELooseStrings: Decodable, Sendable {
    let values: [String]

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let single = try? container.decode(String.self) {
            values = [single]
        } else {
            values = (try? container.decode([String].self)) ?? []
        }
    }
}

nonisolated struct IEZoneAuthority: Decodable, Sendable {
    let name: String?
    let service: String?
    let email: String?
    let phone: String?
}

nonisolated struct IEApplicability: Decodable, Sendable {
    let startDateTime: String?
    let endDateTime: String?
}

nonisolated struct IEZoneProperties: Decodable, Sendable {
    let identifier: String?
    let name: String?
    let type: String?
    let variant: String?
    let restrictionConditions: String?
    let reason: IELooseStrings?
    let otherReasonInfo: String?
    let message: String?
    let zoneAuthority: [IEZoneAuthority]?
    let limitedApplicability: [IEApplicability]?
}

// The vertical extent, carried on the geometry object next to `type`/`coordinates`.
nonisolated struct IEGeometryLayer: Decodable, Sendable {
    struct Layer: Decodable, Sendable {
        let lower: Double?
        let lowerReference: String?
        let upper: Double?
        let upperReference: String?
        let uom: String?
    }

    let layer: Layer?
}

nonisolated struct IEFeature: Decodable, Sendable {
    let properties: IEZoneProperties
    let geometry: [ED269Geometry]
    let layer: IEGeometryLayer.Layer?

    private enum CodingKeys: String, CodingKey { case properties, geometry }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        properties = try c.decode(IEZoneProperties.self, forKey: .properties)
        // The same geometry object decoded twice: once through the shared GeoJSON bridge for the
        // rings, once for the IAA's `layer` extension the bridge does not read.
        geometry = (try? c.decodeIfPresent(GeoJSONGeometry.self, forKey: .geometry))?.ed269 ?? []
        layer = (try? c.decodeIfPresent(IEGeometryLayer.self, forKey: .geometry))?.layer
    }
}

nonisolated struct IEZoneFile: Decodable, Sendable {
    let features: [IEFeature]
}

final class IrelandProvider: ED269DownloadableProvider, @unchecked Sendable {
    nonisolated static let providerID = "ireland"
    nonisolated static let datasetID = "airspace.uas-zones"

    nonisolated let id = IrelandProvider.providerID
    nonisolated var displayName: String {
        NSLocalizedString("IAA", comment: "Ireland provider display name")
    }
    nonisolated var attributionName: String { "Irish Aviation Authority" }
    nonisolated let capabilities = ProviderCapabilities(
        supportsRendering: true,
        supportsQuerying: true,
        supportsStatusRefresh: true
    )

    let dataset = ED269DownloadableDataset<IEZone>(
        fileName: "irl_uas_zones.json",
        remoteURL: URL(string: "https://gruettecloud.com/safefly/download-json?country=IE")!,
        parse: IrelandProvider.parse
    )

    nonisolated var datasets: [ProviderDataset] {
        [
            ProviderDataset(
                id: IrelandProvider.datasetID,
                presentation: localizedProviderPresentation(title: "UAS Geographical Zones", groupTitle: "Airspace"),
                capabilities: ProviderDatasetCapabilities(supportsRendering: true, supportsQuerying: true),
                isSelectedByDefault: true
            )
        ]
    }

    // Republic of Ireland only: Northern Ireland is UK airspace with CAA rules, so a bounding
    // box would wrongly claim it.
    nonisolated var coverage: CountryCoverage? { CountryBoundaries.ireland }

    nonisolated func intersects(_ region: MapRegion) -> Bool {
        CountryBoundaries.ireland.intersects(region)
    }

    nonisolated var referenceLinks: [ProviderReferenceLink] {
        [
            ProviderReferenceLink(
                title: "Drones | Irish Aviation Authority",
                url: URL(string: "https://www.iaa.ie/general-aviation/drones")!
            ),
            ProviderReferenceLink(
                title: "UAS Geographic Zones | Irish Aviation Authority",
                url: URL(string: "https://www.iaa.ie/general-aviation/drones/uas-geographic-zones")!
            )
        ]
    }

    nonisolated private static func parse(_ data: Data) throws -> [IEZone] {
        let file = try JSONDecoder().decode(IEZoneFile.self, from: ed269StrippedJSONData(data))
        let zones = file.features.compactMap(IrelandZoneNormalizer.zone(from:))
        // A file that decodes but yields no zones must not replace a good local copy.
        guard !zones.isEmpty else {
            throw NSError(domain: "IrelandProvider", code: 1, userInfo: [NSLocalizedDescriptionKey: "No zones in dataset"])
        }
        return zones
    }

    nonisolated func refreshStatus() async -> ProviderStatusSnapshot {
        let status: ProviderAvailabilityStatus = dataset.isDownloaded ? .available : .downloadRequired
        return ProviderStatusSnapshot(
            providerStatus: status,
            datasetStatuses: [IrelandProvider.datasetID: status],
            brokenLayerIDs: [],
            refreshedAt: Date()
        )
    }

    nonisolated func renderPayloads(
        for request: ProviderRenderRequest,
        selectedDatasetIDs: Set<String>,
        status: ProviderStatusSnapshot
    ) async -> [ProviderRenderPayload] {
        guard dataset.isDownloaded,
              selectedDatasetIDs.contains(IrelandProvider.datasetID) else { return [] }

        var payloads: [ProviderRenderPayload] = []
        // One instant for the whole pass, so a temporary zone is judged consistently.
        let now = Date()
        for zone in await dataset.features {
            if let bbox = zone.boundingBox, !bbox.intersects(request.region) { continue }
            guard let state = IrelandZoneNormalizer.temporaryState(of: zone, now: now),
                  let style = ED269RenderStyle.forVerdict(state.verdict) else { continue }

            for ring in zone.geometry.renderRings() {
                payloads.append(.polygon(PolygonRenderPayload(
                    id: "\(id).\(zone.identifier ?? "zone").\(payloads.count)",
                    coordinates: ring,
                    fillColorHex: style.fillColor,
                    fillOpacity: style.fillOpacity,
                    strokeColorHex: style.strokeColor,
                    strokeOpacity: style.strokeOpacity,
                    lineWidth: style.lineWidth
                )))
            }
        }
        return payloads
    }

    nonisolated func query(
        for request: ProviderPointQueryRequest,
        selectedDatasetIDs: Set<String>,
        status: ProviderStatusSnapshot
    ) async -> ProviderQueryOutcome {
        guard CountryBoundaries.ireland.contains(request.coordinate) else {
            return .unavailable(reason: .outsideCoverage)
        }
        guard dataset.isDownloaded,
              selectedDatasetIDs.contains(IrelandProvider.datasetID) else {
            return .unavailable(reason: .providerNoData)
        }

        let coordinate = request.coordinate
        let now = Date()
        let matches = await dataset.features.compactMap { zone -> IrelandFeatureInfoRecord? in
            if let bbox = zone.boundingBox, !bbox.contains(coordinate) { return nil }
            guard let state = IrelandZoneNormalizer.temporaryState(of: zone, now: now),
                  zone.contains(coordinate) else { return nil }
            return IrelandFeatureInfoRecord(
                identifier: zone.identifier,
                name: zone.name,
                sourceType: zone.sourceType,
                message: zone.message,
                verdict: state.verdict,
                category: state.category,
                lowerLimit: zone.lowerLimit,
                upperLimit: zone.upperLimit,
                authority: zone.authority,
                window: state.window
            )
        }

        return matches.isEmpty ? .noMatches : .matches(records: matches.map { $0 as any ProviderRawRecord })
    }
}

struct IrelandZoneNormalizer: ZoneFeatureNormalizing, Sendable {
    nonisolated func normalize(records: [any ProviderRawRecord]) -> [ZoneFeature] {
        records.compactMap { record in
            guard let ie = record as? IrelandFeatureInfoRecord else { return nil }

            // The IAA's own English message is specific (height caps, who may apply, lead times),
            // so it is shown as published; a localized note only stands in when it is missing.
            let advisory = ie.message ?? IrelandZoneNormalizer.fallbackNote(for: ie.verdict)
            // Only the time window goes beneath the IAA's text: no extra localized commentary.
            let notes = [ie.window.map { IrelandZoneNormalizer.windowNote($0) }].compactMap { $0 }

            return ZoneFeature(
                category: ie.category,
                restrictionLevel: ie.verdict,
                name: ie.name ?? ie.identifier,
                sourceDeclaredType: ie.sourceType,
                sourceDeclaredRestriction: advisory,
                lowerLimit: ie.lowerLimit,
                upperLimit: ie.upperLimit,
                legalReference: ie.identifier,
                legalReferenceURL: URL(string: "https://www.iaa.ie/general-aviation/drones/uas-geographic-zones"),
                source: SourceProvenance(providerID: ie.providerID, sourceLayerID: IrelandProvider.providerID),
                restrictionSourceLanguage: ie.message == nil ? nil : "en",
                supplementaryNote: notes.isEmpty ? nil : notes.joined(separator: "\n")
            )
        }
    }

    // MARK: Parse-time interpretation

    nonisolated static func zone(from feature: IEFeature) -> IEZone? {
        let geometry = feature.geometry
        guard !geometry.isEmpty else { return nil }
        let p = feature.properties
        let name = clean(p.name)
        let authority = p.zoneAuthority?.first
        let windows = (p.limitedApplicability ?? []).compactMap { entry -> IEWindow? in
            guard let start = date(entry.startDateTime), let end = date(entry.endDateTime), end > start else { return nil }
            return IEWindow(start: start, end: end)
        }
        let limits = altitudeLimits(feature.layer)

        return IEZone(
            identifier: clean(p.identifier),
            name: name,
            sourceType: p.type,
            message: clean(p.message),
            verdict: verdict(for: p.type),
            category: category(
                name: name,
                reasons: p.reason?.values ?? [],
                otherReasonInfo: p.otherReasonInfo,
                variant: p.variant,
                authorityName: authority?.name
            ),
            lowerLimit: limits.lower,
            upperLimit: limits.upper,
            authority: authorityText(authority),
            windows: windows,
            geometry: geometry,
            boundingBox: geometry.boundingBox
        )
    }

    // ED-318 restriction type → verdict. The IAA spells authorisation with a Z; both spellings
    // are accepted. In this dataset REQ_AUTHORIZATION covers the CTR red/amber/green and terrain
    // zones, prisons, barracks and event zones: some allow open-category flight below a height
    // cap (green 90 m, amber 15 to 30 m), others only specific-category flights with the zone
    // authority's approval. Neither is a blanket ban and neither is free flight, so conditional;
    // the IAA message (shown verbatim) states which. The only NO_RESTRICTION zone (U104 Coonagh)
    // is an aerodrome information area that asks pilots to coordinate but needs no permission.
    nonisolated static func verdict(for type: String?) -> FlightAssessmentOutcome {
        switch type {
        case "PROHIBITED":
            return .prohibited
        case "NO_RESTRICTION":
            return .allowed
        case "REQ_AUTHORIZATION", "REQ_AUTHORISATION", "CONDITIONAL":
            return .conditional
        default:
            return .conditional
        }
    }

    // Category from the fields that proved reliable in the 80-zone file: the exemption marker,
    // the authority name and plain-English zone names. Reason codes alone are too coarse (U3
    // Royal Hospital Kilmainham, a museum, and T52 UAS testing are both AIR_TRAFFIC), so
    // AIR_TRAFFIC zones without an aviation word in the name stay generic.
    nonisolated static func category(
        name: String?,
        reasons: [String],
        otherReasonInfo: String?,
        variant: String?,
        authorityName: String?
    ) -> ZoneCategory {
        let text = (name ?? "").lowercased()
        let auth = (authorityName ?? "").lowercased()
        let other = (otherReasonInfo ?? "").lowercased()

        // The 7 CUSTOMIZED / "Exemption Zone" entries are model-flying club fields that relax
        // the surrounding zone for model aircraft (or MACI members) only.
        if other.contains("exemption") || variant == "CUSTOMIZED" {
            return .modelFlyingField
        }
        // 9 zones: name says prison (Cork, Mountjoy, Limerick, Arbour Hill, Cloverhill,
        // Castlerea), or the Irish Prison Service is the authority (Portlaoise, Loughan House,
        // Shelton Abbey). IPS Headquarters is an office, not a prison.
        if text.contains("prison") || (auth.contains("irish prison service") && !text.contains("headquarters")) {
            return .prison
        }
        // Defence Forces authority (Air Corps danger areas EID1/5/6/13/14, Curragh camp, Custume
        // Barracks) or a barracks/military name (Cathal Brugha Barracks has AirNav as authority).
        // Casement Aerodrome is military too but is an aerodrome zone, so it is matched by name
        // below instead (its authority is AirNav Ireland).
        if auth.contains("defence forces") || text.contains("barracks") || text.contains("military") {
            return .militaryInstallation
        }
        if text.contains("control zone") || text.contains("(ctr)") || text.contains(" ctr") {
            return .controlZone
        }
        if text.contains("airport") {
            return .airport
        }
        if text.contains("aerodrome") || text.contains("airfie") || text.contains("airfield") {
            return .aerodrome
        }
        if text.contains("distillery") {
            return .industrialInstallation
        }
        if auth.contains("garda") {
            return .policeProperty
        }
        if reasons.contains("NATURE") {
            return .natureReserve
        }
        // Phoenix Park, Currency Centre, EIR15/EIR23, IPS HQ/BSD, Tuam, Kilmainham, UAS testing.
        return .restrictedArea
    }

    // A zone with `limitedApplicability` only restricts inside its windows. Inside one: the
    // active temporary category with the source verdict. Before or between windows: inactive and
    // conditional (as Sweden and Germany do), so it is not drawn as a live restriction weeks
    // early. Once every window has ended the zone no longer applies at all and is dropped (nil):
    // the IAA leaves past event zones such as T1 Aviva Stadium in the file until the next issue.
    nonisolated static func temporaryState(
        of zone: IEZone,
        now: Date
    ) -> (category: ZoneCategory, verdict: FlightAssessmentOutcome, window: IEWindow?)? {
        guard !zone.windows.isEmpty else { return (zone.category, zone.verdict, nil) }
        if let current = zone.windows.first(where: { $0.start <= now && now <= $0.end }) {
            return (.temporaryRestrictionActive, zone.verdict, current)
        }
        let upcoming = zone.windows.filter { $0.start > now }.min { $0.start < $1.start }
        guard let upcoming else { return nil }
        return (.temporaryRestrictionInactive, .conditional, upcoming)
    }

    // MARK: Helpers

    // Vertical extent from the geometry's `layer`, in its own unit (ft in every IE zone). A
    // ground-level floor is left out, as the presentation layer drops 0 anyway.
    nonisolated static func altitudeLimits(_ layer: IEGeometryLayer.Layer?) -> (upper: AltitudeLimit?, lower: AltitudeLimit?) {
        guard let layer else { return (nil, nil) }
        let unit = (layer.uom ?? "ft").lowercased() == "m" ? "m" : "ft"

        var upper: AltitudeLimit?
        if let value = layer.upper, value > 0, value < 99_999 {
            upper = AltitudeLimit(value: String(Int(value)), unit: unit, reference: layer.upperReference ?? "AMSL")
        }
        var lower: AltitudeLimit?
        if let value = layer.lower, value > 0 {
            lower = AltitudeLimit(value: String(Int(value)), unit: unit, reference: layer.lowerReference ?? "AGL")
        }
        return (upper, lower)
    }

    // "AirNav Ireland (Cork ATC), suaairspace@airnav.ie": who to ask, as the zone publishes it.
    nonisolated static func authorityText(_ authority: IEZoneAuthority?) -> String? {
        guard let authority, let name = clean(authority.name) else { return nil }
        var text = name
        if let service = clean(authority.service), service != name {
            text += " (\(service))"
        }
        if let contact = clean(authority.email) ?? clean(authority.phone) {
            text += ", \(contact)"
        }
        return text
    }

    // Shown in Irish local time, matching how the IAA and its NOTAMs state local events.
    nonisolated static func windowNote(_ window: IEWindow) -> String {
        let dublin = TimeZone(identifier: "Europe/Dublin")
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        formatter.timeZone = dublin
        return String(
            format: NSLocalizedString("IE.TEMP.WINDOW", comment: "Ireland: temporary zone validity window"),
            formatter.string(from: window.start), formatter.string(from: window.end)
        )
    }

    nonisolated static func fallbackNote(for verdict: FlightAssessmentOutcome) -> String {
        switch verdict {
        case .prohibited:
            return NSLocalizedString("IE.NOTE.PROHIBITED", comment: "Ireland advisory: prohibited zone")
        case .conditional:
            return NSLocalizedString("IE.NOTE.REQ_AUTHORISATION", comment: "Ireland advisory: authorisation required")
        case .allowed:
            return NSLocalizedString("IE.NOTE.NO_RESTRICTION", comment: "Ireland advisory: information zone")
        }
    }

    // The file contains names with embedded line breaks and stray leading spaces
    // ("Shannon Control\nZone (CTR)", " Shannon Control Zone CTR - Terrain 1").
    nonisolated static func clean(_ text: String?) -> String? {
        guard let text else { return nil }
        let collapsed = text
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        return collapsed.isEmpty ? nil : collapsed
    }

    nonisolated static func date(_ text: String?) -> Date? {
        guard let text else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        if let date = formatter.date(from: text) { return date }
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: text)
    }
}
