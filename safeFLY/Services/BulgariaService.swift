//
//  BulgariaService.swift
//  safeFLY
//
//  Bulgaria drone geo-zones from the Directorate General Civil Aviation Administration
//  (ГД „Гражданска въздухоплавателна администрация“, ГД ГВА, the Bulgarian CAA).
//
//  Source: https://uas.caa.bg/api/common/GvaMap/ExportZonesJson, the ED-269 JSON export of the
//  CAA's UAS portal (uas.caa.bg). Stable URL; only the Content-Disposition filename carries the
//  date ("BGRZoneVersion 19-12-2026.json"). HTTPS with a valid Google Trust Services certificate
//  behind Cloudflare; about 2.0 MB raw, about 125 KB gzip. The app downloads it directly, like
//  Luxembourg, so it works offline once downloaded.
//
//  Licence: the CAA's "Internal rules on the conditions and procedure for re-use of public sector
//  information" (approved by Order No. 45-01-610/23.12.2025, published on
//  https://www.caa.bg/bg/category/884/2579), art. 15(2): "В случаите, в които информацията не
//  съдържа и не е съпроводена от съобщение или от условия за повторно използване, може да се
//  използва без условия и ограничения." The export carries no notice or conditions, so it may be
//  reused without conditions; attribution is given anyway.
//
//  Verified 19 Dec 2026 against the live file (890 features, title "BGRZoneVersion 19-12-2026"):
//  - restriction: 582 REQ_AUTHORISATION, 224 PROHIBITED, 84 CONDITIONAL (no NO_RESTRICTION).
//  - reason: 629 SENSITIVE, 132 PRIVACY+SENSITIVE, 85 AIR_TRAFFIC, 35 PRIVACY, 4 NATURE,
//    4 FOREIGN_TERRITORY, 1 SECURITY. The 4 NATURE zones are drinking-water works and a sewage
//    plant around Sofia, not nature reserves: the feed carries no protected areas at all.
//  - type is always COMMON, every zone has exactly one geometry (464 Polygon, 426 Circle), all
//    limits in metres AGL. Upper limits mostly 120 m (649) or 150 m (175); 31 airport outer
//    zones start at 50 m AGL ("flights above 50 m need permission").
//  - Names are mostly opaque codes with a "-0000698" serial suffix (HAIL, MIL, GAS, NEK, MP, ...),
//    messages are Bulgarian templates (two English ones), see `BulgariaZoneNormalizer`.
//
//  Law (details and sources in the integration notes): Bulgaria applies Regulation (EU) 2019/947.
//  National rules are Ordinance No. Н-6 of 11.04.2023 (amended SG 114/2025): art. 55 to 57 on
//  geographical zones (zone owner sets the conditions, ГД ГВА coordinates permissions with it; no
//  flights in ENR 5.1 prohibited/restricted areas, reserved airspace or inside public airports'
//  secured perimeter without authorisation). No national built-up-area rule beyond the EU A1/A2/A3
//  distances, and no protected areas in this feed (the EU Natura 2000 layer backfills them).
//

import Foundation

nonisolated struct BGDroneZoneFile: Codable, Sendable {
    let title: String?
    let description: String?
    let features: [BGZoneFeature]
}

nonisolated struct BGZoneAuthority: Codable, Sendable {
    let name: String?
    let purpose: String?
    // ISO 8601 duration of the advance notice the zone owner needs, e.g. "P05DT00H00M".
    let intervalBefore: String?
}

nonisolated struct BGZoneFeature: Codable, Sendable {
    let identifier: String?
    let name: String?
    let restriction: String?
    let reason: [String]?
    let otherReasonInfo: String?
    let message: String?
    let zoneAuthority: [BGZoneAuthority]?
    let geometry: [ED269Geometry]

    var stableID: String { identifier ?? name ?? UUID().uuidString }
    var boundingBox: BoundingBox? { geometry.boundingBox }
    func contains(_ coordinate: MapCoordinate) -> Bool { geometry.contains(coordinate) }
}

