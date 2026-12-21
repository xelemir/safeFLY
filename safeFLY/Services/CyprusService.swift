//
//  CyprusService.swift
//  safeFLY
//
//  Cyprus drone geo-zones: the ED-269 file the Department of Civil Aviation (DCA, Τμήμα
//  Πολιτικής Αεροπορίας) publishes on https://drones.gov.cy/geo-zones-file/ under ministerial
//  decree 190/2024 (as amended; the current zone list is from decree 217/2026 of 30 Apr 2026,
//  which also lifted the March 2026 nationwide drone ban). Operators are required by law to load
//  this file into their drone's geo-awareness system.
//
//  Downloaded from the gruettecloud proxy (`?country=CY`): the file URL is date-stamped
//  (".../2026/04/CYP_GeoZones_30_04_26.json") and the public page kept linking the superseded
//  May 2025 file after the April 2026 one was uploaded, so neither a fixed URL nor the page link
//  stays current. The server job (safefly_jobs.py, CY) picks the newest `CYP_GeoZones_*.json`
//  from the site's public media list, validates it and serves it unchanged.
//
//  Licence: none stated; the site footer reads "All Rights Reserved". Free, attributed reuse
//  of a file the law tells every operator to download; written confirmation still to be asked
//  of the DCA (info@drones.gov.cy). Attribution: "DCA Cyprus".
//
//  Verified 21 Dec 2026 against "CYPZoneVersion 30-04-2026":
//  - 143 features, one geometry each: 81 Circle, 62 Polygon, all 0-120 m AGL, all permanent.
//  - restriction: 112 REQ_AUTHORISATION, 31 PROHIBITED. reason: 122 SENSITIVE, 17 PRIVACY,
//    4 AIR_TRAFFIC. No nature zones (the EU Natura 2000 layer backfills those).
//  - Texts are Greek only, drawn from about a dozen fixed sentences, so they are mapped to
//    localized notes (see `CyprusZoneNormalizer.note`); anything unrecognised is shown as-is,
//    marked Greek for the provider-note translation.
//  - Two National Guard bans carry their validity only in the text ("από 01/01/2026 έως και
//    30/06/2026"), while `applicability` claims permanent. The dates are parsed from the text
//    and the zone disappears once the window has passed (both had by Dec 2026).
//  - 42 National Guard zones warn that electronic counter-drone measures may operate and could
//    bring the drone down; that warning is always surfaced.
//
//  Law summary: EU 2019/947 applies. The UK Sovereign Base Areas (Akrotiri, Dhekelia) and the
//  north are outside this dataset; the SBAs set their own drone rules.
//

import Foundation

// MARK: - Raw file model

nonisolated struct CYZoneAuthority: Decodable, Sendable {
    let name: String?
    let email: String?
    let phone: String?
}

nonisolated struct CYFeature: Decodable, Sendable {
    let identifier: String?
    let name: String?
    let restriction: String?
    let reason: [String]?
    let message: String?
    let zoneAuthority: [CYZoneAuthority]?
    let geometry: [ED269Geometry]?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        identifier = try? c.decodeIfPresent(String.self, forKey: .identifier)
        name = try? c.decodeIfPresent(String.self, forKey: .name)
        restriction = try? c.decodeIfPresent(String.self, forKey: .restriction)
        if let list = try? c.decodeIfPresent([String].self, forKey: .reason) {
            reason = list
        } else {
            reason = (try? c.decodeIfPresent(String.self, forKey: .reason)).flatMap { $0.map { [$0] } }
        }
        message = try? c.decodeIfPresent(String.self, forKey: .message)
        zoneAuthority = try? c.decodeIfPresent([CYZoneAuthority].self, forKey: .zoneAuthority)
        geometry = try? c.decodeIfPresent([ED269Geometry].self, forKey: .geometry)
    }

    private enum CodingKeys: String, CodingKey {
        case identifier, name, restriction, reason, message, zoneAuthority, geometry
    }
}

nonisolated struct CYZoneFile: Decodable, Sendable {
    let features: [CYFeature]
}

