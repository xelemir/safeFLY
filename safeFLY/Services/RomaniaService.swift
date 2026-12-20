//
//  RomaniaService.swift
//  safeFLY
//
//  Romania drone geo-zones from ROMATSA, the Romanian air navigation service provider, as
//  published on its official drone page https://flightplan.romatsa.ro/init/drones/index:
//
//  - "UAS (restricted and restrictable) geographical zones":
//    https://flightplan.romatsa.ro/init/static/zone_restrictionate_uav.json, a GeoServer GeoJSON
//    FeatureCollection (EPSG:4326). Verified 19 Dec 2026: 1,272 Polygon features (2.17 MB,
//    timeStamp 2026-12-09), properties `zone_id` ("RZ 1001"), `lower_lim`, `upper_lim`,
//    `contact` and `status`. `status` is "RESTRICTED" on every single feature, so the verdict
//    and the kind of zone are read from the `contact` text, which names who grants access
//    (counts below).
//  - "Restricted_zones_by_NOTAM": the WFS layer `carto:restrictii_notam_pt_uav`, 171 NOTAM
//    polygons drawn from item E's real coordinates (not Q-line circles), each with a validity
//    window (`dfrom`/`dto`, almost all one-day windows) and the raw NOTAM text.
//
//  Both come through the gruettecloud proxy (`?country=RO`) as one bundle
//  `{"zones": <FeatureCollection verbatim>, "notams": <FeatureCollection>}`; the proxy adds
//  `q` (Q-code), `text` (item E), `lower` (item F) and `upper` (item G) to every NOTAM. A proxy
//  is required: flightplan.romatsa.ro only speaks TLS 1.2 with DHE-RSA suites and a 1024-bit DH
//  group, which App Transport Security rejects (no ECDHE forward secrecy; `nscurl
//  --ats-diagnostics` fails every configuration short of "Allow All Loads").
//
//  Licence: none published. ROMATSA's disclaimer (https://flightplan.romatsa.ro/init/default/disclaimer)
//  says "The use of the information and documents provided on this website is intended
//  exclusively to the aeronautical users" and disclaims liability. Drone pilots are exactly that
//  audience, the zones are the legally binding publication of HG 859/2021 art. 9 (3^1) ("only in
//  digital format" on the certified AIS provider's site), and the page offers the files for
//  download. Shown with "ROMATSA" attribution.
//
//  Law in brief (19 Dec 2026): Romania applies Regulation (EU) 2019/947; national rules are
//  HG 859/2021 (flight authorisation procedure), the Air Code (Law 21/2020) and Law 73/2025
//  (airspace control, allows unauthorised drones to be neutralised). Inside a restricted zone
//  a flight needs the consent of the entity that imposed the restriction; aerial photography
//  or filming needs MApN approval there (not in the open category outside restricted zones).
//  Inside airport CTRs, open-category flights up to 120 m need prior contact with the tower.
//  No national built-up-area rule beyond the EU A1/A2/A3 distances. Nature protection is
//  per-park (OUG 57/2007 park regulations, e.g. Piatra Craiului and Retezat), and the dataset
//  contains no nature zones at all (0 features), so the EU Natura 2000 overlay fills that gap.
//

import Foundation

// MARK: - Raw feed models

// One static UAS zone's properties. Every field is free text.
nonisolated struct ROZoneProperties: Decodable, Sendable {
    let zoneID: String?
    let lowerLimit: String?
    let upperLimit: String?
    let contact: String?
    let status: String?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        zoneID = try? c.decodeIfPresent(String.self, forKey: .zoneID)
        lowerLimit = try? c.decodeIfPresent(String.self, forKey: .lowerLimit)
        upperLimit = try? c.decodeIfPresent(String.self, forKey: .upperLimit)
        contact = try? c.decodeIfPresent(String.self, forKey: .contact)
        status = try? c.decodeIfPresent(String.self, forKey: .status)
    }

    private enum CodingKeys: String, CodingKey {
        case zoneID = "zone_id"
        case lowerLimit = "lower_lim"
        case upperLimit = "upper_lim"
        case contact, status
    }
}