struct BulgariaFeatureInfoRecord: ProviderRawRecord {
    let identifier: String?
    let name: String?
    let restriction: String?
    let reason: [String]?
    let otherReasonInfo: String?
    let message: String?
    let authorityName: String?
    let authorityInterval: String?
    let upperLimit: AltitudeLimit?
    let lowerLimit: AltitudeLimit?
    // Raw metre value of the zone floor, used to tell an airport's outer "above 50 m" ring apart.
    let lowerLimitMeters: Double?

    nonisolated var providerID: String { BulgariaProvider.providerID }
}

final class BulgariaProvider: ED269DownloadableProvider, @unchecked Sendable {
    nonisolated static let providerID = "bulgaria"

    nonisolated let id = BulgariaProvider.providerID
    nonisolated var displayName: String {
        NSLocalizedString("CAA Bulgaria", comment: "Bulgaria provider display name")
    }
    // The re-use rules attach no attribution requirement; name the authority anyway.
    nonisolated var attributionName: String {
        "CAA Bulgaria (ГД ГВА)"
    }
    nonisolated let capabilities = ProviderCapabilities(
        supportsRendering: true,
        supportsQuerying: true,
        supportsStatusRefresh: true
    )

    let dataset = ED269DownloadableDataset<BGZoneFeature>(
        fileName: "bgr_uas_zones.json",
        remoteURL: URL(string: "https://uas.caa.bg/api/common/GvaMap/ExportZonesJson")!,
        parse: BulgariaProvider.parse
    )

    nonisolated private static let datasetID = "airspace.uas-zones"

    nonisolated var datasets: [ProviderDataset] {
        [
            ProviderDataset(
                id: BulgariaProvider.datasetID,
                presentation: localizedProviderPresentation(title: "UAS Geographical Zones", groupTitle: "Airspace"),
                capabilities: ProviderDatasetCapabilities(supportsRendering: true, supportsQuerying: true),
                isSelectedByDefault: true
            )
        ]
    }

    // Exact outline: Bulgaria borders Romania, Serbia, North Macedonia, Greece and Turkey, and a
    // bounding box would spill into all of them.
    nonisolated var coverage: CountryCoverage? { CountryBoundaries.bulgaria }

    nonisolated func intersects(_ region: MapRegion) -> Bool {
        CountryBoundaries.bulgaria.intersects(region)
    }

    nonisolated var referenceLinks: [ProviderReferenceLink] {
        [
            ProviderReferenceLink(
                title: "Безпилотни летателни системи - ГД ГВА",
                url: URL(string: "https://www.caa.bg/bg/category/633")!
            ),
            ProviderReferenceLink(
                title: "uas.caa.bg",
                url: URL(string: "https://uas.caa.bg/")!
            )
        ]
    }

    nonisolated private static func parse(_ data: Data) throws -> [BGZoneFeature] {
        let features = try JSONDecoder().decode(BGDroneZoneFile.self, from: ed269StrippedJSONData(data)).features
        // An empty export would silently wipe every zone; refuse it so the previous copy stays.
        guard !features.isEmpty else {
            throw NSError(domain: "Bulgaria", code: 1, userInfo: [NSLocalizedDescriptionKey: "Empty zone export"])
        }
        return features
    }

    nonisolated func refreshStatus() async -> ProviderStatusSnapshot {
        let status: ProviderAvailabilityStatus = dataset.isDownloaded ? .available : .downloadRequired
        return ProviderStatusSnapshot(
            providerStatus: status,
            datasetStatuses: [BulgariaProvider.datasetID: status],
            brokenLayerIDs: [],
            refreshedAt: Date()
        )
    }

