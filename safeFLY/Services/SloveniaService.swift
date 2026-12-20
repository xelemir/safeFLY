//
//  SloveniaService.swift
//  safeFLY
//
//  Slovenia drone geo-zones from CAA Slovenia (Javna agencija za civilno letalstvo Republike
//  Slovenije), the authority that publishes the permanent UAS geographical zones under the
//  "Uredba o izvajanju izvedbene uredbe Komisije (EU) o pravilih in postopkih za upravljanje
//  brezpilotnih zrakoplovov" (Uradni list RS 39/24, in force 25 May 2024).
//
//  Source: https://www.caa.si/geografske-omejitve-za-uas.html links the official 2D map
//  (ArcGIS web app 25ba69037c264c5faa5381174f76f861, web map "UAS GEO ZONES - May 2026"). Its
//  data are public ArcGIS Online hosted feature layers (org 1F2lR3M9nMUYDj5l on services6), one
//  service per zone class, each with its own bilingual Slovenian/English field names. The only
//  file download CAA offers is a KMZ for its 3D app ("izključno za najavo leta", and without the
//  built-up layer), so the layers are the better source.
//
//  Two parts, as two datasets:
//  1. "UAS Geographical Zones": an offline package built nightly by the gruettecloud proxy
//     (`?country=SI`). The job walks the official web app -> web map -> layers (so a newly
//     designated zone class is picked up without an app release), copies every zone's attribute
//     text verbatim into one common schema and adds a `kind` derived from the layer. Verified
//     19 Dec 2026: 130 zones (~1.06 MB) in 17 kinds: powerGrid 32 (ELES substations), airfield 23,
//     prison 14 (URSIKS), aerodrome 12 (VFR), oil 10 (Petrol SERMIN + strategic oil stocks),
//     publicInterestHeliport 7, restricted 5 (LJR4/5/6A-C), heliport 5, port 5 (Luka Koper),
//     ctr 4, airport 4 (IFR: LJLJ/LJPZ/LJMB/LJCE), modelClub 3, mine 2, nationalPark 1 (Triglav),
//     powerPlant 1 (TEŠ), nuclear 1 (NEK Krško), danger 1 (LJD1).
//  2. "Built-up Areas" (sloj POZIDANO): 189,789 polygons of land with buildings or above-ground
//     structures where people are, which art. 14 of the Uredba makes a geographical zone in its
//     own right: open-category flight is prohibited there unless the drone is under 1200 g
//     (C0/C1/C2, or under 250 g without a class), stays at or below 50 m AGL, flies by day only,
//     has the owner's or occupier's consent and the flight is announced to CAA 12 h ahead
//     (uav@caa.si). Far too big to package, so it is point-queried live (the proxy package
//     carries the layer's current URL as `builtUpLayerURL`; a hard-coded fallback covers a
//     missing package). All 189,789 features carry the identical attributes (PREPOVEDANO /
//     FORBIDDEN with the exception above), verified by a group-by on 19 Dec 2026.
//
//  Licence: CAA's terms of use (https://www.caa.si/pogoji-uporabe.html) allow "shranjevanje,
//  reprodukcijo in distribucijo datotek in informacij ... pod pogojem, da je vidno označen vir
//  podatkov in da ostanejo podatki nespremenjeni", with CAA named as the source. The map's own
//  disclaimer adds "Komercialna uporaba posredovanih podatkov ni dovoljena" (commercial use not
//  allowed). safeFLY is free, open source and sells nothing, so attributed, unaltered display is
//  within both. Hence the attribution name, and why the source's own texts are shown verbatim.
//
//  Verdicts: every zone's restriction text is either a prohibition ("prepovedano" / "forbidden" /
//  "prohibited": 117 zones) or not (13: the 4 CTRs "allowed up to a height of 50 m AGL", the 6
//  restricted/danger areas that only say "check NOTAM", 3 model-club zones). Prohibitions map to
//  `.prohibited` (each names the body that can grant an exception, like an ED-269 PROHIBITED zone
//  with an authority), everything else to `.conditional`. Nothing in this dataset is green.
//
//  Nature: Triglav National Park is the only nature zone (designated under art. 18 of the
//  Uredba at the park's request; TNP management plan 2027-2036 draft, ch. 10.11.7). No other
//  protected area carries a drone ban in Slovenian aviation law, so no Natura 2000 backfill (see
//  integration notes). Temporary zones are published by NOTAM only (not in this data).
//