// One UAS-relevant NOTAM, with the items the proxy extracted from the raw message.
nonisolated struct RONotamProperties: Decodable, Sendable {
    let series: String?
    let validFrom: String?
    let validUntil: String?
    let qCode: String?
    let text: String?
    let lowerLimit: String?
    let upperLimit: String?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        series = try? c.decodeIfPresent(String.self, forKey: .series)
        validFrom = try? c.decodeIfPresent(String.self, forKey: .validFrom)
        validUntil = try? c.decodeIfPresent(String.self, forKey: .validUntil)
        qCode = try? c.decodeIfPresent(String.self, forKey: .qCode)
        text = try? c.decodeIfPresent(String.self, forKey: .text)
        lowerLimit = try? c.decodeIfPresent(String.self, forKey: .lowerLimit)
        upperLimit = try? c.decodeIfPresent(String.self, forKey: .upperLimit)
    }

    private enum CodingKeys: String, CodingKey {
        case series = "serie"
        case validFrom = "dfrom"
        case validUntil = "dto"
        case qCode = "q"
        case text
        case lowerLimit = "lower"
        case upperLimit = "upper"
    }
}

nonisolated private struct ROBundle: Decodable {
    let zones: GeoJSONFeatureCollection<ROZoneProperties>
    // Optional so a bundle without the NOTAM layer still yields the static zones.
    let notams: GeoJSONFeatureCollection<RONotamProperties>?
}

// What a zone is, derived once at parse time. Each kind carries the national rule it stands for.
nonisolated enum RomaniaZoneKind: String, Sendable {
    // Static zones (counts from the 19 Dec 2026 feed).
    case airport              // ROMATSA tower contact, GND to 120 m: 17
    case controlZone          // ROMATSA tower contact, the rest of the CTR: 19
    case militaryControlZone  // "Military CTR <name>": 3
    case militaryActivatable  // "Authorization needed when activated by NOTAM due to military flights": 90
    case defenceMinistry      // MApN zones, "For access and aero photogrammetry email to aerofoto@mapn.ro": 1,112
    case nuclearPowerPlant    // "Nuclear Energy Plant" (Cernavodă): 2, both prohibited
    case nuclearFacility      // contact at CNCAN, the nuclear regulator: 12
    case defenceIndustry      // contact at the Ministry of Economy's defence secretariat: 14
    case industrialSite       // "For access contact: OMV Petrom": 2
    case airForce             // other Romanian Air Force (roaf.ro) contact: 1
    case other
    // NOTAMs, by Q-code subject (letters 2 and 3).
    case notamRestricted      // QRT…: temporary restricted area
    case notamActivation      // QRR / QRD / QW…: reserved and danger areas, navigation warnings

    var category: ZoneCategory {
        switch self {
        case .airport: return .airport
        case .controlZone, .militaryControlZone: return .controlZone
        case .militaryActivatable, .defenceMinistry, .other: return .restrictedArea
        case .nuclearPowerPlant: return .powerPlant
        case .nuclearFacility, .defenceIndustry, .industrialSite: return .industrialInstallation
        case .airForce: return .militaryInstallation
        case .notamRestricted, .notamActivation: return .temporaryRestrictionActive
        }
    }

    // Every static zone is "RESTRICTED": entry needs the consent of the entity named in its
    // contact text, so it is conditional, never green. Only two kinds admit no consent route:
    // the Cernavodă nuclear plant ("NO ACCESS", and its wider zone open to Romanian state
    // aircraft only) and NOTAM temporary restricted areas, which close the airspace to
    // unmanned aircraft except for the state and emergency flights they list.
    var verdict: FlightAssessmentOutcome {
        switch self {
        case .nuclearPowerPlant, .notamRestricted: return .prohibited
        default: return .conditional
        }
    }

    var noteKey: String {
        switch self {
        case .airport: return "RO.NOTE.AIRPORT"
        case .controlZone: return "RO.NOTE.CTR"
        case .militaryControlZone: return "RO.NOTE.MIL_CTR"
        case .militaryActivatable: return "RO.NOTE.MIL_NOTAM"
        case .defenceMinistry: return "RO.NOTE.MAPN"
        case .nuclearPowerPlant: return "RO.NOTE.NUCLEAR_PLANT"
        case .nuclearFacility: return "RO.NOTE.NUCLEAR"
        case .defenceIndustry: return "RO.NOTE.DEFENCE_INDUSTRY"
        case .industrialSite: return "RO.NOTE.INDUSTRY"
        case .airForce: return "RO.NOTE.AIR_FORCE"
        case .other: return "RESTRICTED_ZONE_CHECK"
        case .notamRestricted: return "RO.NOTE.NOTAM_RESTRICTED"
        case .notamActivation: return "RO.NOTE.NOTAM"
        }
    }
}

