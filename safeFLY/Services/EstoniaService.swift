//
//  EstoniaService.swift
//  safeFLY
//
//  Estonia drone geo-zones from the official UAS zone file that Transpordiamet (Estonian
//  Transport Administration) links on its "Geographical zones" page and that EANS
//  (Lennuliiklusteeninduse AS, the Estonian air navigation service provider) generates for its
//  drone map at https://utm.eans.ee/avm/:
//
//      https://utm.eans.ee/avm/utm/uas.geojson
//
//  Downloaded directly as an offline package (HTTPS with a valid HARICA certificate, plain
//  GeoJSON, about 5 MB, stable URL), like Luxembourg, and kept fresh by the shared silent daily
//  refresh.
//
//  Licence: no formal open licence is attached to the file, but Transpordiamet publishes the
//  download link on its own page ("From this link you can download all currently active UAS
//  relevant areas in Estonia as a JSON file") and, asked about reuse on 25 Sep 2026, replied:
//  "Since our JSON file is publicly available via the link you have found ... so from our side
//  you can freely download and use it the way you like." (Marko Liiva, UAS department, as
//  published on dronetrake.com/press/zone-uas-europa-fonti). Estonian open data is reused
//  without conditions by default (Avaliku teabe seadus § 3^1). The anti-copying clause in the
//  EANS Droonikaart app terms governs use of that app, not this file. Attribution:
//  "Transpordiamet / EANS".
//
//  Verified against the live file on 19 Dec 2026 (213 features, all Polygon):
//  - Every feature is a GeoJSON Feature whose `properties` carry ED-269 fields (identifier,
//    restriction, reason, message, extendedProperties.localizedMessages en-GB + et-EE,
//    applicability, zoneAuthority, metaData.author) plus pre-computed `lowerMeters` /
//    `upperMeters` and human-readable `lower` / `upper` strings ("152 M AGL", "2400 FT AGL",
//    "SFC", "UNL"). `reason` is a single string here, not the ED-269 array.
//  - restriction: 182 NO_RESTRICTION, 29 REQ_AUTHORISATION, 2 PROHIBITED.
//    reason: 110 Sensitive, 75 Air traffic, 18 Other, 9 Nature, 1 Foreign territory.
//  - The NO_RESTRICTION value is NOT a green light in this feed. All 110 Sensitive and all 9
//    Nature zones carry NO_RESTRICTION while their message says "You must have a permission
//    from <authority>. The written application must be sent to <email>.", which is exactly the
//    government order's rule (flight only with the zone holder's permission). Several
//    Air-traffic zones and every NOTAM-sourced area are also NO_RESTRICTION with a permission
//    requirement in the text. So the verdict is derived from reason + message text (see
//    `EstoniaZoneNormalizer.verdict`), never from NO_RESTRICTION alone.
//  - The 2 PROHIBITED features are not real local zones: `EERZout` ("Outside Estonia") is a
//    whole-world polygon with Estonia cut out, and `EEGZS1` is a hidden, Estonia-wide block from
//    121 m AGL up (the open-category ceiling). Both are dropped at parse time; the app's own
//    country outline already scopes the provider.
//  - 36 features come from NOTAMs (metaData.author "EANS NOTAM PIB"): temporary restricted,
//    danger and segregated areas plus light shows, each with a start/end window. The file only
//    holds currently relevant areas and is regenerated every 30 minutes upstream, so windows
//    are re-checked on every render/query and expired ones disappear even offline.
//  - Control and AFIS zones are split vertically: an "O" slice from the surface ("Open
//    category up to 50 metres", NO_RESTRICTION) and an "S" slice above it (REQ_AUTHORISATION).
//    Both are returned so the pilot sees the free height band and the authorisation band.
//
//  Law summary (details and sources in the integration notes): EU 2019/947 applies; zones are
//  set by Government order under Lennundusseadus § 41 for security, public order and
//  environmental protection, each zone with a holder (Defence Forces, Police and Border Guard
//  Board, Environmental Board, prisons, ...) whose permission is needed. Wildlife zones are the
//  Environmental Board's (birds, seals) and some are seasonal, so they only appear in the file
//  while in force. A new order replacing the 2022 one takes effect on 1 Jan 2027 (about 220
//  drone zones); the feed picks it up without code changes. No national built-up-area rule.
//

