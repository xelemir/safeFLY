//
//  LatviaService.swift
//  safeFLY
//
//  Latvia drone geo-zones: the official UAS geographical zone data set published by SJSC
//  "Latvijas gaisa satiksme" (LGS, the Latvian air navigation service provider) under Cabinet
//  Regulation No. 248 of 23 April 2024 ("Bezpilota gaisa kuģu lidojumu noteikumi").
//
//  Source: https://drz.lv/api/v1/export-history/UASZoneVersion (stable URL that always serves
//  the current file), linked from the AIS page https://ais.lgs.lv/page/UAS_geozones and from
//  AIP Latvia ENR 5.3. Official map: https://airspace.lv/drones.
//  The app downloads it through the gruettecloud proxy (`?country=LV`): upstream is ~13.8 MB of
//  pretty-printed JSON with no gzip, refreshed several times a day, so the server job minifies
//  it (~4.4 MB) and drops validity periods that already ended. The shape is unchanged, so this
//  parser reads the raw upstream file just the same.
//
//  Licence: Regulation No. 248 point 45: LGS makes the information "available free of charge
//  if it is not processed and further distributed to third parties to gain commercial
//  benefit"; point 46: commercial reuse needs an agreement with LGS (and may be charged for).
//  safeFLY is free and open source and sells nothing, so this is the free, non-commercial case.
//  If the app is ever monetised, an agreement with LGS is required first.
//
//  Verified facts (19 Dec 2026, file UASZoneVersion_2026_12_19T11_38_56Z, 457 features):
//  - Standard ED-269 envelope {title, zoneCount, description, features}; every feature `type`
//    COMMON, `country` LVA; all geometries are Polygons in metres, floors always AGL.
//  - restriction: 366 REQ_AUTHORISATION, 63 CONDITIONAL, 24 PROHIBITED, 4 NO_RESTRICTION. The
//    enum is meaningful (it matches the zone-type letter in the names: P/R/N/I, and the message
//    text), so it is used directly.
//  - reason: 264 SENSITIVE, 95 AIR_TRAFFIC, 31 OTHER (+39 OTHER combined), 22 NATURE, 5 PRIVACY,
//    1 POPULATION. otherReasonInfo is "MILITARY" for 68 zones.
//  - Every zone is time-bound: `applicability` is always `permanent: NO` with start/end dates
//    (zones last at most two years by law, point 13.4), and the file carries the NEXT version of
//    a zone next to the current one (same name, consecutive periods), plus short military and
//    event areas that only exist for a few hours. 26 periods have a daily schedule (UTC).
//    So the verdict depends on `now`: see `LVZoneTimeline`.
//  - extendedProperties.messageEng carries an English version of every message (457/457).
//
//  Law summary (details and sources in the integration notes): Latvia applies Regulation (EU)
//  2019/947; Regulation No. 248 adds the zone regime above and a general duty to avoid flying
//  over people, traffic, animals, buildings and structures (point 2). Nature: the Nature
//  Conservation Agency (DAP) can request zones over protected territories (point 30) and 22 of
//  them are in this file, but several individual protection regulations go further (e.g.
//  Ķemeri National Park, Regulation No. 601 point 9.6: no flights below 300 m over the whole
//  park without DAP permission), so the EU Natura 2000 overlay is recommended on top.
//

import Foundation

// MARK: - Raw decode

nonisolated struct LVDroneZoneFile: Decodable, Sendable {
    let title: String?
    let features: [LVLossyZone]
}

// One feature that failed to decode is dropped instead of failing the whole package. The
// dataset still has to parse into a non-empty list to replace a downloaded copy.
nonisolated struct LVLossyZone: Decodable, Sendable {
    let zone: LVRawZone?

    init(from decoder: Decoder) throws {
        zone = try? LVRawZone(from: decoder)
    }
}

nonisolated struct LVRawAuthority: Decodable, Sendable {
    let name: String?
}

nonisolated struct LVRawSchedule: Decodable, Sendable {
    let day: [String]?
    let startTime: String?
    let endTime: String?
}

nonisolated struct LVRawApplicability: Decodable, Sendable {
    let startDateTime: String?
    let endDateTime: String?
    let schedule: [LVRawSchedule]?
}

nonisolated struct LVRawExtendedProperties: Decodable, Sendable {
    let messageEng: String?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        messageEng = try? c.decodeIfPresent(String.self, forKey: .messageEng)
    }

    private enum CodingKeys: String, CodingKey {
        case messageEng
    }
}