// A zone with everything the render/query path needs precomputed at parse time.
nonisolated struct ROZone: Sendable {
    let datasetID: String
    let kind: RomaniaZoneKind
    let verdict: FlightAssessmentOutcome
    let identifier: String?
    let name: String?
    let rawText: String?
    let lowerLimit: AltitudeLimit?
    let upperLimit: AltitudeLimit?
    let validFrom: Date?
    let validUntil: Date?
    let geometry: [ED269Geometry]
    let boundingBox: BoundingBox?

    func contains(_ coordinate: MapCoordinate) -> Bool { geometry.contains(coordinate) }

    // NOTAMs are mostly one-day windows and the package is refreshed in the background, so a
    // NOTAM outside its window is simply not in force: it is hidden rather than shown early.
    func isInForce(at now: Date) -> Bool {
        if let validFrom, now < validFrom { return false }
        if let validUntil, now > validUntil { return false }
        return true
    }
}

struct RomaniaFeatureInfoRecord: ProviderRawRecord {
    let datasetID: String
    let kind: RomaniaZoneKind
    let verdict: FlightAssessmentOutcome
    let identifier: String?
    let name: String?
    let rawText: String?
    let lowerLimit: AltitudeLimit?
    let upperLimit: AltitudeLimit?
    let validFrom: Date?
    let validUntil: Date?

    nonisolated var providerID: String { RomaniaProvider.providerID }
}

// MARK: - Provider

final class RomaniaProvider: ED269DownloadableProvider, @unchecked Sendable {
    nonisolated static let providerID = "romania"
    nonisolated static let uasZonesDataset = "airspace.uas-zones"
    nonisolated static let temporaryRestrictionsDataset = "airspace.temporary-restrictions"

    nonisolated let id = RomaniaProvider.providerID
    nonisolated var displayName: String {
        NSLocalizedString("ROMATSA", comment: "Romania provider display name")
    }
    // No licence is published; ROMATSA is the publisher of record (see the header).
    nonisolated var attributionName: String { "ROMATSA" }
    nonisolated let capabilities = ProviderCapabilities(
        supportsRendering: true,
        supportsQuerying: true,
        supportsStatusRefresh: true
    )

    let dataset = ED269DownloadableDataset<ROZone>(
        fileName: "rou_uas_zones.json",
        remoteURL: URL(string: "https://gruettecloud.com/safefly/download-json?country=RO")!,
        parse: RomaniaProvider.parse
    )

    // The NOTAM layer is published day by day, so the package is refreshed more often than the
    // once-a-day default (it is about 2.5 MB).
    nonisolated var datasetRefreshInterval: TimeInterval { 6 * 3600 }

    nonisolated var datasets: [ProviderDataset] {
        [
            ProviderDataset(
                id: RomaniaProvider.uasZonesDataset,
                presentation: localizedProviderPresentation(title: "UAS Geographical Zones", groupTitle: "Airspace"),
                capabilities: ProviderDatasetCapabilities(supportsRendering: true, supportsQuerying: true),
                isSelectedByDefault: true
            ),
            ProviderDataset(
                id: RomaniaProvider.temporaryRestrictionsDataset,
                presentation: localizedProviderPresentation(title: "Temporary Restrictions", groupTitle: "Airspace"),
                capabilities: ProviderDatasetCapabilities(supportsRendering: true, supportsQuerying: true),
                isSelectedByDefault: true
            )
        ]
    }