import Foundation

// MARK: - Raw file model

nonisolated struct EEZoneAuthority: Decodable, Sendable {
    let name: String?
    let siteURL: String?
    let email: String?
}

nonisolated struct EELocalizedMessage: Decodable, Sendable {
    let language: String?
    let message: String?
}

nonisolated struct EEApplicability: Decodable, Sendable {
    let permanent: String?
    let startDateTime: String?
    let endDateTime: String?
}

nonisolated struct EEExtendedProperties: Decodable, Sendable {
    let expirationTime: String?
    let localizedMessages: [EELocalizedMessage]?
}

nonisolated struct EEMetaData: Decodable, Sendable {
    let author: String?
}

// One zone's properties. Every field decodes leniently so one odd record never fails the
// whole package. The duplicated ED-269 `geometry` inside the properties is deliberately not
// decoded: the GeoJSON geometry carries the same rings (verified identical for all 213).
nonisolated struct EEZoneProperties: Decodable, Sendable {
    let identifier: String?
    let name: String?
    let restriction: String?
    let reason: String?
    let message: String?
    let extendedProperties: EEExtendedProperties?
    let applicability: [EEApplicability]?
    let zoneAuthority: [EEZoneAuthority]?
    let metaData: EEMetaData?
    let lower: String?
    let upper: String?
    let lowerMeters: Double?
    let upperMeters: Double?
    let hidden: Bool?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        identifier = try? c.decodeIfPresent(String.self, forKey: .identifier)
        name = try? c.decodeIfPresent(String.self, forKey: .name)
        restriction = try? c.decodeIfPresent(String.self, forKey: .restriction)
        // A single string in this feed; accept the standard ED-269 array too in case it changes.
        if let single = try? c.decodeIfPresent(String.self, forKey: .reason) {
            reason = single
        } else {
            reason = (try? c.decodeIfPresent([String].self, forKey: .reason))?.first
        }
        message = try? c.decodeIfPresent(String.self, forKey: .message)
        extendedProperties = try? c.decodeIfPresent(EEExtendedProperties.self, forKey: .extendedProperties)
        applicability = try? c.decodeIfPresent([EEApplicability].self, forKey: .applicability)
        zoneAuthority = try? c.decodeIfPresent([EEZoneAuthority].self, forKey: .zoneAuthority)
        metaData = try? c.decodeIfPresent(EEMetaData.self, forKey: .metaData)
        lower = try? c.decodeIfPresent(String.self, forKey: .lower)
        upper = try? c.decodeIfPresent(String.self, forKey: .upper)
        lowerMeters = try? c.decodeIfPresent(Double.self, forKey: .lowerMeters)
        upperMeters = try? c.decodeIfPresent(Double.self, forKey: .upperMeters)
        hidden = try? c.decodeIfPresent(Bool.self, forKey: .hidden)
    }

    private enum CodingKeys: String, CodingKey {
        case identifier, name, restriction, reason, message, extendedProperties, applicability
        case zoneAuthority, metaData, lower, upper, lowerMeters, upperMeters, hidden
    }
}

// A zone ready for the render/query path: geometry bridged, bounding box, verdict, category
// and validity window resolved once at parse time.
nonisolated struct EEZone: Sendable {
    let identifier: String
    let code: String?
    let properties: EEZoneProperties
    let geometry: [ED269Geometry]
    let boundingBox: BoundingBox?
    let verdict: FlightAssessmentOutcome
    let category: ZoneCategory
    let isNOTAM: Bool
    let validFrom: Date?
    let validUntil: Date?
    let referenceURL: URL?

    func contains(_ coordinate: MapCoordinate) -> Bool { geometry.contains(coordinate) }

    // Whether the zone is in force at `date`. Permanent zones always are (until their
    // `expirationTime`); temporary ones only inside their published window.
    func isActive(at date: Date) -> Bool {
        if let validUntil, date > validUntil { return false }
        if let validFrom, date < validFrom { return false }
        return true
    }
}

