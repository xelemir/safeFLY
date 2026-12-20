//
//  SlovakiaService.swift
//  safeFLY
//
//  Slovak UAS geographical zones (zemepisné oblasti UAS) from the Dopravný úrad (Transport
//  Authority), https://letectvo.nsat.sk/bezpilotne-letectvo/zemepisne-oblasti-uas/ .
//
//  Source format: the authority publishes no map service, only one KML inside a ZIP whose file
//  name carries the publication date ("Aktuálne-19.11.2026.zip"). Each placemark's balloon is an
//  HTML table with bilingual (Slovak / English) rows: identifier, restriction text, validity and
//  height. Because of the ZIP, the KML, the dated URL and the HTML-in-description, the app does
//  not read it directly: the gruettecloud proxy (`?country=SK`) scrapes the current link daily,
//  converts the KML into the ED-269-like JSON decoded below (restriction enum, ED269Geometry
//  with real height limits, English + Slovak text, validity window) and drops temporary zones
//  that have already lapsed. The file is then cached and evaluated fully offline.
//
//  Licence: the zones are published by law. Act 143/1998 § 7a(12)-(13) makes the Transport
//  Authority responsible for making the zone information available on its website; every zone
//  is an official decision (rozhodnutie) of the ministry or the authority, and official decisions
//  and plain information are excluded from copyright (Act 185/2015 § 5 a, b). The page states no
//  reuse conditions; under Act 211/2000 § 21f(1) information published without conditions
//  carries a public licence. Credited as "Dopravný úrad".
//
//  Verified on 19 Dec 2026 against the file of 19.11.2026 (274 placemarks, 272 after dropping two
//  expired temporary zones, all single polygons, heights in m AGL except the temporary ones):
//    - 10 airport zones (folder CTR): RUAS00x-LZxxAD-D, 5 km circles, GND-120 m AGL, "specific
//      category only"; RUAS00x-LZxxCTR-D, the control zones, 30-120 m AGL, same text plus the
//      "atypical airspace" exception. Piešťany, Poprad and Žilina apply only during TWR hours.
//    - 86 Ministry of Defence zones RUAS013M-RUAS098M (Minister's decision 104/2026), GND-500 m
//      AGL: flight only with the ministry's prior consent and with Remote ID.
//    - 169 critical-entity zones RUAS100M-RUAS268M (decision 146/2026), GND-120 m AGL: flight
//      only with the prior authorisation of the critical entity.
//    - 5 protected-facility zones RUAS004M-RUAS008M (4 in Bratislava, 1 in Košice).
//    - 1 zone around Bojnice zoo (R00001D, conditional) and 1 prohibited circle around a defence
//      manufacturer near Sobrance (PUAS001-D). Only 1 of 272 zones is PROHIBITED.
//    - 0 nature zones: protected areas are not in the dataset (see the EU Natura 2000 backfill).
//  Every placemark is headed either "PODMIENENÁ PREVÁDZKA UAS / CONDITIONAL UAS OPERATION" or
//  "ZAKÁZANÁ PREVÁDZKA UAS / PROHIBITED UAS OPERATION"; the proxy maps those to
//  REQ_AUTHORISATION and PROHIBITED. There is no NO_RESTRICTION zone, so nothing is drawn green.
//
//  Law in brief: Slovakia applies Regulation (EU) 2019/947 with no national built-up-area rule.
//  On top: in control zones the open category is only allowed below 30 m AGL outside the 5 km
//  airport circle (or in "atypical airspace" next to buildings); and Act 543/2002 on nature
//  protection § 14(2)(d), § 15(2)(a) and § 16(2) require the nature authority's consent for any
//  aircraft flight below 300 m above the highest obstacle in areas of the 3rd to 5th protection
//  degree (national parks, nature reserves). A drone is an aircraft under Act 143/1998 § 2(b).
//

import Foundation

// MARK: - Proxy payload

nonisolated struct SKZoneFile: Decodable, Sendable {
    let features: [SKZoneRecord]
}