    // Romania borders Hungary, Serbia, Bulgaria, Moldova and Ukraine; several zones (and the
    // Ukrainian-border NOTAMs) run right up to the border, so only the real outline counts.
    nonisolated var coverage: CountryCoverage? { CountryBoundaries.romania }

    nonisolated func intersects(_ region: MapRegion) -> Bool {
        CountryBoundaries.romania.intersects(region)
    }

    nonisolated var referenceLinks: [ProviderReferenceLink] {
        [
            ProviderReferenceLink(
                title: "Drone | Autoritatea Aeronautică Civilă Română",
                url: URL(string: "https://www.caa.ro/ro/pages/drone")!
            ),
            ProviderReferenceLink(
                title: "ROMATSA: UAS geographical zones",
                url: URL(string: "https://flightplan.romatsa.ro/init/drones/index")!
            ),
            ProviderReferenceLink(
                title: "MApN: aerial photo/video approval",
                url: URL(string: "https://www.defense.ro/aerial-photo-video-approval")!
            )
        ]
    }

    nonisolated private static func parse(_ data: Data) throws -> [ROZone] {
        let bundle = try JSONDecoder().decode(ROBundle.self, from: ed269StrippedJSONData(data))
        var zones: [ROZone] = []

        for feature in bundle.zones.features {
            let geometry = feature.ed269Geometry
            guard !geometry.isEmpty else { continue }
            let p = feature.properties
            let kind = RomaniaZoneNormalizer.kind(contact: p.contact, upperLimit: p.upperLimit)
            let verdict = (p.status ?? "").uppercased().contains("PROHIBIT") ? .prohibited : kind.verdict
            zones.append(ROZone(
                datasetID: uasZonesDataset,
                kind: kind,
                verdict: verdict,
                identifier: p.zoneID,
                name: RomaniaZoneNormalizer.name(for: kind, contact: p.contact),
                rawText: p.contact,
                lowerLimit: RomaniaAltitude.limit(p.lowerLimit),
                upperLimit: RomaniaAltitude.limit(p.upperLimit),
                validFrom: nil,
                validUntil: nil,
                geometry: geometry,
                boundingBox: geometry.boundingBox
            ))
        }

        for feature in bundle.notams?.features ?? [] {
            let geometry = feature.ed269Geometry
            guard !geometry.isEmpty else { continue }
            let p = feature.properties
            // A NOTAM whose floor is above the 120 m open-category ceiling cannot touch a drone
            // flight (19 Dec 2026: 24 of 171, all military navigation warnings at 500 to
            // 1,500 ft AGL). Floors given above sea level or as a flight level cannot be
            // compared without terrain data, so they are kept.
            if let floor = RomaniaAltitude.metersAboveGround(p.lowerLimit), floor > 120 { continue }
            let kind = RomaniaZoneNormalizer.notamKind(qCode: p.qCode)
            zones.append(ROZone(
                datasetID: temporaryRestrictionsDataset,
                kind: kind,
                verdict: kind.verdict,
                identifier: p.series.map { "NOTAM \($0)" },
                name: RomaniaZoneNormalizer.notamAreaName(p.text),
                rawText: p.text,
                lowerLimit: RomaniaAltitude.limit(p.lowerLimit),
                upperLimit: RomaniaAltitude.limit(p.upperLimit),
                validFrom: RomaniaZoneNormalizer.date(p.validFrom),
                validUntil: RomaniaZoneNormalizer.date(p.validUntil),
                geometry: geometry,
                boundingBox: geometry.boundingBox
            ))
        }

        return zones
    }