struct EstoniaFeatureInfoRecord: ProviderRawRecord {
    let code: String?
    let title: String?
    let verdict: FlightAssessmentOutcome
    let category: ZoneCategory
    let message: String?
    let messageLanguage: String?
    let lowerLimit: AltitudeLimit?
    let upperLimit: AltitudeLimit?
    let referenceURL: URL?
    let validityNote: String?

    nonisolated var providerID: String { EstoniaProvider.providerID }
}

// MARK: - Provider

final class EstoniaProvider: ED269DownloadableProvider, @unchecked Sendable {
    nonisolated static let providerID = "estonia"
    nonisolated static let datasetID = "airspace.uas-zones"

    nonisolated let id = EstoniaProvider.providerID
    nonisolated var displayName: String {
        NSLocalizedString("Transpordiamet", comment: "Estonia provider display name")
    }
    nonisolated var attributionName: String { "Transpordiamet / EANS" }

    // EANS rebuilds the file every 30 minutes and it only lists zones in force (seasonal nature
    // zones and NOTAM areas come and go), so it is refreshed more often than the daily default.
    nonisolated var datasetRefreshInterval: TimeInterval { 6 * 3600 }
    nonisolated let capabilities = ProviderCapabilities(
        supportsRendering: true,
        supportsQuerying: true,
        supportsStatusRefresh: true
    )

    let dataset = ED269DownloadableDataset<EEZone>(
        fileName: "est_uas_zones.json",
        remoteURL: URL(string: "https://utm.eans.ee/avm/utm/uas.geojson")!,
        parse: EstoniaProvider.parse
    )

    nonisolated var datasets: [ProviderDataset] {
        [
            ProviderDataset(
                id: EstoniaProvider.datasetID,
                presentation: localizedProviderPresentation(title: "UAS Geographical Zones", groupTitle: "Airspace"),
                capabilities: ProviderDatasetCapabilities(supportsRendering: true, supportsQuerying: true),
                isSelectedByDefault: true
            )
        ]
    }

    // Attribution and the coverage mask follow Estonia's real outline: it borders Latvia and
    // Russia, which a bounding box would spill into.
    nonisolated var coverage: CountryCoverage? { CountryBoundaries.estonia }

    nonisolated func intersects(_ region: MapRegion) -> Bool {
        CountryBoundaries.estonia.intersects(region)
    }

    nonisolated var referenceLinks: [ProviderReferenceLink] {
        [
            ProviderReferenceLink(
                title: "Geographical zones | Transpordiamet",
                url: URL(string: "https://transpordiamet.ee/en/aviation-and-aviation-safety/flying-drones-estonia/geographical-zones")!
            ),
            ProviderReferenceLink(
                title: "EANS Droonikaart",
                url: URL(string: "https://utm.eans.ee/avm/")!
            )
        ]
    }