// One zone as the proxy writes it.
nonisolated struct SKZoneRecord: Decodable, Sendable {
    let identifier: String?
    let name: String?
    // KML folder path below the document, e.g. "Aktuálne/Stále/MOSR". Kept for diagnostics only:
    // folder names are editorial (the critical-entity zones sit in a "MOSR" subfolder although
    // the Ministry of Defence is not involved), so categories are not derived from it.
    let group: String?
    let restriction: String?
    let message: String?
    let messageSK: String?
    let validity: String?
    let validitySK: String?
    let startDateTime: String?
    let endDateTime: String?
    let geometry: [ED269Geometry]
}

// A parsed zone with everything the render/query path needs precomputed.
nonisolated struct SKZoneFeature: Sendable {
    let identifier: String?
    let name: String?
    let category: ZoneCategory
    let verdict: FlightAssessmentOutcome
    let message: String?
    let validity: String?
    let validFrom: Date?
    let validUntil: Date?
    let lowerLimit: AltitudeLimit?
    let upperLimit: AltitudeLimit?
    let geometry: [ED269Geometry]

    var stableID: String { identifier ?? name ?? "zone" }
    var boundingBox: BoundingBox? { geometry.boundingBox }
    func contains(_ coordinate: MapCoordinate) -> Bool { geometry.contains(coordinate) }
}

struct SlovakiaFeatureInfoRecord: ProviderRawRecord {
    let identifier: String?
    let name: String?
    let category: ZoneCategory
    let verdict: FlightAssessmentOutcome
    let message: String?
    let validity: String?
    let validFrom: Date?
    let validUntil: Date?
    let lowerLimit: AltitudeLimit?
    let upperLimit: AltitudeLimit?

    nonisolated var providerID: String { SlovakiaProvider.providerID }
}

// MARK: - Provider

final class SlovakiaProvider: ED269DownloadableProvider, @unchecked Sendable {
    nonisolated static let providerID = "slovakia"

    nonisolated let id = SlovakiaProvider.providerID
    nonisolated var displayName: String {
        NSLocalizedString("Dopravný úrad", comment: "Slovakia provider display name (Transport Authority)")
    }
    nonisolated var attributionName: String { "Dopravný úrad" }
    nonisolated let capabilities = ProviderCapabilities(
        supportsRendering: true,
        supportsQuerying: true,
        supportsStatusRefresh: true
    )

    let dataset = ED269DownloadableDataset<SKZoneFeature>(
        fileName: "svk_uas_zones.json",
        remoteURL: URL(string: "https://gruettecloud.com/safefly/download-json?country=SK")!,
        parse: SlovakiaProvider.parse
    )

    nonisolated private static let datasetID = "airspace.restricted-zones"

    nonisolated var datasets: [ProviderDataset] {
        [
            ProviderDataset(
                id: SlovakiaProvider.datasetID,
                presentation: localizedProviderPresentation(title: "Restricted Zones", groupTitle: "Airspace"),
                capabilities: ProviderDatasetCapabilities(supportsRendering: true, supportsQuerying: true),
                isSelectedByDefault: true
            )
        ]
    }

    // Exact outline, not a bounding box: Slovakia's box would spill into Austria, Czechia,
    // Poland, Hungary and Ukraine.
    nonisolated var coverage: CountryCoverage? { CountryBoundaries.slovakia }

    nonisolated func intersects(_ region: MapRegion) -> Bool {
        CountryBoundaries.slovakia.intersects(region)
    }

    nonisolated var referenceLinks: [ProviderReferenceLink] {
        [
            ProviderReferenceLink(
                title: "Bezpilotné letectvo - Dopravný úrad",
                url: URL(string: "https://letectvo.nsat.sk/bezpilotne-letectvo/")!
            ),
            ProviderReferenceLink(
                title: "Zemepisné oblasti UAS (KML)",
                url: URL(string: "https://letectvo.nsat.sk/bezpilotne-letectvo/zemepisne-oblasti-uas/")!
            )
        ]
    }