nonisolated struct CYZone: Sendable {
    let identifier: String
    let name: String?
    let message: String?
    let authority: CYZoneAuthority?
    let geometry: [ED269Geometry]
    let boundingBox: BoundingBox?
    let verdict: FlightAssessmentOutcome
    let category: ZoneCategory
    let validFrom: Date?
    let validUntil: Date?

    func contains(_ coordinate: MapCoordinate) -> Bool { geometry.contains(coordinate) }

    func isActive(at date: Date) -> Bool {
        if let validUntil, date > validUntil { return false }
        if let validFrom, date < validFrom { return false }
        return true
    }
}

struct CyprusFeatureInfoRecord: ProviderRawRecord {
    let identifier: String
    let name: String?
    let note: String
    let noteLanguage: String?
    let supplementary: String?
    let verdict: FlightAssessmentOutcome
    let category: ZoneCategory

    nonisolated var providerID: String { CyprusProvider.providerID }
}

// MARK: - Provider

final class CyprusProvider: ED269DownloadableProvider, @unchecked Sendable {
    nonisolated static let providerID = "cyprus"
    nonisolated static let datasetID = "airspace.uas-zones"

    nonisolated let id = CyprusProvider.providerID
    nonisolated var displayName: String {
        NSLocalizedString("DCA Cyprus", comment: "Cyprus provider display name")
    }
    nonisolated var attributionName: String { "DCA Cyprus" }
    nonisolated let capabilities = ProviderCapabilities(
        supportsRendering: true,
        supportsQuerying: true,
        supportsStatusRefresh: true
    )

    let dataset = ED269DownloadableDataset<CYZone>(
        fileName: "cyp_uas_zones.json",
        remoteURL: URL(string: "https://gruettecloud.com/safefly/download-json?country=CY")!,
        parse: CyprusProvider.parse
    )

    nonisolated var datasets: [ProviderDataset] {
        [
            ProviderDataset(
                id: CyprusProvider.datasetID,
                presentation: localizedProviderPresentation(title: "UAS Geographical Zones", groupTitle: "Airspace"),
                capabilities: ProviderDatasetCapabilities(supportsRendering: true, supportsQuerying: true),
                isSelectedByDefault: true
            )
        ]
    }

    nonisolated var coverage: CountryCoverage? { CountryBoundaries.cyprus }

    nonisolated func intersects(_ region: MapRegion) -> Bool {
        CountryBoundaries.cyprus.intersects(region)
    }

    nonisolated var referenceLinks: [ProviderReferenceLink] {
        [
            ProviderReferenceLink(title: "Geo-zones | drones.gov.cy", url: URL(string: "https://drones.gov.cy/geo-zones-about/")!),
            ProviderReferenceLink(title: "Geo-zones file", url: URL(string: "https://drones.gov.cy/geo-zones-file/")!)
        ]
    }

    nonisolated private static func parse(_ data: Data) throws -> [CYZone] {
        let file = try JSONDecoder().decode(CYZoneFile.self, from: ed269StrippedJSONData(data))
        let zones = file.features.compactMap(CyprusZoneNormalizer.zone(from:))
        guard !zones.isEmpty else {
            throw NSError(domain: "Cyprus", code: 1, userInfo: [NSLocalizedDescriptionKey: "No Cyprus UAS zones in payload"])
        }
        return zones
    }