import Foundation

// MARK: - Package model

// One zone's properties as written by the proxy job: the source's own field values copied
// verbatim under common names (the layers spell them differently), plus the derived `kind`.
nonisolated struct SIZoneProperties: Decodable, Sendable {
    let layer: String?
    let layerTitle: String?
    let kind: String?
    let nameSl: String?
    let nameEn: String?
    let partName: String?
    let restrictionSl: String?
    let restrictionEn: String?
    let exceptionSl: String?
    let exceptionEn: String?
    let exceptionInactiveSl: String?
    let exceptionInactiveEn: String?
    let reasonEn: String?
    let regulationSl: String?
    let regulationEn: String?
    let contact: String?
    let info: String?
    let upperMeters: Double?
}

nonisolated struct SIZone: Sendable {
    let properties: SIZoneProperties
    let geometry: [ED269Geometry]
    let boundingBox: BoundingBox?
    let verdict: FlightAssessmentOutcome

    func contains(_ coordinate: MapCoordinate) -> Bool { geometry.contains(coordinate) }
}

// The whole parsed package. The dataset holds exactly one of these, because besides the zones
// the package carries the live built-up layer's current URL.
nonisolated struct SIPackage: Sendable {
    let zones: [SIZone]
    let builtUpLayerURL: URL?
}

nonisolated private struct SIPackageFile: Decodable, Sendable {
    let builtUpLayerURL: String?
    let features: [GeoJSONFeature<SIZoneProperties>]
}

// MARK: - Raw records

struct SloveniaZoneRecord: ProviderRawRecord {
    let properties: SIZoneProperties
    let verdict: FlightAssessmentOutcome

    nonisolated var providerID: String { SloveniaProvider.providerID }
}

// A hit on the live built-up layer, or (`checked == false`) the built-up layer could not be
// asked (offline, timeout, server error) for a point inside Slovenia.
struct SloveniaBuiltUpRecord: ProviderRawRecord {
    let checked: Bool

    nonisolated var providerID: String { SloveniaProvider.providerID }
}

// MARK: - Provider

final class SloveniaProvider: ED269DownloadableProvider, @unchecked Sendable {
    nonisolated static let providerID = "slovenia"
    nonisolated static let zonesDatasetID = "airspace.uas-zones"
    nonisolated static let builtUpDatasetID = "population.built-up"

    // Used only until the first package is downloaded; afterwards the package's own URL wins.
    nonisolated static let fallbackBuiltUpLayerURL = URL(
        string: "https://services6.arcgis.com/1F2lR3M9nMUYDj5l/arcgis/rest/services/Pozidano_built_May24/FeatureServer/0"
    )!

    // The built-up layer is only drawn when zoomed in to street level (the official map shows
    // it below about 1 km too): a town-wide view would mean thousands of polygons per frame.
    nonisolated private static let builtUpRenderMaxDelta = 0.03

    nonisolated let id = SloveniaProvider.providerID
    nonisolated var displayName: String {
        NSLocalizedString("CAA Slovenia", comment: "Slovenia provider display name")
    }
    // The CAA terms require the source to be visibly named as the agency itself.
    nonisolated var attributionName: String {
        "Javna agencija za civilno letalstvo RS (CAA Slovenia)"
    }
    nonisolated let capabilities = ProviderCapabilities(
        supportsRendering: true,
        supportsQuerying: true,
        supportsStatusRefresh: true
    )

    let dataset = ED269DownloadableDataset<SIPackage>(
        fileName: "si_uas_zones.json",
        remoteURL: URL(string: "https://gruettecloud.com/safefly/download-json?country=SI")!,
        parse: SloveniaProvider.parse
    )