    nonisolated private static func parse(_ data: Data) throws -> [SKZoneFeature] {
        let file = try JSONDecoder().decode(SKZoneFile.self, from: ed269StrippedJSONData(data))
        return file.features.compactMap { record in
            guard !record.geometry.isEmpty else { return nil }
            let validFrom = SlovakiaZoneNormalizer.date(from: record.startDateTime)
            let validUntil = SlovakiaZoneNormalizer.date(from: record.endDateTime)
            let limits = SlovakiaZoneNormalizer.altitudeLimits(record.geometry.first)
            return SKZoneFeature(
                identifier: record.identifier,
                name: record.name,
                category: SlovakiaZoneNormalizer.determineCategory(
                    identifier: record.identifier,
                    message: record.message,
                    messageSK: record.messageSK,
                    hasValidityWindow: validFrom != nil || validUntil != nil
                ),
                verdict: SlovakiaZoneNormalizer.verdict(for: record.restriction),
                message: record.message,
                validity: record.validity,
                validFrom: validFrom,
                validUntil: validUntil,
                lowerLimit: limits.lower,
                upperLimit: limits.upper,
                geometry: record.geometry
            )
        }
    }

    nonisolated func refreshStatus() async -> ProviderStatusSnapshot {
        let status: ProviderAvailabilityStatus = dataset.isDownloaded ? .available : .downloadRequired
        return ProviderStatusSnapshot(
            providerStatus: status,
            datasetStatuses: [SlovakiaProvider.datasetID: status],
            brokenLayerIDs: [],
            refreshedAt: Date()
        )
    }