    nonisolated func renderPayloads(
        for request: ProviderRenderRequest,
        selectedDatasetIDs: Set<String>,
        status: ProviderStatusSnapshot
    ) async -> [ProviderRenderPayload] {
        guard dataset.isDownloaded, selectedDatasetIDs.contains(BulgariaProvider.datasetID) else { return [] }

        let features = await dataset.features
        var payloads: [ProviderRenderPayload] = []

        for feature in features {
            let verdict = BulgariaZoneNormalizer.verdict(restriction: feature.restriction, message: feature.message)
            guard let style = ED269RenderStyle.forVerdict(verdict) else { continue }

            if let bbox = feature.boundingBox, !bbox.intersects(request.region) {
                continue
            }

            for ring in feature.geometry.renderRings() {
                payloads.append(.polygon(PolygonRenderPayload(
                    id: "\(feature.stableID).\(payloads.count)",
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
        guard dataset.isDownloaded, selectedDatasetIDs.contains(BulgariaProvider.datasetID) else {
            return .unavailable(reason: .providerNoData)
        }

        let coordinate = request.coordinate
        let matches = await dataset.features
            .filter { feature in
                if let bbox = feature.boundingBox, !bbox.contains(coordinate) {
                    return false
                }
                return feature.contains(coordinate)
            }
            .map { feature -> BulgariaFeatureInfoRecord in
                let limits = feature.geometry.altitudeLimits()
                let authority = feature.zoneAuthority?.first
                return BulgariaFeatureInfoRecord(
                    identifier: feature.identifier,
                    name: feature.name,
                    restriction: feature.restriction,
                    reason: feature.reason,
                    otherReasonInfo: feature.otherReasonInfo,
                    message: feature.message,
                    authorityName: authority?.name,
                    authorityInterval: authority?.intervalBefore,
                    upperLimit: limits.upper,
                    lowerLimit: limits.lower,
                    lowerLimitMeters: feature.geometry.first?.lowerLimit
                )
            }

        if matches.isEmpty {
            return .noMatches
        }

        return .matches(records: matches.map { $0 as any ProviderRawRecord })
    }
}

struct BulgariaZoneNormalizer: ZoneFeatureNormalizing, Sendable {
    nonisolated func normalize(records: [any ProviderRawRecord]) -> [ZoneFeature] {
        records.compactMap { record in
            guard let bgRecord = record as? BulgariaFeatureInfoRecord else {
                return nil
            }
            return normalize(bgRecord)
        }
    }

    nonisolated private func normalize(_ record: BulgariaFeatureInfoRecord) -> ZoneFeature {
        let category = BulgariaZoneNormalizer.determineCategory(record)
        let verdict = BulgariaZoneNormalizer.verdict(restriction: record.restriction, message: record.message)
        let text = BulgariaZoneNormalizer.restrictionText(
            message: record.message,
            restriction: record.restriction,
            verdict: verdict,
            authorityInterval: record.authorityInterval
        )

        return ZoneFeature(
            category: category,
            restrictionLevel: verdict,
            name: BulgariaZoneNormalizer.displayName(for: record),
            sourceDeclaredType: record.identifier,
            sourceDeclaredRestriction: text.text,
            lowerLimit: record.lowerLimit,
            upperLimit: record.upperLimit,
            legalReference: nil,
            source: SourceProvenance(providerID: record.providerID, sourceLayerID: BulgariaProvider.providerID),
            restrictionSourceLanguage: text.sourceLanguage
        )
    }

    // MARK: Verdict

    // Standard ED-269 enum, with one data-driven correction. 8 military zones (land forces, "СВ.")
    // are tagged CONDITIONAL while their only message is the plain ban "Забраняват се полетите с
    // безпилотни летателни системи в установената зона." ("Drone flights are prohibited in the
    // zone"). CONDITIONAL in ED-269 means "conditions apply", which the authority's own text
    // contradicts, so the stricter reading wins there.
    //
    // REQ_AUTHORISATION zones with that same text (50, e.g. the 30 "DR Zone" sites) are kept
    // conditional: "prohibited unless authorised" is exactly what REQ_AUTHORISATION means, their
    // authority purpose is AUTHORIZATION, and Ordinance Н-6 art. 56 lets ГД ГВА permit flights in
    // any zone in coordination with its owner. Their text is rendered accordingly (see
    // `restrictionText`). Nothing maps to green: the feed has no NO_RESTRICTION zone.
    nonisolated static func verdict(restriction: String?, message: String?) -> FlightAssessmentOutcome {
        switch restriction {
        case "PROHIBITED":
            return .prohibited
        case "NO_RESTRICTION":
            return .allowed
        case "CONDITIONAL":
            if let message, messageTemplate(for: message) == .plainBan {
                return .prohibited
            }
            return .conditional
        default:
            // REQ_AUTHORISATION and anything unknown.
            return .conditional
        }
    }

    // MARK: Category

    // Military land forces, air force, navy, defence ministry, military academy etc. as they
    // appear in `zoneAuthority.name` (66 zones). The other 775 are filed by ГД ГВА itself.
    nonisolated private static let militaryAuthorities: Set<String> = [
        "СВ.", "СВ..", "ВВС", "ВМС", "КЛП", "НВУ", "МО.", "ВА.", "СКС", "СКСО", "НАЦИОНАЛНА ГВАРДЕЙСКА ЧАСТ"
    ]

    // ICAO codes of Bulgaria's public international airports. Every other ICAO-coded
    // AIR_TRAFFIC zone in the feed is an agricultural or general-aviation airfield.
    nonisolated private static let airportCodes = ["(LBSF)", "(LBWN)", "(LBBG)", "(LBPD)", "(LBGO)", "(LBRS)"]

    // Only fields that were checked against the data are used: reason codes, the authority, the
    // identifier prefix of the zone name (the prefix families are stable: MIL 236, HAIL 262,
    // GAS 67, NEK 51, MP 35, TOPLO 11, LUK 10) and, for MP, the authority text in
    // `otherReasonInfo` ("Министерство на правосъдието", all 35). Codes whose meaning could not be
    // confirmed (DR, ELOVITSA, ARSENAL, VMZ, ...) stay a generic restricted area.
    nonisolated static func determineCategory(_ record: BulgariaFeatureInfoRecord) -> ZoneCategory {
        let reasons = Set(record.reason ?? [])
        let name = (record.name ?? "").trimmingCharacters(in: .whitespaces)
        let upperName = name.uppercased()
        let authority = (record.authorityName ?? "").trimmingCharacters(in: .whitespaces).uppercased()
        let info = record.otherReasonInfo ?? ""

        if reasons.contains("FOREIGN_TERRITORY") || upperName.contains("EMBASSY") {
            return .diplomaticMission
        }

        if reasons.contains("AIR_TRAFFIC") {
            // Military air bases: names "LBWBEZMER", "LBWGRAF", ... with otherReasonInfo "АБ ..."
            // (авиобаза).
            if info.hasPrefix("АБ ") {
                return .militaryInstallation
            }
            // Helipads: "БВЛ ..." (hospital and tunnel helipads), "ВП_..." and "Вертолетно летище".
            if name.hasPrefix("БВЛ") || name.hasPrefix("ВП_") || name.hasPrefix("Вертолетно") {
                return .aerodrome
            }
            // Each airfield has an inner zone from the ground and an outer ring whose floor is
            // 50 m AGL ("flights above 50 m need permission"): the outer ring is its control area.
            if let floor = record.lowerLimitMeters, floor > 0 {
                return .controlZone
            }
            if airportCodes.contains(where: { name.contains($0) }) {
                return .airport
            }
            return .aerodrome
        }

        if upperName.hasPrefix("MIL") || militaryAuthorities.contains(authority) {
            return .militaryInstallation
        }
        // Kozloduy nuclear power plant (АЕЦ), National Electricity Company (НЕК) hydro sites and
        // district heating plants (Топлофикация).
        if upperName.hasPrefix("AEC") || upperName.hasPrefix("NEK") || upperName.hasPrefix("TOPLO") {
            return .powerPlant
        }
        // Gas transmission and storage (compressor stations, gas regulating stations, the Chiren
        // underground storage, named in otherReasonInfo) and the Lukoil Neftochim refinery.
        if upperName.hasPrefix("GAS") || upperName.hasPrefix("LUK") {
            return .industrialInstallation
        }
        // Ministry of Justice sites (the ministry building and penitentiary facilities).
        if upperName.hasPrefix("MP"), info.contains("правосъдието") {
            return .authority
        }
        // NATURE is used for 4 water-supply sites, not nature reserves, so it is not mapped to
        // a nature category. SENSITIVE / PRIVACY / SECURITY carry no facility detail.
        return .restrictedArea
    }

    // MARK: Name

    // Zone names end in a database serial ("София (LBSF)-0000678"), which is dropped. The 262
    // HAIL zones (500 m circles, one per hail-suppression rocket launch site of the Executive
    // Agency "Hail Suppression") get a readable name with the code kept for cross-checking.
    nonisolated static func displayName(for record: BulgariaFeatureInfoRecord) -> String? {
        guard var name = record.name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else {
            return nil
        }
        if let range = name.range(of: #"-\d{6,8}$"#, options: .regularExpression) {
            name = String(name[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
        }
        if name.uppercased().hasPrefix("HAIL") {
            return String(format: NSLocalizedString("BG.NAME.HAIL", comment: "Bulgaria hail-suppression site name, %@ is the zone code"), name)
        }
        if name.uppercased().hasPrefix("MP"), record.otherReasonInfo?.contains("правосъдието") == true {
            return String(format: NSLocalizedString("BG.NAME.MOJ", comment: "Bulgaria Ministry of Justice site name, %@ is the zone code"), name)
        }
        return name
    }

    // MARK: Message

    nonisolated enum MessageTemplate: Equatable {
        case plainBan                       // "Забраняват се полетите ... в установената зона." / "Забраняват се полети с БЛС"
        case banExceptOwner                 // "..., освен с тези на заявителя."
        case banUnlessOwnerPermits          // "Забраняват се полети с БЛС, изисква се предварително разрешение ... от заявителя."
        case securityBanUpTo(String)        // "Зона за сигурност забранена ... до височина 120 метра"
        case banUpTo(String)                // "Зона, забранена ... до височина 120 метра"
        case permit(above: String?, lead: LeadTime?) // "Полети в тази зона [над 50м] могат ... само след разрешение от ГД ГВА ..."
        case notify(String)                 // "Да се уведомява лицето за контакт ... 15 дни предварително"
    }

    nonisolated enum LeadTime: Equatable {
        case workingDays(String)
        case days(String)
        case months(String)
    }

    // The feed uses a dozen fixed Bulgarian sentences (verified 19 Dec 2026). Each is matched
    // here so it can be shown in the user's language; anything else passes through untouched.
    nonisolated static func messageTemplate(for raw: String) -> MessageTemplate? {
        let message = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !message.isEmpty else { return nil }

        if message.hasPrefix("Забраняват се") {
            if message.contains("освен с тези на заявителя") {
                return .banExceptOwner
            }
            if message.contains("разрешение") {
                return .banUnlessOwnerPermits
            }
            return .plainBan
        }
        if message.hasPrefix("Зона за сигурност забранена"), let height = firstMatch(#"до височина (\d+)"#, in: message) {
            return .securityBanUpTo(height)
        }
        if message.hasPrefix("Зона, забранена"), let height = firstMatch(#"до височина (\d+)"#, in: message) {
            return .banUpTo(height)
        }
        if message.hasPrefix("Полети в тази зона") || message.hasPrefix("Операторът на БЛС изисква предварително разрешение") {
            let above = firstMatch(#"над (\d+)\s*м"#, in: message)
            let lead: LeadTime?
            if let value = firstMatch(#"(\d+)\s*(?:работни|раб\.)\s*дни"#, in: message) {
                lead = .workingDays(value)
            } else if let value = firstMatch(#"(\d+)\s*месец"#, in: message) {
                lead = .months(value)
            } else if let value = firstMatch(#"(\d+)\s*дни"#, in: message) {
                lead = .days(value)
            } else {
                lead = nil
            }
            return .permit(above: above, lead: lead)
        }
        if message.hasPrefix("Да се уведомява лицето за контакт"), let days = firstMatch(#"(\d+)\s*дни"#, in: message) {
            return .notify(days)
        }
        return nil
    }

    // Text shown under the verdict: the source's message in the user's language when it is a
    // known template, the raw message (tagged for translation) when it is not, and a verdict-based
    // fallback when the zone has no message (125 zones, all GAS and NEK sites among them).
    nonisolated static func restrictionText(
        message: String?,
        restriction: String?,
        verdict: FlightAssessmentOutcome,
        authorityInterval: String?
    ) -> (text: String?, sourceLanguage: String?) {
        let raw = (message ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

        if let template = messageTemplate(for: raw) {
            switch template {
            case .plainBan:
                // On a REQ_AUTHORISATION zone the ban is "unless authorised" (see `verdict`).
                return (localized(verdict == .prohibited ? "BG.MSG.PROHIBITED" : "BG.MSG.PROHIBITED_WITHOUT_PERMIT"), nil)
            case .banExceptOwner:
                return (localized("BG.MSG.PROHIBITED_EXCEPT_OWNER"), nil)
            case .banUnlessOwnerPermits:
                return (localized("BG.MSG.PROHIBITED_UNLESS_OWNER_PERMIT"), nil)
            case .securityBanUpTo(let height):
                return (String(format: localized("BG.MSG.SECURITY_PROHIBITED_UP_TO"), height), nil)
            case .banUpTo(let height):
                return (String(format: localized("BG.MSG.PROHIBITED_UP_TO"), height), nil)
            case .permit(let above, let lead):
                var sentences = [above.map { String(format: localized("BG.MSG.PERMIT_ABOVE"), $0) } ?? localized("BG.MSG.PERMIT")]
                if let lead {
                    sentences.append(leadTimeSentence(lead))
                }
                return (sentences.joined(separator: " "), nil)
            case .notify(let days):
                // 4 military zones are PROHIBITED yet carry the notification sentence; showing
                // "notify 15 days ahead" under a red verdict would read as permission, so the
                // verdict's own text is used there instead.
                if verdict == .prohibited {
                    return (localized("BG.MSG.PROHIBITED"), nil)
                }
                return (String(format: localized("BG.MSG.NOTIFY_DAYS"), days), nil)
            }
        }

        if !raw.isEmpty {
            // Two zones carry English text (foreign-territory zones, the PRC embassy); the rest
            // that miss every template are Bulgarian (e.g. the IRT-2000 research reactor).
            let isCyrillic = raw.unicodeScalars.contains { (0x0400...0x04FF).contains($0.value) }
            return (raw, isCyrillic ? "bg" : "en")
        }

        switch restriction {
        case "PROHIBITED":
            return (localized("BG.MSG.PROHIBITED"), nil)
        case "REQ_AUTHORISATION":
            var sentences = [localized("BG.MSG.PERMIT")]
            if let days = leadDays(fromISODuration: authorityInterval) {
                sentences.append(leadTimeSentence(.days(days)))
            }
            return (sentences.joined(separator: " "), nil)
        default:
            return (localized("RESTRICTED_ZONE_CHECK"), nil)
        }
    }

    nonisolated private static func leadTimeSentence(_ lead: LeadTime) -> String {
        switch lead {
        case .workingDays(let value):
            return String(format: localized("BG.MSG.LEAD_WORKING_DAYS"), value)
        case .days(let value):
            return String(format: localized("BG.MSG.LEAD_DAYS"), value)
        case .months(let value):
            return value == "1" ? localized("BG.MSG.LEAD_ONE_MONTH") : String(format: localized("BG.MSG.LEAD_MONTHS"), value)
        }
    }

    // "P20DT00H00M" -> "20". Zero or unparsable durations give nil.
    nonisolated static func leadDays(fromISODuration duration: String?) -> String? {
        guard let duration, let days = firstMatch(#"^P(\d+)D"#, in: duration), let value = Int(days), value > 0 else {
            return nil
        }
        return String(value)
    }

    nonisolated private static func localized(_ key: String) -> String {
        NSLocalizedString(key, comment: "Bulgaria zone message")
    }

    nonisolated private static func firstMatch(_ pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              match.numberOfRanges > 1,
              let range = Range(match.range(at: 1), in: text) else {
            return nil
        }
        return String(text[range])
    }
}