    nonisolated var datasets: [ProviderDataset] {
        [
            ProviderDataset(
                id: SloveniaProvider.zonesDatasetID,
                presentation: localizedProviderPresentation(title: "UAS Geographical Zones", groupTitle: "Airspace"),
                capabilities: ProviderDatasetCapabilities(supportsRendering: true, supportsQuerying: true),
                isSelectedByDefault: true
            ),
            ProviderDataset(
                id: SloveniaProvider.builtUpDatasetID,
                presentation: localizedProviderPresentation(title: "SI.DATASET.BUILT_UP", groupTitle: "Population"),
                capabilities: ProviderDatasetCapabilities(supportsRendering: true, supportsQuerying: true),
                isSelectedByDefault: true
            )
        ]
    }

    nonisolated var coverage: CountryCoverage? { CountryBoundaries.slovenia }

    nonisolated func intersects(_ region: MapRegion) -> Bool {
        CountryBoundaries.slovenia.intersects(region)
    }

    nonisolated var referenceLinks: [ProviderReferenceLink] {
        [
            ProviderReferenceLink(
                title: "Geografske omejitve za UAS | CAA",
                url: URL(string: "https://www.caa.si/geografske-omejitve-za-uas.html")!
            ),
            ProviderReferenceLink(
                title: "UAS Geo Zones (CAA Slovenia map)",
                url: URL(string: "https://caa-slovenia.maps.arcgis.com/apps/webappviewer/index.html?id=25ba69037c264c5faa5381174f76f861")!
            )
        ]
    }

    nonisolated private static func parse(_ data: Data) throws -> [SIPackage] {
        let file = try JSONDecoder().decode(SIPackageFile.self, from: ed269StrippedJSONData(data))
        let zones = file.features.compactMap { feature -> SIZone? in
            let geometry = feature.ed269Geometry
            guard !geometry.isEmpty else { return nil }
            return SIZone(
                properties: feature.properties,
                geometry: geometry,
                boundingBox: geometry.boundingBox,
                verdict: SloveniaZoneNormalizer.verdict(for: feature.properties)
            )
        }
        // A package without zones is a broken package: refuse it so a good local copy survives.
        guard !zones.isEmpty else {
            throw NSError(domain: "Slovenia", code: 1, userInfo: [NSLocalizedDescriptionKey: "No zones in package"])
        }
        let builtUpURL = file.builtUpLayerURL.flatMap { URL(string: $0) }
        return [SIPackage(zones: zones, builtUpLayerURL: builtUpURL)]
    }

    @MainActor private func package() async -> SIPackage? {
        await dataset.features.first
    }

    nonisolated private func builtUpLayerURL() async -> URL {
        guard dataset.isDownloaded, let url = await package()?.builtUpLayerURL else {
            return SloveniaProvider.fallbackBuiltUpLayerURL
        }
        return url
    }

    nonisolated func refreshStatus() async -> ProviderStatusSnapshot {
        let zonesStatus: ProviderAvailabilityStatus = dataset.isDownloaded ? .available : .downloadRequired
        // The built-up layer is live; a cheap metadata probe tells whether it answers.
        let builtUpStatus: ProviderAvailabilityStatus = await Self.probe(await builtUpLayerURL()) ? .available : .unavailable
        let providerStatus: ProviderAvailabilityStatus
        if zonesStatus == .available && builtUpStatus == .available {
            providerStatus = .available
        } else if zonesStatus == .available {
            providerStatus = .degraded
        } else {
            providerStatus = zonesStatus
        }
        return ProviderStatusSnapshot(
            providerStatus: providerStatus,
            datasetStatuses: [
                SloveniaProvider.zonesDatasetID: zonesStatus,
                SloveniaProvider.builtUpDatasetID: builtUpStatus
            ],
            brokenLayerIDs: [],
            refreshedAt: Date()
        )
    }

    nonisolated private static func probe(_ layerURL: URL) async -> Bool {
        var components = URLComponents(url: layerURL, resolvingAgainstBaseURL: false)
        components?.queryItems = [URLQueryItem(name: "f", value: "json")]
        guard let url = components?.url,
              let (_, response) = try? await URLSession.shared.data(from: url) else {
            return false
        }
        return (response as? HTTPURLResponse)?.statusCode == 200
    }