nonisolated struct LVRawZone: Decodable, Sendable {
    let identifier: String?
    let name: String?
    let restriction: String?
    let reason: [String]?
    let otherReasonInfo: String?
    let message: String?
    let zoneAuthority: [LVRawAuthority]?
    let applicability: [LVRawApplicability]?
    let extendedProperties: LVRawExtendedProperties?
    let geometry: [ED269Geometry]

    // Everything but the geometry is decoded leniently, so a field changing type upstream
    // (several are loosely typed, e.g. `region` and `additionalProperties`) cannot drop a zone.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        identifier = try? c.decodeIfPresent(String.self, forKey: .identifier)
        name = try? c.decodeIfPresent(String.self, forKey: .name)
        restriction = try? c.decodeIfPresent(String.self, forKey: .restriction)
        reason = try? c.decodeIfPresent([String].self, forKey: .reason)
        otherReasonInfo = try? c.decodeIfPresent(String.self, forKey: .otherReasonInfo)
        message = try? c.decodeIfPresent(String.self, forKey: .message)
        zoneAuthority = try? c.decodeIfPresent([LVRawAuthority].self, forKey: .zoneAuthority)
        applicability = try? c.decodeIfPresent([LVRawApplicability].self, forKey: .applicability)
        extendedProperties = try? c.decodeIfPresent(LVRawExtendedProperties.self, forKey: .extendedProperties)
        geometry = try c.decode([ED269Geometry].self, forKey: .geometry)
    }

    private enum CodingKeys: String, CodingKey {
        case identifier, name, restriction, reason, otherReasonInfo, message, zoneAuthority
        case applicability, extendedProperties, geometry
    }
}

// MARK: - Parsed model

// A daily active window, in seconds after midnight UTC (the file's schedules are UTC).
// `weekdays` uses Calendar weekday numbers (1 = Sunday); nil means every day.
nonisolated struct LVDailyWindow: Sendable {
    let weekdays: Set<Int>?
    let startSecond: Int
    let endSecond: Int

    func contains(_ date: Date, calendar: Calendar) -> Bool {
        if let weekdays, !weekdays.contains(calendar.component(.weekday, from: date)) {
            return false
        }
        let parts = calendar.dateComponents([.hour, .minute, .second], from: date)
        let second = (parts.hour ?? 0) * 3600 + (parts.minute ?? 0) * 60 + (parts.second ?? 0)
        if startSecond <= endSecond {
            return second >= startSecond && second <= endSecond
        }
        // Overnight window (e.g. 22:00 to 04:00).
        return second >= startSecond || second <= endSecond
    }
}

nonisolated struct LVPeriod: Sendable {
    let start: Date?
    let end: Date?
    // Empty means the zone applies around the clock within [start, end].
    let windows: [LVDailyWindow]

    func covers(_ date: Date) -> Bool {
        if let start, date < start { return false }
        if let end, date > end { return false }
        return true
    }

    func isInsideSchedule(_ date: Date, calendar: Calendar) -> Bool {
        windows.isEmpty || windows.contains { $0.contains(date, calendar: calendar) }
    }

    // A short, one-off period (military exercise, event) as opposed to the up-to-two-year
    // validity every long-term zone carries.
    var isShortTerm: Bool {
        guard let start, let end else { return false }
        return end.timeIntervalSince(start) <= LVZoneTimeline.shortTermLimit
    }
}

nonisolated struct LVZone: Sendable {
    let identifier: String?
    let name: String?
    let restriction: String?
    let reasons: [String]
    let otherReasonInfo: String?
    let messageEnglish: String?
    let messageLatvian: String?
    let authorityName: String?
    let periods: [LVPeriod]
    let geometry: [ED269Geometry]
    let boundingBox: BoundingBox?

    var stableID: String { identifier ?? name ?? "zone" }

    func contains(_ coordinate: MapCoordinate) -> Bool { geometry.contains(coordinate) }

    // Floor of the zone in metres. Every floor in the file is AGL (verified 19 Dec 2026); an
    // AMSL floor cannot be compared with a drone's height, so it counts as unknown.
    var floorMetersAGL: Double? {
        guard let geometry = geometry.first, let lower = geometry.lowerLimit else { return nil }
        let reference = geometry.lowerVerticalReference?.uppercased() ?? "AGL"
        return reference == "AGL" || reference == "SFC" ? lower : nil
    }

    // Zones whose floor is above the 120 m open-category ceiling (Riga CTR segments 4 to 6 from
    // 180/300 m, the eastern border area EVR17B from 150 m) cannot affect an open-category
    // flight and would only paint large areas amber. Same rule as Finland.
    var affectsLowLevelFlight: Bool { (floorMetersAGL ?? 0) <= 120 }
}