    nonisolated private static func parse(_ data: Data) throws -> [EEZone] {
        let collection = try JSONDecoder().decode(
            GeoJSONFeatureCollection<EEZoneProperties>.self,
            from: ed269StrippedJSONData(data)
        )

        // Some "open category" lower slices name no authority page of their own, so they take
        // the page of the zone they belong to (same `name`, e.g. EEGZ20O / EEGZ20S).
        var pageBySiblingName: [String: String] = [:]
        for feature in collection.features {
            guard let name = feature.properties.name,
                  let page = feature.properties.zoneAuthority?.first?.siteURL,
                  page.contains("#") else { continue }
            pageBySiblingName[name] = page
        }

        let zones = collection.features.compactMap { feature -> EEZone? in
            let props = feature.properties
            guard !EstoniaZoneNormalizer.isExcluded(props) else { return nil }
            let geometry = feature.ed269Geometry
            guard !geometry.isEmpty else { return nil }

            let ownPage = props.zoneAuthority?.first?.siteURL
            let page = (ownPage?.contains("#") == true ? ownPage : nil)
                ?? props.name.flatMap { pageBySiblingName[$0] }
                ?? ownPage
            let isNOTAM = EstoniaZoneNormalizer.isNOTAM(props)
            let window = EstoniaZoneNormalizer.validityWindow(props)

            return EEZone(
                identifier: props.identifier ?? props.name ?? UUID().uuidString,
                code: props.name?.isEmpty == false ? props.name : props.identifier,
                properties: props,
                geometry: geometry,
                boundingBox: geometry.boundingBox,
                verdict: EstoniaZoneNormalizer.verdict(for: props),
                category: EstoniaZoneNormalizer.category(for: props, authorityPage: page, isNOTAM: isNOTAM),
                isNOTAM: isNOTAM,
                validFrom: window.start,
                validUntil: window.end,
                referenceURL: page.flatMap(URL.init(string:))
            )
        }

        // An empty result means the upstream answered with something other than the zone file;
        // refusing it keeps the previous good package on disk.
        guard !zones.isEmpty else {
            throw NSError(domain: "Estonia", code: 1, userInfo: [NSLocalizedDescriptionKey: "No Estonian UAS zones in payload"])
        }
        return zones
    }