    // MARK: Rendering

    nonisolated func renderPayloads(
        for request: ProviderRenderRequest,
        selectedDatasetIDs: Set<String>,
        status: ProviderStatusSnapshot
    ) async -> [ProviderRenderPayload] {
        var payloads: [ProviderRenderPayload] = []

        if dataset.isDownloaded, selectedDatasetIDs.contains(SloveniaProvider.zonesDatasetID),
           let package = await package() {
            for (index, zone) in package.zones.enumerated() {
                if let bbox = zone.boundingBox, !bbox.intersects(request.region) { continue }
                guard let style = ED269RenderStyle.forVerdict(zone.verdict) else { continue }
                for ring in zone.geometry.renderRings() {
                    payloads.append(.polygon(PolygonRenderPayload(
                        id: "\(id).zone.\(index).\(payloads.count)",
                        coordinates: ring,
                        fillColorHex: style.fillColor,
                        fillOpacity: style.fillOpacity,
                        strokeColorHex: style.strokeColor,
                        strokeOpacity: style.strokeOpacity,
                        lineWidth: style.lineWidth
                    )))
                }
            }
        }

        if selectedDatasetIDs.contains(SloveniaProvider.builtUpDatasetID),
           status.status(for: SloveniaProvider.builtUpDatasetID) != .unavailable,
           Swift.max(request.region.latitudeDelta, request.region.longitudeDelta) <= SloveniaProvider.builtUpRenderMaxDelta {
            payloads += await renderBuiltUp(region: request.region)
        }

        return payloads
    }

    nonisolated private func renderBuiltUp(region: MapRegion) async -> [ProviderRenderPayload] {
        let minLat = region.center.latitude - region.latitudeDelta / 2
        let maxLat = region.center.latitude + region.latitudeDelta / 2
        let minLon = region.center.longitude - region.longitudeDelta / 2
        let maxLon = region.center.longitude + region.longitudeDelta / 2
        let offset = Swift.max(region.latitudeDelta, region.longitudeDelta) / 1024.0

        var components = URLComponents(url: await builtUpLayerURL().appendingPathComponent("query"), resolvingAgainstBaseURL: false)
        components?.queryItems = [
            URLQueryItem(name: "geometry", value: "\(minLon),\(minLat),\(maxLon),\(maxLat)"),
            URLQueryItem(name: "geometryType", value: "esriGeometryEnvelope"),
            URLQueryItem(name: "inSR", value: "4326"),
            URLQueryItem(name: "spatialRel", value: "esriSpatialRelIntersects"),
            URLQueryItem(name: "outFields", value: ""),
            URLQueryItem(name: "returnGeometry", value: "true"),
            URLQueryItem(name: "maxAllowableOffset", value: "\(offset)"),
            URLQueryItem(name: "resultRecordCount", value: "2000"),
            URLQueryItem(name: "outSR", value: "4326"),
            URLQueryItem(name: "f", value: "geojson")
        ]

        guard let url = components?.url,
              let (data, _) = try? await URLSession.shared.data(from: url),
              let collection = try? JSONDecoder().decode(GeoJSONFeatureCollection<SIEmptyProperties>.self, from: data) else {
            return []
        }

        // Same hue as any other conditional zone, but lighter: in a town the layer covers most of
        // the screen, and the point-specific zones (heliports, prisons...) must stay readable on top.
        let verdict = SloveniaZoneNormalizer.builtUpVerdict(for: SloveniaZoneNormalizer.currentDroneClass())
        let base = ED269RenderStyle.forVerdict(verdict) ?? .conditional
        var payloads: [ProviderRenderPayload] = []
        for feature in collection.features {
            for ring in feature.ed269Geometry.renderRings() {
                payloads.append(.polygon(PolygonRenderPayload(
                    id: "\(id).builtup.\(payloads.count)",
                    coordinates: ring,
                    fillColorHex: base.fillColor,
                    fillOpacity: 0.12,
                    strokeColorHex: base.strokeColor,
                    strokeOpacity: 0.5,
                    lineWidth: 0.75
                )))
            }
        }
        return payloads
    }