// The state of a zone at a given instant, which decides whether and how it is shown.
nonisolated enum LVZoneState: Sendable {
    // In force now. `period` is the period that applies.
    case active(LVPeriod)
    // Inside its validity dates but outside its published daily hours.
    case outsideHours(LVPeriod)
    // Not yet in force, but starting soon.
    case upcoming(LVPeriod)
}

nonisolated enum LVZoneTimeline {
    // Periods up to this long count as one-off temporary restrictions (the longest one-off zone
    // in the file is under a day; every long-term zone runs for months).
    static let shortTermLimit: TimeInterval = 31 * 24 * 3600
    // How far ahead an upcoming one-off zone is shown, like the NOTAM-style temporary areas
    // in Germany and Sweden.
    static let upcomingHorizon: TimeInterval = 7 * 24 * 3600

    static var utcCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        return calendar
    }

    static func state(of zone: LVZone, at now: Date, calendar: Calendar) -> LVZoneState? {
        let current = zone.periods.filter { $0.covers(now) }
        if let inHours = current.first(where: { $0.isInsideSchedule(now, calendar: calendar) }) {
            return .active(inHours)
        }
        if let outside = current.first {
            return .outsideHours(outside)
        }

        // Nothing in force: the next period, if it starts soon. Long-term zones starting later
        // are the successor versions of zones already in force (or seasonal zones, e.g. the
        // bird-breeding bans from February), and are hidden until they apply.
        let next = zone.periods
            .filter { ($0.start ?? .distantPast) > now }
            .min { ($0.start ?? .distantFuture) < ($1.start ?? .distantFuture) }
        if let next, let start = next.start, start.timeIntervalSince(now) <= upcomingHorizon {
            return .upcoming(next)
        }
        return nil
    }

    // Every zone that should be shown at `now`, with its state. An upcoming zone is dropped when
    // a zone of the same name is already active: the file publishes the next version of a zone
    // (new period, same name) next to the current one, which would otherwise show twice.
    static func visibleZones(_ zones: [LVZone], at now: Date) -> [(zone: LVZone, state: LVZoneState)] {
        let calendar = utcCalendar
        let states: [(zone: LVZone, state: LVZoneState)] = zones.compactMap { zone in
            guard zone.affectsLowLevelFlight, let state = state(of: zone, at: now, calendar: calendar) else {
                return nil
            }
            return (zone, state)
        }

        var activeNames = Set<String>()
        for entry in states {
            if case .active = entry.state, let name = entry.zone.name {
                activeNames.insert(name)
            }
        }

        return states.filter { entry in
            if case .upcoming = entry.state, let name = entry.zone.name {
                return !activeNames.contains(name)
            }
            return true
        }
    }
}

// MARK: - Record

struct LatviaFeatureInfoRecord: ProviderRawRecord {
    let zoneName: String?
    let restriction: String?
    let reasons: [String]
    let otherReasonInfo: String?
    let messageEnglish: String?
    let messageLatvian: String?
    let authorityName: String?
    let upperLimit: AltitudeLimit?
    let lowerLimit: AltitudeLimit?
    let floorMetersAGL: Double?
    let boundingBox: BoundingBox?
    let state: LVZoneState

    nonisolated var providerID: String { LatviaProvider.providerID }
}

// MARK: - Provider

final class LatviaProvider: ED269DownloadableProvider, @unchecked Sendable {
    nonisolated static let providerID = "latvia"
    nonisolated static let datasetID = "airspace.uas-zones"

    nonisolated let id = LatviaProvider.providerID

    // Military zones are often published only a day or two ahead, so the package (rebuilt on the
    // server every 4 hours) is refreshed more often than the daily default.
    nonisolated var datasetRefreshInterval: TimeInterval { 6 * 3600 }
    nonisolated var displayName: String {
        NSLocalizedString("LGS", comment: "Latvia provider display name")
    }
    // The data set's own description names its provider; the regulation asks for nothing more.
    nonisolated var attributionName: String {
        "Latvijas gaisa satiksme (LGS)"
    }
    nonisolated let capabilities = ProviderCapabilities(
        supportsRendering: true,
        supportsQuerying: true,
        supportsStatusRefresh: true
    )

    let dataset = ED269DownloadableDataset<LVZone>(
        fileName: "lva_uas_zones.json",
        remoteURL: URL(string: "https://gruettecloud.com/safefly/download-json?country=LV")!,
        parse: LatviaProvider.parse
    )