    nonisolated func refreshStatus() async -> ProviderStatusSnapshot {
        let status: ProviderAvailabilityStatus = dataset.isDownloaded ? .available : .downloadRequired
        return ProviderStatusSnapshot(
            providerStatus: status,
            datasetStatuses: [EstoniaProvider.datasetID: status],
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
              selectedDatasetIDs.contains(EstoniaProvider.datasetID) else { return [] }

        let now = Date()
        var payloads: [ProviderRenderPayload] = []
        for zone in await dataset.features {
            guard zone.isActive(at: now) else { continue }
            // Allowed zones (open-category slices, "operate with caution" areas) carry no
            // restriction and would only clutter the map; they still show up when tapped.
            guard let style = ED269RenderStyle.forVerdict(zone.verdict) else { continue }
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
        let isOnLand = CountryBoundaries.estonia.contains(coordinate)

        guard dataset.isDownloaded,
              selectedDatasetIDs.contains(EstoniaProvider.datasetID) else {
            return isOnLand ? .unavailable(reason: .providerNoData) : .unavailable(reason: .outsideCoverage)
        }

        let now = Date()
        let matches = await dataset.features
            .filter { zone in
                guard zone.isActive(at: now) else { return false }
                if let bbox = zone.boundingBox, !bbox.contains(coordinate) { return false }
                return zone.contains(coordinate)
            }
            .map { zone -> EstoniaFeatureInfoRecord in
                let message = EstoniaZoneNormalizer.preferredMessage(for: zone.properties)
                return EstoniaFeatureInfoRecord(
                    code: zone.code,
                    title: EstoniaZoneNormalizer.title(for: zone),
                    verdict: zone.verdict,
                    category: zone.category,
                    message: message.text,
                    messageLanguage: message.language,
                    lowerLimit: EstoniaZoneNormalizer.limit(zone.properties.lower, meters: zone.properties.lowerMeters),
                    upperLimit: EstoniaZoneNormalizer.limit(zone.properties.upper, meters: zone.properties.upperMeters),
                    referenceURL: zone.referenceURL,
                    validityNote: zone.isNOTAM
                        ? EstoniaZoneNormalizer.validityNote(start: zone.validFrom, end: zone.validUntil)
                        : nil
                )
            }

        if !matches.isEmpty {
            return .matches(records: matches.map { $0 as any ProviderRawRecord })
        }
        // Several wildlife and NOTAM areas lie offshore, beyond the land outline, so a match
        // there still counts; an empty tap off Estonian territory is simply outside coverage.
        return isOnLand ? .noMatches : .unavailable(reason: .outsideCoverage)
    }
}

// MARK: - Normalizer

struct EstoniaZoneNormalizer: ZoneFeatureNormalizing, Sendable {
    nonisolated func normalize(records: [any ProviderRawRecord]) -> [ZoneFeature] {
        records.compactMap { record in
            guard let ee = record as? EstoniaFeatureInfoRecord else { return nil }

            let text: String
            let language: String?
            if let message = ee.message {
                text = message
                language = ee.messageLanguage
            } else {
                text = EstoniaZoneNormalizer.fallbackNote(for: ee.verdict)
                language = nil
            }

            return ZoneFeature(
                category: ee.category,
                restrictionLevel: ee.verdict,
                name: ee.title,
                sourceDeclaredType: ee.code,
                sourceDeclaredRestriction: text,
                lowerLimit: ee.lowerLimit,
                upperLimit: ee.upperLimit,
                legalReference: ee.code,
                legalReferenceURL: ee.referenceURL,
                source: SourceProvenance(providerID: ee.providerID, sourceLayerID: EstoniaProvider.providerID),
                restrictionSourceLanguage: language,
                supplementaryNote: ee.validityNote
            )
        }
    }

    // Features that are not local drone zones and must never be shown:
    // - "Foreign territory" (`EERZout`): a world polygon with Estonia cut out, PROHIBITED. The
    //   country outline already scopes this provider; drawing it would paint every neighbour red.
    // - `hidden` (`EEGZS1`): the Estonia-wide block from 121 m up, i.e. the open-category ceiling
    //   that every country has. The EANS map hides it too.
    // - `name` "INFO" (`EEGZO1` / `EEGZO2`): "Open category. The UAS operator ... shall comply
    //   with the general conditions", an Estonia-wide polygon with 83 holes cut where the real
    //   zones are. It is the generic open-category reminder, not a zone; keeping it would add a
    //   "restricted area" row to every tap in the country. A tap outside every real zone
    //   correctly reads as clear without it.
    // - Floors above 120 m AGL (2 NOTAM areas on 19 Dec 2026, 500 FT and 3500 FT floors):
    //   upper airspace that cannot affect an open-category flight.
    nonisolated static func isExcluded(_ props: EEZoneProperties) -> Bool {
        if props.hidden == true { return true }
        if (props.name ?? "").uppercased() == "INFO" { return true }
        if (props.reason ?? "").lowercased().contains("foreign") { return true }
        if let floor = props.lowerMeters, floor > 120 { return true }
        return false
    }

    nonisolated static func isNOTAM(_ props: EEZoneProperties) -> Bool {
        let author = (props.metaData?.author ?? "").uppercased()
        let authority = (props.zoneAuthority?.first?.name ?? "").uppercased()
        return author.contains("NOTAM") || authority.contains("NOTAM")
    }

    // Verdict from the data, not from the enum alone (see the header for why NO_RESTRICTION
    // cannot be trusted here):
    // - PROHIBITED stays prohibited, REQ_AUTHORISATION / CONDITIONAL is conditional.
    // - NO_RESTRICTION is conditional when the zone has a holder whose permission is required
    //   (reason Sensitive: 110, Nature: 9; Government order point 5.4) or when its text says
    //   a permission or authorisation must be obtained, or names an active restricted, danger
    //   or segregated area (NOTAMs, Ämari zones EEGZ19-21, Kuressaare EEGZ26O).
    // - Only what remains is allowed: the "Open category up to N metres" slices (15), the
    //   "Operate UAS with caution" training/paramotoring areas (5) and light-show notices (2).
    nonisolated static func verdict(for props: EEZoneProperties) -> FlightAssessmentOutcome {
        switch (props.restriction ?? "").uppercased() {
        case "PROHIBITED":
            return .prohibited
        case "REQ_AUTHORISATION", "REQ_AUTHORIZATION", "CONDITIONAL":
            return .conditional
        case "NO_RESTRICTION":
            let reason = (props.reason ?? "").lowercased()
            if reason.contains("sensitive") || reason.contains("nature") {
                return .conditional
            }
            return messageRequiresPermission(props) ? .conditional : .allowed
        default:
            // Unknown enum value: never present it as green.
            return .conditional
        }
    }

    nonisolated private static let permissionPhrases = [
        "permission", "authorisation", "authorization", "must be obtained", "not permitted",
        "restricted area", "danger area", "segregated area", "prohibited"
    ]

    nonisolated private static func messageRequiresPermission(_ props: EEZoneProperties) -> Bool {
        let english = props.extendedProperties?.localizedMessages?
            .first { ($0.language ?? "").lowercased().hasPrefix("en") }?.message
        let text = (english ?? props.message ?? "").lowercased()
        return permissionPhrases.contains { text.contains($0) }
    }

    // Category from reliable fields only: the reason code, the zone holder's name, the
    // Transpordiamet page the zone links to (#tallinn-control-zone, #amari-control-zone,
    // #afis-zones) and the NOTAM author.
    nonisolated static func category(for props: EEZoneProperties, authorityPage: String?, isNOTAM: Bool) -> ZoneCategory {
        let reason = (props.reason ?? "").lowercased()
        let authority = (props.zoneAuthority?.first?.name ?? "").lowercased()
        let page = (authorityPage ?? "").lowercased()
        let english = props.extendedProperties?.localizedMessages?
            .first { ($0.language ?? "").lowercased().hasPrefix("en") }?.message ?? props.message ?? ""

        if isNOTAM {
            return .temporaryRestrictionActive
        }
        if reason.contains("nature") || authority.contains("environmental board") {
            // Environmental Board wildlife zones (EER..FAUNA: birds and seals).
            return .natureReserve
        }
        if reason.contains("sensitive") {
            if authority.contains("prison") { return .prison }
            if authority.contains("defence forces") { return .militaryInstallation }
            if authority.contains("police") { return .policeProperty }
            if authority.contains("security service") || authority.contains("intelligence") {
                return .securityAuthority
            }
            // Rescue Board, Academy of Security Sciences and any holder added later.
            return .authority
        }
        if english.lowercased().contains("procedures established by tallinn airport") {
            // EEGZ1S: the airport itself, flights only for the airport's own needs.
            return .airport
        }
        if page.contains("#afis-zones") {
            return .aerodrome
        }
        if page.contains("control-zone") || authority.contains("ämari") || authority.contains("amari") {
            return .controlZone
        }
        // Manned training / paramotoring areas, the country-wide open-category info zones and
        // anything not covered above.
        return .restrictedArea
    }

    // The zone holder is the meaningful title ("Estonian Defence Forces", "Tallinn Prison");
    // the feed's own name is an opaque code (EERZ45), shown as the legal reference instead.
    // NOTAM areas are titled with the area they activate ("DANGER AREA EED13 (TAPA 1)"); the
    // ANS provider itself ("EANS") says nothing useful.
    nonisolated static func title(for zone: EEZone) -> String? {
        if zone.isNOTAM {
            return notamAreaName(zone.properties.message) ?? zone.code
        }
        let authority = zone.properties.zoneAuthority?.first?.name?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !authority.isEmpty, authority.uppercased() != "EANS" {
            return authority
        }
        return zone.code
    }

    // "DANGER AREA EED13 (TAPA 1) ACTIVATED. ..." -> "DANGER AREA EED13 (TAPA 1)".
    nonisolated private static func notamAreaName(_ message: String?) -> String? {
        guard let message else { return nil }
        for marker in [" ACTIVATED", " ESTABLISHED", " WILL TAKE PLACE"] {
            if let range = message.range(of: marker) {
                let name = message[..<range.lowerBound].trimmingCharacters(in: .whitespaces)
                return name.isEmpty || name.count > 80 ? nil : name
            }
        }
        return nil
    }

    // The message in the device language when the feed has it (Estonian), else English.
    nonisolated static func preferredMessage(for props: EEZoneProperties) -> (text: String?, language: String?) {
        let messages = (props.extendedProperties?.localizedMessages ?? []).filter {
            !($0.message ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        let preferred = (Locale.preferredLanguages.first.map { String($0.prefix(2)) } ?? "en").lowercased()

        if let match = messages.first(where: { ($0.language ?? "").lowercased().hasPrefix(preferred) }),
           let text = match.message {
            return (text.trimmingCharacters(in: .whitespacesAndNewlines), preferred)
        }
        if let english = messages.first(where: { ($0.language ?? "").lowercased().hasPrefix("en") }),
           let text = english.message {
            return (text.trimmingCharacters(in: .whitespacesAndNewlines), "en")
        }
        let raw = props.message?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return raw.isEmpty ? (nil, nil) : (raw, "en")
    }

    nonisolated static func fallbackNote(for verdict: FlightAssessmentOutcome) -> String {
        switch verdict {
        case .prohibited:
            return NSLocalizedString("EE.NOTE.PROHIBITED", comment: "Estonia advisory: prohibited zone")
        case .conditional:
            return NSLocalizedString("EE.NOTE.PERMISSION", comment: "Estonia advisory: permission from the zone holder required")
        case .allowed:
            return NSLocalizedString("EE.NOTE.INFO", comment: "Estonia advisory: informational zone")
        }
    }

    // Vertical limit in the unit the source publishes ("2400 FT AGL" stays in feet). "SFC" and
    // "UNL" carry no limit worth showing; the metre field is the fallback.
    nonisolated static func limit(_ text: String?, meters: Double?) -> AltitudeLimit? {
        let parts = (text ?? "").uppercased().split(separator: " ").map(String.init)
        if parts.first == "SFC" || parts.first == "GND" || parts.first == "UNL" {
            return nil
        }
        if parts.count >= 2, let value = Double(parts[0]), value > 0 {
            let unit = parts[1] == "FT" ? "ft" : "m"
            return AltitudeLimit(value: String(Int(value)), unit: unit, reference: parts.count >= 3 ? parts[2] : "AGL")
        }
        guard let meters, meters > 0, meters < 9_999 else { return nil }
        return AltitudeLimit(value: String(Int(meters)), unit: "m", reference: "AGL")
    }

    // Validity window: the earliest-ending of the applicability end and `expirationTime`, and
    // the applicability start. Permanent zones get no start, so they are active from download.
    nonisolated static func validityWindow(_ props: EEZoneProperties) -> (start: Date?, end: Date?) {
        let entries = props.applicability ?? []
        let isPermanent = entries.isEmpty || entries.contains { ($0.permanent ?? "").uppercased() == "YES" }

        var start: Date?
        var end = parseDate(props.extendedProperties?.expirationTime)
        if !isPermanent {
            let starts = entries.compactMap { parseDate($0.startDateTime) }
            let ends = entries.compactMap { parseDate($0.endDateTime) }
            start = starts.min()
            if let latest = ends.max() {
                end = end.map { min($0, latest) } ?? latest
            }
        }
        return (start, end)
    }

    nonisolated private static func parseDate(_ text: String?) -> Date? {
        guard let text, !text.isEmpty else { return nil }
        if let date = try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(text) {
            return date
        }
        return try? Date.ISO8601FormatStyle().parse(text)
    }

    // NOTAM window in Estonian local time, matching the published NOTAM. Reuses the generic
    // "%1$@ to %2$@" window string.
    nonisolated static func validityNote(start: Date?, end: Date?) -> String? {
        guard let start, let end else { return nil }
        let tallinn = TimeZone(identifier: "Europe/Tallinn")

        let dateTime = DateFormatter()
        dateTime.dateStyle = .medium
        dateTime.timeStyle = .short
        dateTime.timeZone = tallinn

        var calendar = Calendar(identifier: .gregorian)
        if let tallinn { calendar.timeZone = tallinn }

        let endText: String
        if calendar.isDate(start, inSameDayAs: end) {
            let timeOnly = DateFormatter()
            timeOnly.dateStyle = .none
            timeOnly.timeStyle = .short
            timeOnly.timeZone = tallinn
            endText = timeOnly.string(from: end)
        } else {
            endText = dateTime.string(from: end)
        }

        return String(
            format: NSLocalizedString("SE.TEMP.WINDOW", comment: "Temporary restriction validity window"),
            dateTime.string(from: start), endText
        )
    }
}