    // MARK: Querying

    nonisolated func query(
        for request: ProviderPointQueryRequest,
        selectedDatasetIDs: Set<String>,
        status: ProviderStatusSnapshot
    ) async -> ProviderQueryOutcome {
        let coordinate = request.coordinate
        guard CountryBoundaries.slovenia.contains(coordinate) else {
            return .unavailable(reason: .outsideCoverage)
        }

        let wantsZones = selectedDatasetIDs.contains(SloveniaProvider.zonesDatasetID) && dataset.isDownloaded
        let wantsBuiltUp = selectedDatasetIDs.contains(SloveniaProvider.builtUpDatasetID)
        guard wantsZones || wantsBuiltUp else {
            return .unavailable(reason: .providerNoData)
        }

        var records: [any ProviderRawRecord] = []

        if wantsZones, let package = await package() {
            for zone in package.zones {
                if let bbox = zone.boundingBox, !bbox.contains(coordinate) { continue }
                if zone.contains(coordinate) {
                    records.append(SloveniaZoneRecord(properties: zone.properties, verdict: zone.verdict))
                }
            }
        }

        if wantsBuiltUp {
            switch await queryBuiltUp(at: coordinate) {
            case .some(true):
                records.append(SloveniaBuiltUpRecord(checked: true))
            case .some(false):
                break
            case .none:
                // Could not ask the layer. Saying nothing would let a tap in the middle of
                // Ljubljana come back green while offline, so say that it was not checked.
                records.append(SloveniaBuiltUpRecord(checked: false))
            }
        }

        return records.isEmpty ? .noMatches : .matches(records: records)
    }

    // true = inside a built-up polygon, false = not, nil = the layer could not be asked.
    nonisolated private func queryBuiltUp(at coordinate: MapCoordinate) async -> Bool? {
        var components = URLComponents(url: await builtUpLayerURL().appendingPathComponent("query"), resolvingAgainstBaseURL: false)
        components?.queryItems = [
            URLQueryItem(name: "geometry", value: "\(coordinate.longitude),\(coordinate.latitude)"),
            URLQueryItem(name: "geometryType", value: "esriGeometryPoint"),
            URLQueryItem(name: "inSR", value: "4326"),
            URLQueryItem(name: "spatialRel", value: "esriSpatialRelIntersects"),
            URLQueryItem(name: "returnCountOnly", value: "true"),
            URLQueryItem(name: "f", value: "json")
        ]

        guard let url = components?.url,
              let (data, response) = try? await URLSession.shared.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200 else {
            return nil
        }

        struct CountResponse: Decodable { let count: Int? }
        // ArcGIS reports errors as HTTP 200 with an `error` object and no `count`.
        guard let count = (try? JSONDecoder().decode(CountResponse.self, from: data))?.count else {
            return nil
        }
        return count > 0
    }
}

// The render path needs geometry only.
nonisolated struct SIEmptyProperties: Decodable, Sendable {}

// MARK: - Normalizer

struct SloveniaZoneNormalizer: ZoneFeatureNormalizing, Sendable {
    nonisolated static let builtUpLegalReference = "Uredba, Uradni list RS 39/24, 14. člen"

    nonisolated func normalize(records: [any ProviderRawRecord]) -> [ZoneFeature] {
        records.compactMap { record in
            if let zone = record as? SloveniaZoneRecord {
                return SloveniaZoneNormalizer.normalize(zone)
            }
            if let builtUp = record as? SloveniaBuiltUpRecord {
                return SloveniaZoneNormalizer.normalize(builtUp)
            }
            return nil
        }
    }