    nonisolated func renderPayloads(
        for request: ProviderRenderRequest,
        selectedDatasetIDs: Set<String>,
        status: ProviderStatusSnapshot
    ) async -> [ProviderRenderPayload] {
        guard dataset.isDownloaded, selectedDatasetIDs.contains(SlovakiaProvider.datasetID) else { return [] }

        var payloads: [ProviderRenderPayload] = []
        // One instant for the whole pass, so a temporary zone is judged once.
        let now = Date()
        for zone in await dataset.features {
            if let bbox = zone.boundingBox, !bbox.intersects(request.region) { continue }
            let state = SlovakiaZoneNormalizer.temporaryState(
                category: zone.category, verdict: zone.verdict,
                start: zone.validFrom, end: zone.validUntil, now: now
            )
            guard let style = ED269RenderStyle.forVerdict(state.verdict) else { continue }

            for ring in zone.geometry.renderRings() {
                payloads.append(.polygon(PolygonRenderPayload(
                    id: "\(id).\(zone.stableID).\(payloads.count)",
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
        guard CountryBoundaries.slovakia.contains(request.coordinate) else {
            return .unavailable(reason: .outsideCoverage)
        }
        guard dataset.isDownloaded, selectedDatasetIDs.contains(SlovakiaProvider.datasetID) else {
            return .unavailable(reason: .providerNoData)
        }

        let coordinate = request.coordinate
        let now = Date()
        let matches = await dataset.features
            .filter { zone in
                if let bbox = zone.boundingBox, !bbox.contains(coordinate) { return false }
                return zone.contains(coordinate)
            }
            .map { zone -> SlovakiaFeatureInfoRecord in
                let state = SlovakiaZoneNormalizer.temporaryState(
                    category: zone.category, verdict: zone.verdict,
                    start: zone.validFrom, end: zone.validUntil, now: now
                )
                return SlovakiaFeatureInfoRecord(
                    identifier: zone.identifier,
                    name: zone.name,
                    category: state.category,
                    verdict: state.verdict,
                    message: zone.message,
                    validity: zone.validity,
                    validFrom: zone.validFrom,
                    validUntil: zone.validUntil,
                    lowerLimit: zone.lowerLimit,
                    upperLimit: zone.upperLimit
                )
            }

        return matches.isEmpty ? .noMatches : .matches(records: matches.map { $0 as any ProviderRawRecord })
    }
}

// MARK: - Normalizer

struct SlovakiaZoneNormalizer: ZoneFeatureNormalizing, Sendable {
    nonisolated func normalize(records: [any ProviderRawRecord]) -> [ZoneFeature] {
        records.compactMap { record in
            guard let sk = record as? SlovakiaFeatureInfoRecord else { return nil }
            return normalize(sk)
        }
    }

    nonisolated private func normalize(_ record: SlovakiaFeatureInfoRecord) -> ZoneFeature {
        // The English half of the source's bilingual restriction text is specific and accurate
        // for every zone in the file (e.g. "Flight permitted only with the prior authorization of
        // the critical entity."), so it is shown verbatim and machine-translated like other
        // providers' raw text. Only an empty one falls back to a localized generic note.
        let message = record.message?.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasMessage = message?.isEmpty == false
        let restriction = hasMessage
            ? message
            : NSLocalizedString("RESTRICTED_ZONE_CHECK", comment: "Slovakia fallback message")

        // Codes like "RUAS120M" are both name and identifier; airports and control zones carry a
        // real name ("Letisko Košice", "CTR Košice") with the code as their type.
        let name = record.name?.trimmingCharacters(in: .whitespacesAndNewlines)
        let identifier = record.identifier?.trimmingCharacters(in: .whitespacesAndNewlines)

        return ZoneFeature(
            category: record.category,
            restrictionLevel: record.verdict,
            name: (name?.isEmpty == false) ? name : identifier,
            sourceDeclaredType: identifier,
            sourceDeclaredRestriction: restriction,
            lowerLimit: record.lowerLimit,
            upperLimit: record.upperLimit,
            legalReference: nil,
            source: SourceProvenance(providerID: record.providerID, sourceLayerID: SlovakiaProvider.providerID),
            restrictionSourceLanguage: hasMessage ? "en" : nil,
            supplementaryNote: SlovakiaZoneNormalizer.supplementaryNote(for: record)
        )
    }

    // Only when a zone applies goes beneath the source text, no extra localized commentary.
    nonisolated static func supplementaryNote(for record: SlovakiaFeatureInfoRecord) -> String? {
        var lines: [String] = []
        // The CTRs of Piešťany, Poprad and Žilina only apply while the tower is open; the source
        // states it in the validity cell, which nothing else in the app surfaces.
        if let validity = record.validity, validity.contains("TWR") {
            lines.append(NSLocalizedString("SK.NOTE.TWR_HOURS", comment: "Slovakia: zone only active during tower hours"))
        }
        if let window = validityNote(start: record.validFrom, end: record.validUntil) {
            lines.append(window)
        }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    // Standard ED-269 restriction enum (written by the proxy from the KML header row) → verdict.
    // Unknown values stay conditional: never green when the source did not say so.
    nonisolated static func verdict(for restriction: String?) -> FlightAssessmentOutcome {
        switch restriction {
        case "PROHIBITED":
            return .prohibited
        case "NO_RESTRICTION":
            return .allowed
        default:
            return .conditional
        }
    }

    // Category from the identifier scheme and the authority named in the restriction text,
    // both consistent across the whole file (checked 19 Dec 2026):
    //   RUAS00x-LZxxAD-D   5 km airport circles (5)            → airport
    //   RUAS00x-LZxxCTR-D  control zones (5)                    → controlZone
    //   a validity window  temporary zones (PUAS01xxM)          → temporaryRestrictionActive
    //   "Ministry of Defence" / "Ministerstva obrany" (86)      → militaryInstallation
    //   everything else: critical entities (169), protected facilities (5), Bojnice zoo and a
    //   defence manufacturer (1 each), none of which has a matching app category → restrictedArea
    nonisolated static func determineCategory(
        identifier: String?,
        message: String?,
        messageSK: String?,
        hasValidityWindow: Bool
    ) -> ZoneCategory {
        let id = (identifier ?? "").uppercased()
        if id.hasSuffix("AD-D"), id.contains("-LZ") {
            return .airport
        }
        if id.hasSuffix("CTR-D"), id.contains("-LZ") {
            return .controlZone
        }
        if hasValidityWindow {
            return .temporaryRestrictionActive
        }
        let english = (message ?? "").lowercased()
        let slovak = (messageSK ?? "").lowercased()
        if english.contains("ministry of defence") || slovak.contains("ministerstva obrany") {
            return .militaryInstallation
        }
        return .restrictedArea
    }

    // A temporary zone is only in force inside its window. The proxy already drops lapsed ones,
    // but a file can sit on the phone for days, and zones are announced ahead of time: outside
    // the window the zone drops to the inactive category and a conditional verdict instead of
    // showing a red no-fly. Same rule as SwedenZoneNormalizer.temporaryState.
    nonisolated static func temporaryState(
        category: ZoneCategory,
        verdict: FlightAssessmentOutcome,
        start: Date?,
        end: Date?,
        now: Date
    ) -> (category: ZoneCategory, verdict: FlightAssessmentOutcome) {
        guard case .temporaryRestrictionActive = category else { return (category, verdict) }
        if let start, now < start { return (.temporaryRestrictionInactive, .conditional) }
        if let end, now > end { return (.temporaryRestrictionInactive, .conditional) }
        return (.temporaryRestrictionActive, verdict)
    }

    // When a temporary zone applies, in Slovak local time to match the published decision.
    nonisolated static func validityNote(start: Date?, end: Date?) -> String? {
        guard let start, let end else { return nil }

        let bratislava = TimeZone(identifier: "Europe/Bratislava")
        let dateTime = DateFormatter()
        dateTime.dateStyle = .medium
        dateTime.timeStyle = .short
        dateTime.timeZone = bratislava

        var calendar = Calendar(identifier: .gregorian)
        if let bratislava { calendar.timeZone = bratislava }

        let endText: String
        if calendar.isDate(start, inSameDayAs: end) {
            let timeOnly = DateFormatter()
            timeOnly.dateStyle = .none
            timeOnly.timeStyle = .short
            timeOnly.timeZone = bratislava
            endText = timeOnly.string(from: end)
        } else {
            endText = dateTime.string(from: end)
        }

        return String(
            format: NSLocalizedString("SK.TEMP.WINDOW", comment: "Slovakia temporary zone validity window"),
            dateTime.string(from: start), endText
        )
    }

    // ISO 8601 with offset, as the proxy writes it ("2026-11-23T12:00:00+01:00").
    nonisolated static func date(from string: String?) -> Date? {
        guard let string, !string.isEmpty else { return nil }
        return ISO8601DateFormatter().date(from: string)
    }

    // Vertical extent with its real unit. The shared ED269 helper assumes metres, but the
    // temporary zones are published in feet AMSL ("GND - 2500ft AMSL"). A 0 lower limit is the
    // ground and is not shown; the control zones start at 30 m AGL, which is the rule itself
    // (open-category flight below 30 m), so that one is surfaced.
    nonisolated static func altitudeLimits(_ geometry: ED269Geometry?) -> (upper: AltitudeLimit?, lower: AltitudeLimit?) {
        guard let geometry else { return (nil, nil) }
        let unit = geometry.uomDimensions?.uppercased() == "FT" ? "ft" : "m"

        var upper: AltitudeLimit?
        if let value = geometry.upperLimit, value > 0, value < 99_999 {
            upper = AltitudeLimit(value: String(Int(value)), unit: unit, reference: geometry.upperVerticalReference ?? "AGL")
        }
        var lower: AltitudeLimit?
        if let value = geometry.lowerLimit, value > 0 {
            lower = AltitudeLimit(value: String(Int(value)), unit: unit, reference: geometry.lowerVerticalReference ?? "AGL")
        }
        return (upper, lower)
    }
}