    nonisolated func refreshStatus() async -> ProviderStatusSnapshot {
        let status: ProviderAvailabilityStatus = dataset.isDownloaded ? .available : .downloadRequired
        return ProviderStatusSnapshot(
            providerStatus: status,
            datasetStatuses: [
                RomaniaProvider.uasZonesDataset: status,
                RomaniaProvider.temporaryRestrictionsDataset: status
            ],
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
              !selectedDatasetIDs.isDisjoint(with: [RomaniaProvider.uasZonesDataset, RomaniaProvider.temporaryRestrictionsDataset])
        else { return [] }

        let now = Date()
        var payloads: [ProviderRenderPayload] = []
        for zone in await dataset.features {
            guard selectedDatasetIDs.contains(zone.datasetID), zone.isInForce(at: now) else { continue }
            if let bbox = zone.boundingBox, !bbox.intersects(request.region) { continue }
            guard let style = ED269RenderStyle.forVerdict(zone.verdict) else { continue }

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
        guard CountryBoundaries.romania.contains(request.coordinate) else {
            return .unavailable(reason: .outsideCoverage)
        }
        guard dataset.isDownloaded,
              !selectedDatasetIDs.isDisjoint(with: [RomaniaProvider.uasZonesDataset, RomaniaProvider.temporaryRestrictionsDataset])
        else {
            return .unavailable(reason: .providerNoData)
        }

        let coordinate = request.coordinate
        let now = Date()
        let matches = await dataset.features
            .filter { zone in
                guard selectedDatasetIDs.contains(zone.datasetID), zone.isInForce(at: now) else { return false }
                if let bbox = zone.boundingBox, !bbox.contains(coordinate) { return false }
                return zone.contains(coordinate)
            }
            .map { zone -> RomaniaFeatureInfoRecord in
                RomaniaFeatureInfoRecord(
                    datasetID: zone.datasetID,
                    kind: zone.kind,
                    verdict: zone.verdict,
                    identifier: zone.identifier,
                    name: zone.name,
                    rawText: zone.rawText,
                    lowerLimit: zone.lowerLimit,
                    upperLimit: zone.upperLimit,
                    validFrom: zone.validFrom,
                    validUntil: zone.validUntil
                )
            }

        return matches.isEmpty ? .noMatches : .matches(records: matches.map { $0 as any ProviderRawRecord })
    }
}

// MARK: - Normalizer

struct RomaniaZoneNormalizer: ZoneFeatureNormalizing, Sendable {
    nonisolated func normalize(records: [any ProviderRawRecord]) -> [ZoneFeature] {
        records.compactMap { record in
            guard let ro = record as? RomaniaFeatureInfoRecord else { return nil }
            let note = NSLocalizedString(ro.kind.noteKey, comment: "Romania zone advisory")
            let source = RomaniaZoneNormalizer.cleanedText(ro.rawText)
            let isNOTAM = ro.datasetID == RomaniaProvider.temporaryRestrictionsDataset

            // The source's own text is shown as published whenever it says something (an access
            // procedure, a NOTAM's item E). A contact field that is only phone numbers and
            // addresses explains nothing on its own, so there the localized note is the text and
            // the contact details follow it in the same paragraph. Beneath it only the NOTAM's
            // time window, no extra localized commentary.
            let restriction: String
            let language: String?
            var lines: [String] = []
            if let source, isNOTAM || RomaniaZoneNormalizer.isMeaningful(source) {
                restriction = source
                // Item E is always English; one MApN contact is Romanian ("pentru foto").
                language = source.lowercased().contains("pentru") ? "ro" : "en"
            } else if let source {
                restriction = note + "\n" + String(format: NSLocalizedString("RO.CONTACT", comment: "Romania zone contact details"), source)
                language = nil
            } else {
                restriction = note
                language = nil
            }
            if isNOTAM, let window = RomaniaZoneNormalizer.validityNote(start: ro.validFrom, end: ro.validUntil) {
                lines.append(window)
            }

            return ZoneFeature(
                category: ro.kind.category,
                restrictionLevel: ro.verdict,
                name: ro.name,
                sourceDeclaredType: nil,
                sourceDeclaredRestriction: restriction,
                lowerLimit: ro.lowerLimit,
                upperLimit: ro.upperLimit,
                legalReference: ro.identifier,
                source: SourceProvenance(providerID: ro.providerID, sourceLayerID: ro.datasetID),
                restrictionSourceLanguage: language,
                supplementaryNote: lines.isEmpty ? nil : lines.joined(separator: "\n")
            )
        }
    }

    // The access route in the contact text is the only field that tells zones apart (every
    // `status` is "RESTRICTED"). Checked in this order because some texts name two bodies:
    // the military NOTAM zones also mention MApN, and the airport CTRs all mention ROMATSA.
    nonisolated static func kind(contact: String?, upperLimit: String?) -> RomaniaZoneKind {
        let text = (contact ?? "").lowercased()
        if text.contains("nuclear energy plant") || text.contains("no access") {
            return .nuclearPowerPlant
        }
        if text.contains("cncan.ro") {
            return .nuclearFacility
        }
        if text.contains("military ctr") {
            return .militaryControlZone
        }
        if text.contains("activated by notam") {
            return .militaryActivatable
        }
        if text.contains("romatsa") {
            // The tower's core drone zone around the runway runs from the ground to 120 m;
            // every other ROMATSA zone is the wider control zone.
            if let ceiling = RomaniaAltitude.metersAboveGround(upperLimit), ceiling <= 120 {
                return .airport
            }
            return .controlZone
        }
        if text.contains("economie.gov.ro") {
            return .defenceIndustry
        }
        if text.contains("omv petrom") {
            return .industrialSite
        }
        if text.contains("roaf.ro") {
            return .airForce
        }
        if text.contains("mapn.ro") {
            return .defenceMinistry
        }
        return .other
    }

    // QRT = temporary restricted area. Everything else in the layer (QRR reserved areas, QRD
    // danger areas, QW navigation warnings for military, glider and other UAS flights) is an
    // activation to coordinate with, not a closure. 19 Dec 2026: QRRCA 49, QWULW 48, QRDCA 35,
    // QWELW 30, QRTCA 6, QWGLW 3.
    nonisolated static func notamKind(qCode: String?) -> RomaniaZoneKind {
        let code = (qCode ?? "").uppercased()
        return code.hasPrefix("QRT") ? .notamRestricted : .notamActivation
    }

    // A short subtitle: the authority for static zones, the airspace designator for NOTAMs.
    nonisolated static func name(for kind: RomaniaZoneKind, contact: String?) -> String? {
        switch kind {
        case .airport, .controlZone:
            return "ROMATSA"
        case .militaryControlZone:
            // "Military CTR BOBOC. For access ..." → "CTR BOBOC"
            guard let text = contact,
                  let range = text.range(of: #"CTR [A-Za-z ]+"#, options: .regularExpression) else { return nil }
            return String(text[range]).trimmingCharacters(in: .whitespaces)
        case .defenceMinistry, .militaryActivatable:
            return "MApN"
        case .nuclearFacility:
            return "CNCAN"
        case .industrialSite:
            return "OMV Petrom"
        default:
            return nil
        }
    }

    // "TEMPORARY RESERVED AREA LRTRA20G ACTIVATED" → "LRTRA20G"; "DANGER AREA LRD01A BABADAG" →
    // "LRD01A". Warnings carry no designator, so they get no subtitle.
    nonisolated static func notamAreaName(_ text: String?) -> String? {
        guard let text,
              let range = text.range(of: #"\bLR(TRA|D|R)\d+[A-Z]?\b"#, options: .regularExpression) else { return nil }
        return String(text[range])
    }

    // The export glues sentences onto e-mail addresses ("twr.arad@romatsa.roFor flights ...").
    nonisolated static func cleanedText(_ raw: String?) -> String? {
        guard var text = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        text = text.replacingOccurrences(of: #"\.ro\.?(?=For )"#, with: ".ro. ", options: .regularExpression)
        text = text.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        return text
    }

    // Whether a contact text says more than who to call: at least three words once addresses,
    // phone numbers and the "ROMATSA" label are removed.
    nonisolated static func isMeaningful(_ text: String) -> Bool {
        let stripped = text
            .replacingOccurrences(of: #"\S+@\S+"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: "ROMATSA", with: " ")
            .replacingOccurrences(of: #"[+\d.\-–,:()]+"#, with: " ", options: .regularExpression)
        let words = stripped.split(whereSeparator: { $0.isWhitespace }).filter { $0.count > 1 }
        return words.count >= 3
    }

    nonisolated static func date(_ raw: String?) -> Date? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        return ISO8601DateFormatter().date(from: raw)
    }

    // When a NOTAM applies, in Romanian local time to match the published NOTAM regardless of
    // the device's timezone. A window inside one day shows the end as a bare time.
    nonisolated static func validityNote(start: Date?, end: Date?) -> String? {
        guard let start, let end else { return nil }
        let bucharest = TimeZone(identifier: "Europe/Bucharest")

        let dateTime = DateFormatter()
        dateTime.dateStyle = .medium
        dateTime.timeStyle = .short
        dateTime.timeZone = bucharest

        var calendar = Calendar(identifier: .gregorian)
        if let bucharest { calendar.timeZone = bucharest }

        let endText: String
        if calendar.isDate(start, inSameDayAs: end) {
            let timeOnly = DateFormatter()
            timeOnly.dateStyle = .none
            timeOnly.timeStyle = .short
            timeOnly.timeZone = bucharest
            endText = timeOnly.string(from: end)
        } else {
            endText = dateTime.string(from: end)
        }
        return String(
            format: NSLocalizedString("RO.TEMP.WINDOW", comment: "Romania NOTAM validity window"),
            dateTime.string(from: start), endText
        )
    }
}

// MARK: - Altitude strings

// The feed writes limits by hand: "GND", "120 m AGL", "120M AGL", "0m AGL", "6500ft",
// "8687 FT AGL", "3000 FT AMSL", "4000FT QNH", "6500 FT STD", "FL105", "BY NOTAM".
nonisolated enum RomaniaAltitude {
    private struct Parsed {
        let value: Double
        let unit: String       // "m", "ft" or "FL"
        let reference: String? // "AGL", "AMSL", "QNH", "STD" or nil
    }

    private static func parse(_ raw: String?) -> Parsed? {
        guard let text = raw?.uppercased().trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
            return nil
        }
        if text == "GND" || text == "SFC" {
            return Parsed(value: 0, unit: "m", reference: "AGL")
        }
        if let range = text.range(of: #"^FL\s*\d+$"#, options: .regularExpression) {
            let digits = text[range].filter(\.isNumber)
            return Double(String(digits)).map { Parsed(value: $0, unit: "FL", reference: nil) }
        }
        guard let range = text.range(of: #"^\d+(\.\d+)?\s*(M|FT)\b"#, options: .regularExpression) else {
            return nil
        }
        let head = String(text[range])
        let number = head.prefix { $0.isNumber || $0 == "." }
        guard let value = Double(number) else { return nil }
        let unit = head.hasSuffix("FT") ? "ft" : "m"
        let rest = text[range.upperBound...].trimmingCharacters(in: .whitespaces)
        let reference = ["AGL", "AMSL", "MSL", "QNH", "STD"].first { rest.hasPrefix($0) }
        return Parsed(value: value, unit: unit, reference: reference)
    }

    // Display form. Ground and unparseable values ("BY NOTAM") are not shown as a number.
    static func limit(_ raw: String?) -> AltitudeLimit? {
        guard let parsed = parse(raw), parsed.value > 0 else { return nil }
        if parsed.unit == "FL" {
            return AltitudeLimit(value: "FL\(Int(parsed.value))", unit: "", reference: nil)
        }
        let value = parsed.value.rounded() == parsed.value ? String(Int(parsed.value)) : String(parsed.value)
        return AltitudeLimit(value: value, unit: parsed.unit, reference: parsed.reference)
    }

    // Height above ground in metres, only when the limit is ground-referenced. Sea-level,
    // pressure and flight-level limits (and "6500ft" with no reference) return nil.
    static func metersAboveGround(_ raw: String?) -> Double? {
        guard let parsed = parse(raw), parsed.unit != "FL" else { return nil }
        if parsed.value == 0 { return 0 }
        guard parsed.reference == "AGL" else { return nil }
        return parsed.unit == "ft" ? parsed.value * 0.3048 : parsed.value
    }
}