    nonisolated private static func normalize(_ record: SloveniaZoneRecord) -> ZoneFeature {
        let p = record.properties
        let category = category(for: p)
        let sourceText = sourceText(for: p)
        let upper = p.upperMeters.map { AltitudeLimit(value: String(Int($0)), unit: "m", reference: "AGL") }

        return ZoneFeature(
            category: category,
            restrictionLevel: record.verdict,
            name: displayName(for: p),
            sourceDeclaredType: p.layerTitle,
            // The source's own English text when it has one (shown verbatim, translated on
            // demand); otherwise our localized fallback for the kind.
            sourceDeclaredRestriction: sourceText ?? NSLocalizedString(
                fallbackNoteKey(kind: p.kind, verdict: record.verdict), comment: "Slovenia zone advisory"
            ),
            lowerLimit: nil,
            upperLimit: upper,
            legalReference: p.regulationEn ?? p.regulationSl,
            legalReferenceURL: p.info.flatMap { $0.hasPrefix("http") ? URL(string: $0) : nil },
            source: SourceProvenance(providerID: record.providerID, sourceLayerID: p.layer ?? SloveniaProvider.zonesDatasetID),
            restrictionSourceLanguage: sourceText == nil ? nil : "en"
        )
    }

    nonisolated private static func normalize(_ record: SloveniaBuiltUpRecord) -> ZoneFeature {
        let droneClass = currentDroneClass()
        if record.checked {
            let verdict = builtUpVerdict(for: droneClass)
            let noteKey = verdict == .prohibited ? "SI.NOTE.BUILT_UP_C3C4" : "SI.NOTE.BUILT_UP"
            return ZoneFeature(
                category: .populatedArea,
                restrictionLevel: verdict,
                name: NSLocalizedString("SI.BUILT_UP.NAME", comment: "Slovenia built-up area zone name"),
                sourceDeclaredType: "POZIDANO",
                sourceDeclaredRestriction: NSLocalizedString(noteKey, comment: "Slovenia built-up area rule"),
                lowerLimit: nil,
                upperLimit: nil,
                legalReference: builtUpLegalReference,
                source: SourceProvenance(providerID: record.providerID, sourceLayerID: SloveniaProvider.builtUpDatasetID)
            )
        }
        return ZoneFeature(
            category: .populatedArea,
            restrictionLevel: .conditional,
            name: NSLocalizedString("SI.BUILT_UP.UNCHECKED.NAME", comment: "Slovenia built-up layer could not be checked"),
            sourceDeclaredType: nil,
            sourceDeclaredRestriction: NSLocalizedString("SI.NOTE.BUILT_UP_UNCHECKED", comment: "Slovenia built-up layer could not be checked"),
            lowerLimit: nil,
            upperLimit: nil,
            legalReference: builtUpLegalReference,
            source: SourceProvenance(providerID: record.providerID, sourceLayerID: SloveniaProvider.builtUpDatasetID)
        )
    }

    // The art. 14 exception covers drones under 1200 g that are C0, C1, C2 or under 250 g
    // without a class. C3/C4 (up to 25 kg) never qualify, and A3 additionally keeps them 150 m
    // from such areas, so for them the open category is closed here. C2 can weigh up to 4 kg,
    // so it stays conditional and the note spells out the 1200 g limit.
    nonisolated static func builtUpVerdict(for droneClass: DroneClass) -> FlightAssessmentOutcome {
        switch droneClass {
        case .c3, .c4:
            return .prohibited
        case .c0, .c1, .c2:
            return .conditional
        }
    }

    // Read from where DroneSettings persists it (same as DIPULZoneNormalizer.currentDroneClass).
    nonisolated static func currentDroneClass() -> DroneClass {
        let raw = UserDefaults.standard.string(forKey: "droneClass") ?? DroneClass.c0.rawValue
        return DroneClass(rawValue: raw) ?? .c0
    }

    // A zone's verdict from its own restriction text. In the 19 Dec 2026 data every text is one
    // of: "forbidden"/"prohibited"/"prepovedano" (117 zones, all naming who may grant an
    // exception) -> prohibited; "allowed up to a height of 50 m AGL" (4 CTRs), a model-club
    // permit (3) or no text at all (5 restricted + 1 danger area, "check NOTAM") -> conditional.
    // Never `.allowed`: no zone in the data is informational.
    nonisolated static func verdict(for properties: SIZoneProperties) -> FlightAssessmentOutcome {
        let text = [properties.restrictionEn, properties.restrictionSl]
            .compactMap { $0?.lowercased() }
            .joined(separator: " ")
        if text.contains("forbidden") || text.contains("prohibited") || text.contains("prepoved") {
            return .prohibited
        }
        return .conditional
    }