    nonisolated func refreshStatus() async -> ProviderStatusSnapshot {
        let status: ProviderAvailabilityStatus = dataset.isDownloaded ? .available : .downloadRequired
        return ProviderStatusSnapshot(
            providerStatus: status,
            datasetStatuses: [CyprusProvider.datasetID: status],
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
              selectedDatasetIDs.contains(CyprusProvider.datasetID) else { return [] }

        let now = Date()
        var payloads: [ProviderRenderPayload] = []
        for zone in await dataset.features {
            guard zone.isActive(at: now),
                  let style = ED269RenderStyle.forVerdict(zone.verdict) else { continue }
            if let bbox = zone.boundingBox, !bbox.intersects(request.region) { continue }
            for ring in zone.geometry.renderRings() {
                payloads.append(.polygon(PolygonRenderPayload(
                    id: "\(id).\(zone.identifier).\(payloads.count)",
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
        let coordinate = request.coordinate
        guard CountryBoundaries.cyprus.contains(coordinate) else {
            return .unavailable(reason: .outsideCoverage)
        }
        guard dataset.isDownloaded,
              selectedDatasetIDs.contains(CyprusProvider.datasetID) else {
            return .unavailable(reason: .providerNoData)
        }

        let now = Date()
        let matches = await dataset.features
            .filter { zone in
                guard zone.isActive(at: now) else { return false }
                if let bbox = zone.boundingBox, !bbox.contains(coordinate) { return false }
                return zone.contains(coordinate)
            }
            .map(CyprusZoneNormalizer.record(for:))

        return matches.isEmpty ? .noMatches : .matches(records: matches.map { $0 as any ProviderRawRecord })
    }
}

// MARK: - Normalizer

struct CyprusZoneNormalizer: ZoneFeatureNormalizing, Sendable {
    nonisolated func normalize(records: [any ProviderRawRecord]) -> [ZoneFeature] {
        records.compactMap { record in
            guard let cy = record as? CyprusFeatureInfoRecord else { return nil }
            return ZoneFeature(
                category: cy.category,
                restrictionLevel: cy.verdict,
                name: cy.name,
                sourceDeclaredType: cy.identifier,
                sourceDeclaredRestriction: cy.note,
                lowerLimit: nil,
                upperLimit: nil,
                legalReference: nil,
                source: SourceProvenance(providerID: cy.providerID, sourceLayerID: CyprusProvider.providerID),
                restrictionSourceLanguage: cy.noteLanguage,
                supplementaryNote: cy.supplementary
            )
        }
    }

    nonisolated static func zone(from feature: CYFeature) -> CYZone? {
        let geometry = feature.geometry ?? []
        guard !geometry.isEmpty else { return nil }
        // Every zone spans the whole open-category band (0-120 m AGL); a floor above it would
        // not affect an open-category flight.
        if let floor = geometry.first?.lowerLimit, floor > 120 { return nil }

        let window = validityWindow(in: feature.message)
        return CYZone(
            identifier: feature.identifier ?? feature.name ?? UUID().uuidString,
            name: feature.name?.trimmingCharacters(in: .whitespacesAndNewlines),
            message: feature.message?.trimmingCharacters(in: .whitespacesAndNewlines),
            authority: feature.zoneAuthority?.first,
            geometry: geometry,
            boundingBox: geometry.boundingBox,
            verdict: verdict(for: feature.restriction),
            category: category(authority: feature.zoneAuthority?.first?.name, reason: feature.reason?.first),
            validFrom: window?.start,
            validUntil: window?.end
        )
    }

    nonisolated static func verdict(for restriction: String?) -> FlightAssessmentOutcome {
        switch (restriction ?? "").uppercased() {
        case "PROHIBITED": return .prohibited
        case "NO_RESTRICTION": return .allowed
        default: return .conditional  // REQ_AUTHORISATION, CONDITIONAL, anything unknown
        }
    }

    // The zone authority says what the site is more reliably than the (often coded) name.
    nonisolated private static let authorities: [(match: String, english: String, category: ZoneCategory)] = [
        ("Ηλεκτρισμού", "Electricity Authority of Cyprus (EAC)", .powerPlant),
        ("Εθνική Φρουρά", "National Guard", .militaryInstallation),
        ("Αστυνομία", "Cyprus Police", .policeProperty),
        ("ΥΠΕΞ", "Ministry of Foreign Affairs", .diplomaticMission),
        ("ΟΚΥπΥ", "State Health Services Organisation (OKYpY)", .hospital),
        ("Λιμένων", "Cyprus Ports Authority", .shippingInstallation),
        ("Πολιτικής Αεροπορίας", "Department of Civil Aviation", .airport),
        ("Φυλακών", "Department of Prisons", .prison),
        ("CYTA", "CYTA", .industrialInstallation),
        ("Προέδρου Βουλής", "Guard of the President of the House", .securityAuthority),
        ("Προεδρική Φρουρά", "Presidential Guard", .securityAuthority)
    ]

    nonisolated private static func authorityEntry(_ name: String?) -> (english: String, category: ZoneCategory)? {
        guard let name else { return nil }
        return authorities.first { name.contains($0.match) }.map { ($0.english, $0.category) }
    }

    nonisolated static func category(authority: String?, reason: String?) -> ZoneCategory {
        if let entry = authorityEntry(authority) { return entry.category }
        return (reason ?? "").uppercased() == "AIR_TRAFFIC" ? .airport : .restrictedArea
    }

    nonisolated static func record(for zone: CYZone) -> CyprusFeatureInfoRecord {
        let note = note(for: zone)
        var extras: [String] = []
        if let window = windowNote(zone) { extras.append(window) }
        let contact = [zone.authority?.email, zone.authority?.phone]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if !contact.isEmpty {
            extras.append(String(
                format: NSLocalizedString("RO.CONTACT", comment: "Zone contact details"),
                contact.joined(separator: ", ")
            ))
        }
        return CyprusFeatureInfoRecord(
            identifier: zone.identifier,
            name: zone.name,
            note: note.text,
            noteLanguage: note.language,
            supplementary: extras.isEmpty ? nil : extras.joined(separator: "\n"),
            verdict: zone.verdict,
            category: zone.category
        )
    }

    // The DCA's Greek sentences, mapped to localized notes. Unrecognised text is returned as-is
    // and marked Greek ("el") so the on-device provider-note translation can take over.
    nonisolated static func note(for zone: CYZone) -> (text: String, language: String?) {
        let message = zone.message ?? ""
        var parts: [String] = []

        if message.contains("Απαγορεύονται") {
            parts.append(NSLocalizedString("BE.NOTE.PROHIBITED", comment: "Drone flights are prohibited in this zone"))
        } else if message.contains("έγκρισης του Διαχειριστή") {
            parts.append(NSLocalizedString("CY.MSG.OPERATOR_APPROVAL", comment: "Cyprus: only with the site operator's approval"))
        } else if message.contains("όρους πρόσβασης") {
            parts.append(NSLocalizedString("CY.MSG.ACCESS_CONDITIONS", comment: "Cyprus: access conditions published on drones.gov.cy"))
        } else if message.contains("άδεια") {
            let authority = authorityEntry(zone.authority?.name)?.english
                ?? zone.authority?.name
                ?? "DCA"
            parts.append(String(
                format: NSLocalizedString("CY.MSG.PERMIT", comment: "Cyprus: special permission from an authority"),
                authority
            ))
        }

        // Application lead time: "τουλάχιστον 1 βδομάδα" / "τουλάχιστον 2 βδομάδες".
        if !parts.isEmpty,
           let match = message.firstMatch(of: /τουλάχιστον\s+(\d+)\s+βδομ/),
           let weeks = Int(match.1) {
            parts.append(String(
                format: NSLocalizedString("BG.MSG.LEAD_DAYS", comment: "Apply at least N days before the flight"),
                String(weeks * 7)
            ))
        }

        if message.contains("αντίμετρα") {
            parts.append(NSLocalizedString("CY.MSG.COUNTER_UAS", comment: "Cyprus: counter-drone systems may bring the drone down"))
        }

        if parts.isEmpty {
            return message.isEmpty
                ? (NSLocalizedString("CY.MSG.ACCESS_CONDITIONS", comment: "Cyprus: access conditions published on drones.gov.cy"), nil)
                : (message, "el")
        }
        return (parts.joined(separator: " "), nil)
    }

    // "από 01/01/2026 έως και 30/06/2026": the ban runs from the start of the first day to the
    // end of the last one, Cyprus time.
    nonisolated static func validityWindow(in message: String?) -> (start: Date, end: Date)? {
        guard let message,
              let match = message.firstMatch(of: /από\s+(\d{1,2})\/(\d{1,2})\/(\d{4})\s+έως(?:\s+και)?\s+(\d{1,2})\/(\d{1,2})\/(\d{4})/) else {
            return nil
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Nicosia") ?? .current
        func day(_ d: Substring, _ m: Substring, _ y: Substring) -> Date? {
            guard let d = Int(d), let m = Int(m), let y = Int(y) else { return nil }
            return calendar.date(from: DateComponents(year: y, month: m, day: d))
        }
        guard let start = day(match.1, match.2, match.3),
              let lastDay = day(match.4, match.5, match.6),
              let end = calendar.date(byAdding: DateComponents(day: 1, second: -1), to: lastDay) else {
            return nil
        }
        return (start, end)
    }

    nonisolated private static func windowNote(_ zone: CYZone) -> String? {
        guard let start = zone.validFrom, let end = zone.validUntil else { return nil }
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        formatter.timeZone = TimeZone(identifier: "Asia/Nicosia")
        return String(
            format: NSLocalizedString("SE.TEMP.WINDOW", comment: "Temporary restriction validity window"),
            formatter.string(from: start), formatter.string(from: end)
        )
    }
}