    nonisolated var datasets: [ProviderDataset] {
        [
            ProviderDataset(
                id: LatviaProvider.datasetID,
                presentation: localizedProviderPresentation(title: "UAS Geographical Zones", groupTitle: "Airspace"),
                capabilities: ProviderDatasetCapabilities(supportsRendering: true, supportsQuerying: true),
                isSelectedByDefault: true
            )
        ]
    }

    // Latvia borders Estonia, Lithuania, Belarus and Russia; a bounding box would spill over.
    nonisolated var coverage: CountryCoverage? { CountryBoundaries.latvia }

    nonisolated func intersects(_ region: MapRegion) -> Bool {
        CountryBoundaries.latvia.intersects(region)
    }

    nonisolated var referenceLinks: [ProviderReferenceLink] {
        [
            ProviderReferenceLink(
                title: "Bezpilota gaisa kuģi | Civilās aviācijas aģentūra",
                url: URL(string: "https://droni.caa.gov.lv/en/")!
            ),
            ProviderReferenceLink(
                title: "airspace.lv/drones",
                url: URL(string: "https://airspace.lv/drones")!
            ),
            ProviderReferenceLink(
                title: "UAS geozones | LGS AIS",
                url: URL(string: "https://ais.lgs.lv/page/UAS_geozones")!
            )
        ]
    }

    nonisolated private static func parse(_ data: Data) throws -> [LVZone] {
        let file = try JSONDecoder().decode(LVDroneZoneFile.self, from: ed269StrippedJSONData(data))
        let dateParser = LatviaDateParser()
        let zones = file.features.compactMap(\.zone).map { raw in
            LatviaProvider.makeZone(raw, dateParser: dateParser)
        }
        guard !zones.isEmpty else {
            throw NSError(domain: "Latvia", code: 1, userInfo: [NSLocalizedDescriptionKey: "No UAS zones in the Latvian data set"])
        }
        return zones
    }

    nonisolated private static func makeZone(_ raw: LVRawZone, dateParser: LatviaDateParser) -> LVZone {
        let periods = (raw.applicability ?? []).map { applicability in
            LVPeriod(
                start: dateParser.date(applicability.startDateTime),
                end: dateParser.date(applicability.endDateTime),
                windows: (applicability.schedule ?? []).compactMap(LatviaProvider.window)
            )
        }

        return LVZone(
            identifier: raw.identifier,
            name: raw.name?.trimmingCharacters(in: .whitespacesAndNewlines),
            restriction: raw.restriction?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(),
            reasons: raw.reason ?? [],
            otherReasonInfo: raw.otherReasonInfo,
            messageEnglish: LatviaProvider.cleaned(raw.extendedProperties?.messageEng),
            messageLatvian: LatviaProvider.cleaned(raw.message),
            authorityName: LatviaProvider.cleaned(raw.zoneAuthority?.first?.name),
            // A zone with no applicability at all is treated as always in force: nothing proves
            // it is dormant.
            periods: periods.isEmpty ? [LVPeriod(start: nil, end: nil, windows: [])] : periods,
            geometry: raw.geometry,
            boundingBox: raw.geometry.boundingBox
        )
    }

    nonisolated private static func cleaned(_ text: String?) -> String? {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text
    }

    // "05:00:00.00Z" style times; days are MON..SUN or ANY.
    nonisolated private static func window(_ schedule: LVRawSchedule) -> LVDailyWindow? {
        guard let start = secondOfDay(schedule.startTime), let end = secondOfDay(schedule.endTime) else { return nil }
        let codes: [String: Int] = ["SUN": 1, "MON": 2, "TUE": 3, "WED": 4, "THU": 5, "FRI": 6, "SAT": 7]
        let days = (schedule.day ?? []).map { $0.uppercased() }
        let weekdays: Set<Int>? = days.isEmpty || days.contains("ANY") ? nil : Set(days.compactMap { codes[$0] })
        return LVDailyWindow(weekdays: weekdays, startSecond: start, endSecond: end)
    }

    nonisolated private static func secondOfDay(_ text: String?) -> Int? {
        guard let text else { return nil }
        let parts = text.prefix(8).split(separator: ":")
        guard parts.count >= 2, let hour = Int(parts[0]), let minute = Int(parts[1]) else { return nil }
        let second = parts.count > 2 ? Int(parts[2]) ?? 0 : 0
        return hour * 3600 + minute * 60 + second
    }