    // Category from the proxy's `kind`, which comes from the layer (service name / map layer
    // title), the only reliable signal: feature names are free text.
    nonisolated static func category(for properties: SIZoneProperties) -> ZoneCategory {
        switch properties.kind {
        case "airport":
            return .airport
        case "aerodrome", "airfield":
            return .aerodrome
        case "ctr":
            return .controlZone
        case "heliport":
            // All 5 are hospital heliports ("Heliport UKC Ljubljana (hospital)", ...).
            return .hospital
        case "publicInterestHeliport":
            // 5 of 7 are hospital helipads, 2 are civil-protection bases (Tolmin, Rudno polje).
            let name = [properties.nameSl, properties.nameEn].compactMap { $0?.lowercased() }.joined(separator: " ")
            if name.contains("bolni") || name.contains("hospital") || name.contains("ukc") {
                return .hospital
            }
            return .aerodrome
        case "nationalPark":
            return .nationalPark
        case "nuclear", "powerPlant":
            return .powerPlant
        case "powerGrid":
            // ELES, the transmission system operator: 32 sites of roughly 300 to 800 m, its
            // substations.
            return .substation
        case "mine", "oil":
            return .industrialInstallation
        case "port":
            return .shippingInstallation
        case "prison":
            return .prison
        case "modelClub":
            return .modelFlyingField
        default:
            // "restricted" (LJR4, LJR5, LJR6A-C), "danger" (LJD1) and any future layer.
            return .restrictedArea
        }
    }

    // English name where the layer has one ("Aerodrome Bovec", "Triglav National Park (TNP)"),
    // else the Slovenian one; a sub-area name (Petrol's "Cevovod" etc.) is appended.
    nonisolated static func displayName(for p: SIZoneProperties) -> String? {
        let base = p.nameEn ?? p.nameSl ?? p.layerTitle
        guard let part = p.partName, let base, part != base else { return base }
        return "\(base) (\(part))"
    }

    // The source's English texts assembled into one paragraph: the restriction, who can grant
    // an exception, the rule outside the aerodrome's operating hours, and the contact. The
    // labels are English like the values they introduce, so the whole paragraph can be machine
    // translated as one source-language text. nil when the zone has no restriction text.
    nonisolated static func sourceText(for p: SIZoneProperties) -> String? {
        guard let restriction = p.restrictionEn ?? p.restrictionSl else { return nil }
        var sentences = [capitalized(restriction)]
        if let exception = p.exceptionEn ?? p.exceptionSl {
            sentences.append("Exception: \(exception)")
        }
        if let inactive = p.exceptionInactiveEn ?? p.exceptionInactiveSl {
            sentences.append("Outside operating hours: \(inactive)")
        }
        if let reason = p.reasonEn {
            sentences.append("Reason: \(reason)")
        }
        if let contact = p.contact {
            sentences.append("Contact: \(contact)")
        }
        return sentences.map(terminated).joined(separator: " ")
    }

    nonisolated static func fallbackNoteKey(kind: String?, verdict: FlightAssessmentOutcome) -> String {
        switch kind {
        case "restricted":
            return "SI.NOTE.RESTRICTED_NOTAM"
        case "danger":
            return "SI.NOTE.DANGER_NOTAM"
        case "ctr":
            return "CONTROL_ZONE_CLEARANCE"
        default:
            return verdict == .prohibited ? "SI.NOTE.PROHIBITED" : "RESTRICTED_ZONE_CHECK"
        }
    }

    nonisolated private static func capitalized(_ text: String) -> String {
        guard let first = text.first else { return text }
        return first.uppercased() + text.dropFirst()
    }

    nonisolated private static func terminated(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let last = trimmed.last else { return trimmed }
        return ".!?".contains(last) ? trimmed : trimmed + "."
    }
}