    nonisolated func refreshStatus() async -> ProviderStatusSnapshot {
        let status: ProviderAvailabilityStatus = dataset.isDownloaded ? .available : .downloadRequired
        return ProviderStatusSnapshot(
            providerStatus: status,
            datasetStatuses: [LatviaProvider.datasetID: status],
            brokenLayerIDs: [],
            refreshedAt: Date()
        )
    }

    nonisolated func renderPayloads(
        for request: ProviderRenderRequest,
        selectedDatasetIDs: Set<String>,
        status: ProviderStatusSnapshot
    ) async -> [ProviderRenderPayload] {
        guard dataset.isDownloaded, selectedDatasetIDs.contains(LatviaProvider.datasetID) else { return [] }

        // One instant for the whole pass, so the map and a tap agree on what is in force.
        let visible = LVZoneTimeline.visibleZones(await dataset.features, at: Date())
        var payloads: [ProviderRenderPayload] = []

        for entry in visible {
            if let bbox = entry.zone.boundingBox, !bbox.intersects(request.region) {
                continue
            }
            let verdict = LatviaZoneNormalizer.verdict(
                restriction: entry.zone.restriction, floorMetersAGL: entry.zone.floorMetersAGL, state: entry.state
            )
            guard let style = ED269RenderStyle.forVerdict(verdict) else { continue }

            for ring in entry.zone.geometry.renderRings() {
                payloads.append(.polygon(PolygonRenderPayload(
                    id: "\(id).\(entry.zone.stableID).\(payloads.count)",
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
        guard CountryBoundaries.latvia.contains(request.coordinate) else {
            return .unavailable(reason: .outsideCoverage)
        }
        guard dataset.isDownloaded, selectedDatasetIDs.contains(LatviaProvider.datasetID) else {
            return .unavailable(reason: .providerNoData)
        }

        let coordinate = request.coordinate
        let matches = LVZoneTimeline.visibleZones(await dataset.features, at: Date())
            .filter { entry in
                if let bbox = entry.zone.boundingBox, !bbox.contains(coordinate) {
                    return false
                }
                return entry.zone.contains(coordinate)
            }
            .map { entry -> LatviaFeatureInfoRecord in
                let limits = entry.zone.geometry.altitudeLimits()
                return LatviaFeatureInfoRecord(
                    zoneName: entry.zone.name,
                    restriction: entry.zone.restriction,
                    reasons: entry.zone.reasons,
                    otherReasonInfo: entry.zone.otherReasonInfo,
                    messageEnglish: entry.zone.messageEnglish,
                    messageLatvian: entry.zone.messageLatvian,
                    authorityName: entry.zone.authorityName,
                    upperLimit: limits.upper,
                    lowerLimit: limits.lower,
                    floorMetersAGL: entry.zone.floorMetersAGL,
                    boundingBox: entry.zone.boundingBox,
                    state: entry.state
                )
            }

        if matches.isEmpty {
            return .noMatches
        }

        return .matches(records: matches.map { $0 as any ProviderRawRecord })
    }
}

// Parses the file's "2026-12-19T19:00:00.00Z" timestamps. ISO8601DateFormatter's fractional
// option is strict about the number of digits, so fractions are stripped first (they are
// always zero in the data).
nonisolated struct LatviaDateParser {
    private let formatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    func date(_ text: String?) -> Date? {
        guard let text = text?.trimmingCharacters(in: .whitespaces), !text.isEmpty else { return nil }
        let cleaned = text.replacingOccurrences(of: #"\.\d+"#, with: "", options: .regularExpression)
        return formatter.date(from: cleaned)
    }
}

// MARK: - Normalizer

struct LatviaZoneNormalizer: ZoneFeatureNormalizing, Sendable {
    nonisolated func normalize(records: [any ProviderRawRecord]) -> [ZoneFeature] {
        records.compactMap { record in
            guard let lv = record as? LatviaFeatureInfoRecord else { return nil }
            return normalize(lv)
        }
    }

    nonisolated private func normalize(_ record: LatviaFeatureInfoRecord) -> ZoneFeature {
        let verdict = LatviaZoneNormalizer.verdict(
            restriction: record.restriction, floorMetersAGL: record.floorMetersAGL, state: record.state
        )
        let baseCategory = LatviaZoneNormalizer.determineCategory(
            reasons: record.reasons,
            otherReasonInfo: record.otherReasonInfo,
            authorityName: record.authorityName,
            zoneName: record.zoneName,
            extentKilometers: LatviaZoneNormalizer.extentKilometers(record.boundingBox)
        )
        let category = LatviaZoneNormalizer.effectiveCategory(baseCategory, state: record.state)

        // Every zone ships a meaningful message (lead time, where to apply). The English version
        // is preferred; the Latvian original is the fallback, and both are tagged so the app can
        // translate them. Only a zone with neither gets a localized fallback.
        let sourceText: String?
        let sourceLanguage: String?
        if let english = record.messageEnglish {
            sourceText = english
            sourceLanguage = "en"
        } else if let latvian = record.messageLatvian {
            sourceText = latvian
            sourceLanguage = "lv"
        } else {
            sourceText = NSLocalizedString(
                LatviaZoneNormalizer.fallbackMessageKey(for: category, verdict: verdict),
                comment: "Latvia fallback message"
            )
            sourceLanguage = nil
        }

        return ZoneFeature(
            category: category,
            restrictionLevel: verdict,
            // The zone name is a code ("UAS EVRA RIGA CTR SEGMENT 1 R 0-920m", "UAS NBS 42"), so
            // the authority that grants permission is the readable title; the code goes into
            // the reference line like Sweden's identifiers.
            name: record.authorityName ?? record.zoneName,
            sourceDeclaredType: record.zoneName,
            sourceDeclaredRestriction: sourceText,
            lowerLimit: record.lowerLimit,
            upperLimit: record.upperLimit,
            legalReference: record.zoneName,
            source: SourceProvenance(providerID: record.providerID, sourceLayerID: LatviaProvider.datasetID),
            restrictionSourceLanguage: sourceLanguage,
            supplementaryNote: LatviaZoneNormalizer.supplementaryNote(
                restriction: record.restriction, floorMetersAGL: record.floorMetersAGL, state: record.state
            )
        )
    }

    // Standard ED-269 enum, which LGS fills consistently (it matches the P/R/N/I letter in the
    // zone names and the message text). Two adjustments:
    // - A zone that is not in force right now (outside its hours, or upcoming) is at most
    //   conditional: known, but not a ban yet.
    // - A PROHIBITED band that starts above ground (EVLU LUDZA P 120-610 m, EVR41 ROBO1 P
    //   120-160 m, EVD3 RUMBULA P 50-460 m) does not ban a flight underneath it; the band below
    //   is published as its own zone (R 0-120 m etc.) and carries its own verdict. It drops to
    //   conditional with a note instead of painting the whole footprint red.
    nonisolated static func verdict(
        restriction: String?, floorMetersAGL: Double?, state: LVZoneState
    ) -> FlightAssessmentOutcome {
        let base: FlightAssessmentOutcome
        switch restriction {
        case "PROHIBITED":
            base = .prohibited
        case "NO_RESTRICTION":
            base = .allowed
        default:
            // REQ_AUTHORISATION, CONDITIONAL, and anything unknown.
            base = .conditional
        }

        switch state {
        case .outsideHours, .upcoming:
            return base == .allowed ? .allowed : .conditional
        case .active:
            if base == .prohibited, let floor = floorMetersAGL, floor > 0 {
                return .conditional
            }
            return base
        }
    }

    // One-off zones (military exercises, events, paragliding competitions) read as temporary
    // restrictions, with the clock icon and their window; long-term zones keep their category
    // even though they also carry validity dates.
    nonisolated static func effectiveCategory(_ category: ZoneCategory, state: LVZoneState) -> ZoneCategory {
        switch state {
        case .active(let period):
            return period.isShortTerm ? .temporaryRestrictionActive : category
        case .outsideHours, .upcoming:
            return .temporaryRestrictionInactive
        }
    }

    // The category comes from the reason enum and the responsible authority (the most reliable
    // fields; zone names are codes). Counts from the 19 Dec 2026 file:
    //   NATURE / Dabas aizsardzības pārvalde (22)     → nature reserve
    //   AIR_TRAFFIC with an ICAO aerodrome code (EVxx):
    //     name contains CTR or FIZ (Riga, Lielvārde, Liepāja; 17) → control zone
    //     otherwise (ATZ / heliport / airfield zones; ~45)        → aerodrome
    //   AIR_TRAFFIC otherwise (EVRnn restricted, EVDnn danger areas) → restricted area
    //   hospitals (slimnīca, 2) → hospital; Ieslodzījuma vietu pārvalde (9) → prison;
    //   Valsts policija / municipal police (33) → police; NBS, Ministry of Defence, military
    //   intelligence, otherReasonInfo MILITARY (~75) → military; Valsts robežsardze, state
    //   security services, anti-corruption bureau (~76) → security authority;
    //   AS Augstsprieguma tīkls (30, multi-polygon corridors spanning 100+ km) → power line;
    //   Latvenergo (12, small plant sites) → power plant; Conexus Baltic Grid, RDZ Energy,
    //   Sprādziens (gas and fuel, explosives) → industrial installation; railways (23) →
    //   railway; free ports (3) → shipping installation; Saeima, State Chancellery, Bank of
    //   Latvia, fire and rescue service → authority. Anything else stays a generic restricted
    //   area rather than a guess.
    // A military or security zone wider than `siteExtentLimit` is an operating area, not a site
    // (e.g. "UAS RIGA FIS SECTOR3 N", a ~230 x 270 km NBS notification area over eastern Latvia,
    // or EVR45 SELONIA1, 28 x 37 km), so it reads as a restricted area instead of a "military
    // installation".
    nonisolated static let siteExtentLimit: Double = 10

    nonisolated static func extentKilometers(_ box: BoundingBox?) -> Double? {
        guard let box else { return nil }
        let midLat = (box.minLat + box.maxLat) / 2 * .pi / 180
        let height = (box.maxLat - box.minLat) * 111.0
        let width = (box.maxLon - box.minLon) * 111.0 * cos(midLat)
        return max(height, width)
    }

    nonisolated static func determineCategory(
        reasons: [String],
        otherReasonInfo: String?,
        authorityName: String?,
        zoneName: String?,
        extentKilometers: Double? = nil
    ) -> ZoneCategory {
        let category = siteCategory(
            reasons: reasons, otherReasonInfo: otherReasonInfo, authorityName: authorityName, zoneName: zoneName
        )
        // Pattern matching rather than `==`: ZoneCategory's Equatable conformance is main-actor
        // isolated and this runs nonisolated.
        let isSiteCategory: Bool
        switch category {
        case .militaryInstallation, .securityAuthority: isSiteCategory = true
        default: isSiteCategory = false
        }
        if isSiteCategory, let extentKilometers, extentKilometers > siteExtentLimit {
            return .restrictedArea
        }
        return category
    }

    nonisolated private static func siteCategory(
        reasons: [String],
        otherReasonInfo: String?,
        authorityName: String?,
        zoneName: String?
    ) -> ZoneCategory {
        let reasonSet = Set(reasons.map { $0.uppercased() })
        let auth = (authorityName ?? "")
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "lv"))
        let name = (zoneName ?? "").uppercased()
        let other = (otherReasonInfo ?? "").uppercased()

        if reasonSet.contains("NATURE") || auth.contains("dabas aizsardzibas parvalde") {
            return .natureReserve
        }

        if reasonSet.contains("AIR_TRAFFIC") {
            // Second word of "UAS EVRA RIGA CTR ...": a four-letter ICAO location indicator
            // marks an aerodrome; EVR17A, EVD3 etc. are restricted / danger areas.
            let words = name.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            let code = words.count > 1 && words[0] == "UAS" ? words[1] : (words.first ?? "")
            let isAerodromeCode = code.count == 4 && code.hasPrefix("EV") && code.allSatisfy(\.isLetter)
            if isAerodromeCode {
                return words.contains("CTR") || words.contains("FIZ") ? .controlZone : .aerodrome
            }
            return .restrictedArea
        }

        if auth.contains("slimnica") {
            return .hospital
        }
        if auth.contains("ieslodzijuma vietu parvalde") {
            return .prison
        }
        if auth.contains("policija") {
            return .policeProperty
        }
        if other == "MILITARY" || auth.contains("brunotie speki") || auth.contains("armed forces")
            || auth.contains("aizsardzibas ministrija") || auth.contains("militaras izlukosanas") {
            return .militaryInstallation
        }
        if auth.contains("robezsardz") || auth.contains("drosibas dienest")
            || auth.contains("satversmes aizsardzibas birojs") || auth.contains("korupcijas") {
            return .securityAuthority
        }
        if auth.contains("augstsprieguma tikls") {
            return .powerLine
        }
        if auth.contains("latvenergo") {
            return .powerPlant
        }
        if auth.contains("conexus") || auth.contains("rdz energy") || auth.contains("spradziens") {
            return .industrialInstallation
        }
        if auth.contains("dzelzc") {
            return .railway
        }
        if auth.contains("brivostas") {
            return .shippingInstallation
        }
        if auth.contains("saeima") || auth.contains("latvijas banka") || auth.contains("valsts kaceleja")
            || auth.contains("valsts kanceleja") || auth.contains("ugunsdzesibas") {
            return .authority
        }
        return .restrictedArea
    }

    nonisolated static func fallbackMessageKey(for category: ZoneCategory, verdict: FlightAssessmentOutcome) -> String {
        switch verdict {
        case .prohibited:
            return "LV.NOTE.PROHIBITED"
        case .allowed:
            return "LV.NOTE.INFORMATION"
        case .conditional:
            if case .controlZone = category { return "CONTROL_ZONE_CLEARANCE" }
            return "RESTRICTED_ZONE_CHECK"
        }
    }

    // Always-localized lines under the source text: only when a time-bound zone applies.
    nonisolated static func supplementaryNote(
        restriction: String?, floorMetersAGL: Double?, state: LVZoneState
    ) -> String? {
        var lines: [String] = []

        switch state {
        case .active(let period):
            if period.isShortTerm, let window = windowText(period) {
                lines.append(String(format: NSLocalizedString("LV.TEMP.WINDOW", comment: "Latvia: temporary zone validity window"), window.start, window.end))
            }
            if let hours = hoursText(period) {
                lines.append(String(format: NSLocalizedString("LV.TEMP.HOURS", comment: "Latvia: zone daily hours"), hours))
            }
        case .outsideHours(let period):
            if let hours = hoursText(period) {
                lines.append(String(format: NSLocalizedString("LV.TEMP.OUTSIDE_HOURS", comment: "Latvia: zone not in force at this hour"), hours))
            }
        case .upcoming(let period):
            if let window = windowText(period) {
                lines.append(String(format: NSLocalizedString("LV.TEMP.UPCOMING", comment: "Latvia: zone not in force yet"), window.start, window.end))
            }
        }

        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    // Formatted in Riga time to match airspace.lv regardless of the device's timezone; a
    // window that opens and closes on one day shows the end as a bare time.
    nonisolated private static func windowText(_ period: LVPeriod) -> (start: String, end: String)? {
        guard let start = period.start, let end = period.end else { return nil }
        let riga = TimeZone(identifier: "Europe/Riga")

        let dateTime = DateFormatter()
        dateTime.dateStyle = .medium
        dateTime.timeStyle = .short
        dateTime.timeZone = riga

        var calendar = Calendar(identifier: .gregorian)
        if let riga { calendar.timeZone = riga }

        let endText: String
        if calendar.isDate(start, inSameDayAs: end) {
            let timeOnly = DateFormatter()
            timeOnly.dateStyle = .none
            timeOnly.timeStyle = .short
            timeOnly.timeZone = riga
            endText = timeOnly.string(from: end)
        } else {
            endText = dateTime.string(from: end)
        }
        return (dateTime.string(from: start), endText)
    }

    // The daily hours of a scheduled period in Riga time, e.g. "08:00 to 21:00" or
    // "Mon, Tue, Wed, Thu, Fri 08:00 to 21:00". nil for an around-the-clock period (including
    // the 00:00 to 23:59:59 schedules some aerodrome zones carry).
    nonisolated private static func hoursText(_ period: LVPeriod) -> String? {
        let windows = period.windows.filter { !($0.weekdays == nil && $0.startSecond == 0 && $0.endSecond >= 86_340) }
        guard !windows.isEmpty else { return nil }

        let riga = TimeZone(identifier: "Europe/Riga")
        let time = DateFormatter()
        time.dateStyle = .none
        time.timeStyle = .short
        time.timeZone = riga

        // Converts the UTC second-of-day to Riga time on the period's own date (or today), so
        // daylight saving is applied as it will be in force.
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        let reference = utc.startOfDay(for: max(period.start ?? Date(), Date()))
        let to = NSLocalizedString("LV.TEMP.TIME_RANGE", comment: "Latvia: time range, e.g. 08:00 to 21:00")
        let symbols = time.shortWeekdaySymbols ?? []

        return windows.map { window in
            let startText = time.string(from: reference.addingTimeInterval(TimeInterval(window.startSecond)))
            let endText = time.string(from: reference.addingTimeInterval(TimeInterval(window.endSecond)))
            let range = String(format: to, startText, endText)
            guard let weekdays = window.weekdays, !weekdays.isEmpty, symbols.count == 7 else { return range }
            // Monday-first order for display.
            let days = [2, 3, 4, 5, 6, 7, 1].filter { weekdays.contains($0) }.map { symbols[$0 - 1] }
            return "\(days.joined(separator: ", ")) \(range)"
        }
        .joined(separator: "; ")
    }
}
