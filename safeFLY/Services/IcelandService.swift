//
//  IcelandService.swift
//  safeFLY
//
//  Iceland drone geo-zones: the Samgöngustofa (Icelandic Transport Authority) UAS zones,
//  served as WFS layer `samgongustofa:dronemap_ice_json` from the Náttúrufræðistofnun GeoServer:
//  https://gis.natt.is/geoserver/samgongustofa/ows?service=WFS&version=2.0.0&request=GetFeature
//    &typeName=samgongustofa:dronemap_ice_json&outputFormat=application/json
//  This exact URL is the "downloadZoneURL" of the official drone map (kort.gis.is/mapview/?app=dronar,
//  linked from island.is/dronakort), whose visible layer `dronemap_ice_geom` holds the same zones
//  merged per site. The sibling layer `dronemap_isl_geom` ("Drónabann", 271 zones, all CONDITIONAL)
//  is not used by the official map and is deliberately not read.
//
//  Licence: the WFS capabilities name https://www.natt.is/en/resources/open-data as the access
//  constraint, which publishes the Institute's open data under CC BY 4.0 (credit author + dataset
//  + licence). Attribution: "Samgöngustofa / Náttúrufræðistofnun, CC BY 4.0".
//
//  Payload shape (verified 19 Dec 2026: HTTP 200, application/json, 1.84 MB, valid TLS, 220
//  features): a GeoJSON FeatureCollection whose top-level `geometry` is in a projected Icelandic
//  grid (ISN93-like metres) even though the response claims EPSG:4326, so it is ignored. The
//  usable data is in the properties, ED-269 style, with two fields stringified as JSON:
//    identifier "UGZ-1"..."UGZ-220", country "ISL", type "COMMON" (220), restriction
//    "REQ_AUTHORISATION" (220), applicability {"permanent":"YES"} (220), message "No drone flights
//    allowed in this area." (220, identical everywhere), zoneauthority "{name,email,phone,purpose}",
//    geometry "{upperLimit 120, lowerLimit 0, uomDimensions M, AGL/AGL, horizontalProjection}" in
//    WGS84 lon/lat, horizontalProjection.type Polygon (177) or MultiPolygon (43).
//  There is no `reason` field, so categories come from the zone authority (see `category`).
//
//  Law (EEA, not EU): Regulation (EU) 2019/947 and 2019/945 apply via EEA Joint Committee
//  decision 115/2023 and are implemented by Reglugerð 1360/2024 (in force 29 Nov 2024, replacing
//  990/2017). Art. 3a: no flight within 150 m of sensitive public infrastructure (power plants and
//  substations, Alþingi, presidential residences, ministries, embassies, police stations, prisons,
//  hospitals) without the owner's or operator's permission. Art. 3c: no flight at airports or in
//  the drone ban zones around scheduled airports without the operator's permission, except below
//  the highest obstacles within 50 m. Art. 3b: near homes only the general property, privacy and
//  data protection law applies (no territorial residential rule). Protected areas: drone use needs
//  a Náttúruverndarstofnun permit, and at the "group 1" sites (Gullfoss, Geysir, ...) permits are
//  only issued for commercial work. Every zone in the feed is therefore "flying needs someone's
//  permission", which is exactly `.conditional`.
//

import Foundation

// MARK: - Raw payload

nonisolated struct ISZoneFile: Decodable, Sendable {
    let features: [ISRawFeature]
}

// Only the properties are read: the GeoJSON geometry is in projected metres (see header).
nonisolated struct ISRawFeature: Decodable, Sendable {
    let properties: ISRawProperties
}

nonisolated struct ISRawProperties: Decodable, Sendable {
    let identifier: String?
    let name: String?
    let type: String?
    let restriction: String?
    let message: String?
    // Stringified JSON objects in the source.
    let zoneauthority: String?
    let geometry: String?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        identifier = try? c.decodeIfPresent(String.self, forKey: .identifier)
        name = try? c.decodeIfPresent(String.self, forKey: .name)
        type = try? c.decodeIfPresent(String.self, forKey: .type)
        restriction = try? c.decodeIfPresent(String.self, forKey: .restriction)
        message = try? c.decodeIfPresent(String.self, forKey: .message)
        zoneauthority = try? c.decodeIfPresent(String.self, forKey: .zoneauthority)
        geometry = try? c.decodeIfPresent(String.self, forKey: .geometry)
    }

    private enum CodingKeys: String, CodingKey {
        case identifier, name, type, restriction, message, zoneauthority, geometry
    }
}

nonisolated struct ISZoneAuthority: Decodable, Sendable {
    let name: String?
}

// The ED-269 geometry object embedded (as a string) in each feature's properties. Unlike the
// shared `ED269Geometry`, its projection may be a MultiPolygon, so it is decoded here and then
// split into plain ED-269 polygons for the shared geometry engine.
nonisolated struct ISEmbeddedGeometry: Decodable, Sendable {
    let upperLimit: Double?
    let lowerLimit: Double?
    let uomDimensions: String?
    let upperVerticalReference: String?
    let lowerVerticalReference: String?
    let horizontalProjection: ISEmbeddedProjection
}

nonisolated struct ISEmbeddedProjection: Decodable, Sendable {
    let type: String
    let center: [Double]?
    let radius: Double?
    // Normalised to a list of polygons (each: exterior ring + holes, points [lon, lat]).
    let polygons: [[[[Double]]]]

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        type = try c.decode(String.self, forKey: .type)
        center = try? c.decodeIfPresent([Double].self, forKey: .center)
        radius = try? c.decodeIfPresent(Double.self, forKey: .radius)
        switch type {
        case "MultiPolygon":
            polygons = try c.decode([[[[Double]]]].self, forKey: .coordinates)
        case "Polygon":
            polygons = [try c.decode([[[Double]]].self, forKey: .coordinates)]
        default:
            polygons = []
        }
    }

    private enum CodingKeys: String, CodingKey {
        case type, center, radius, coordinates
    }
}

// MARK: - Parsed zone

nonisolated struct ISZone: Sendable {
    let identifier: String?
    let name: String?
    let restriction: String?
    let message: String?
    let authorityName: String?
    let geometry: [ED269Geometry]
    let boundingBox: BoundingBox?
    let upperLimit: AltitudeLimit?
    let lowerLimit: AltitudeLimit?
    // Lowest floor in metres, to skip zones that cannot affect an open-category flight.
    let lowerMeters: Double

    var stableID: String { identifier ?? name ?? "zone" }
    func contains(_ coordinate: MapCoordinate) -> Bool { geometry.contains(coordinate) }
    var affectsLowLevelFlight: Bool { lowerMeters <= 120 }
}

struct IcelandFeatureInfoRecord: ProviderRawRecord {
    let identifier: String?
    let name: String?
    let restriction: String?
    let message: String?
    let authorityName: String?
    let upperLimit: AltitudeLimit?
    let lowerLimit: AltitudeLimit?

    nonisolated var providerID: String { IcelandProvider.providerID }
}

// MARK: - Provider

final class IcelandProvider: ED269DownloadableProvider, @unchecked Sendable {
    nonisolated static let providerID = "iceland"
    nonisolated static let datasetID = "airspace.uas-zones"

    nonisolated let id = IcelandProvider.providerID
    nonisolated var displayName: String {
        NSLocalizedString("Samgöngustofa", comment: "Iceland provider display name")
    }
    // CC BY 4.0 asks for the author, the dataset and the licence.
    nonisolated var attributionName: String { "Samgöngustofa / Náttúrufræðistofnun, CC BY 4.0" }
    nonisolated let capabilities = ProviderCapabilities(
        supportsRendering: true,
        supportsQuerying: true,
        supportsStatusRefresh: true
    )

    // Fetched directly: HTTPS with a valid certificate, plain JSON, under 2 MB, and the URL is
    // the official map's own download link.
    let dataset = ED269DownloadableDataset<ISZone>(
        fileName: "isl_uas_zones.json",
        remoteURL: URL(string: "https://gis.natt.is/geoserver/samgongustofa/ows?service=WFS&version=2.0.0&request=GetFeature&typeName=samgongustofa:dronemap_ice_json&outputFormat=application/json")!,
        parse: IcelandProvider.parse
    )

    nonisolated var datasets: [ProviderDataset] {
        [
            ProviderDataset(
                id: IcelandProvider.datasetID,
                presentation: localizedProviderPresentation(title: "UAS Geographical Zones", groupTitle: "Airspace"),
                capabilities: ProviderDatasetCapabilities(supportsRendering: true, supportsQuerying: true),
                isSelectedByDefault: true
            )
        ]
    }

    nonisolated var coverage: CountryCoverage? { CountryBoundaries.iceland }

    nonisolated func intersects(_ region: MapRegion) -> Bool {
        CountryBoundaries.iceland.intersects(region)
    }

    nonisolated var referenceLinks: [ProviderReferenceLink] {
        [
            ProviderReferenceLink(
                title: "Reglur um drónaflug | Ísland.is",
                url: URL(string: "https://island.is/dronareglur")!
            ),
            ProviderReferenceLink(
                title: "Drónakort | Ísland.is",
                url: URL(string: "https://island.is/dronakort")!
            )
        ]
    }

    // Decodes the WFS response and bridges each zone's embedded ED-269 geometry into the shared
    // engine. A payload that yields no usable zone throws, so a broken response never replaces a
    // good local copy.
    nonisolated private static func parse(_ data: Data) throws -> [ISZone] {
        let file = try JSONDecoder().decode(ISZoneFile.self, from: ed269StrippedJSONData(data))
        let decoder = JSONDecoder()

        let zones = file.features.compactMap { feature -> ISZone? in
            let props = feature.properties
            guard let geometryJSON = props.geometry?.data(using: .utf8),
                  let embedded = try? decoder.decode(ISEmbeddedGeometry.self, from: geometryJSON) else {
                return nil
            }

            let geometry = IcelandProvider.bridge(embedded)
            guard !geometry.isEmpty else { return nil }

            let authority = props.zoneauthority
                .flatMap { $0.data(using: .utf8) }
                .flatMap { try? decoder.decode(ISZoneAuthority.self, from: $0) }?
                .name

            let limits = IcelandZoneNormalizer.limits(for: embedded)
            return ISZone(
                identifier: props.identifier,
                name: props.name,
                restriction: props.restriction,
                message: props.message,
                authorityName: authority,
                geometry: geometry,
                boundingBox: geometry.boundingBox,
                upperLimit: limits.upper,
                lowerLimit: limits.lower,
                lowerMeters: IcelandZoneNormalizer.meters(embedded.lowerLimit, uom: embedded.uomDimensions) ?? 0
            )
        }

        guard !zones.isEmpty else {
            throw NSError(domain: "Iceland", code: 1, userInfo: [NSLocalizedDescriptionKey: "No usable zones in Samgöngustofa payload"])
        }
        return zones
    }

    // One plain ED-269 Polygon (or Circle) per part, so the shared contains/bbox/render code
    // handles MultiPolygons and holes without changes.
    nonisolated private static func bridge(_ embedded: ISEmbeddedGeometry) -> [ED269Geometry] {
        let projection = embedded.horizontalProjection
        func make(_ horizontal: ED269HorizontalProjection) -> ED269Geometry {
            ED269Geometry(
                upperLimit: embedded.upperLimit,
                lowerLimit: embedded.lowerLimit,
                uomDimensions: embedded.uomDimensions,
                upperVerticalReference: embedded.upperVerticalReference,
                lowerVerticalReference: embedded.lowerVerticalReference,
                horizontalProjection: horizontal
            )
        }

        if projection.type == "Circle", let center = projection.center, center.count >= 2, let radius = projection.radius {
            return [make(ED269HorizontalProjection(type: "Circle", center: center, radius: radius, coordinates: nil))]
        }
        return projection.polygons
            .filter { ($0.first?.count ?? 0) >= 3 }
            .map { make(ED269HorizontalProjection(type: "Polygon", center: nil, radius: nil, coordinates: $0)) }
    }

    nonisolated func refreshStatus() async -> ProviderStatusSnapshot {
        let status: ProviderAvailabilityStatus = dataset.isDownloaded ? .available : .downloadRequired
        return ProviderStatusSnapshot(
            providerStatus: status,
            datasetStatuses: [IcelandProvider.datasetID: status],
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
              selectedDatasetIDs.contains(IcelandProvider.datasetID) else { return [] }

        var payloads: [ProviderRenderPayload] = []
        for zone in await dataset.features {
            guard zone.affectsLowLevelFlight else { continue }
            if let bbox = zone.boundingBox, !bbox.intersects(request.region) { continue }
            let verdict = IcelandZoneNormalizer.verdict(for: zone.restriction)
            guard let style = ED269RenderStyle.forVerdict(verdict) else { continue }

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
        guard CountryBoundaries.iceland.contains(request.coordinate) else {
            return .unavailable(reason: .outsideCoverage)
        }
        guard dataset.isDownloaded,
              selectedDatasetIDs.contains(IcelandProvider.datasetID) else {
            return .unavailable(reason: .providerNoData)
        }

        let coordinate = request.coordinate
        let matches = await dataset.features
            .filter { zone in
                guard zone.affectsLowLevelFlight else { return false }
                if let bbox = zone.boundingBox, !bbox.contains(coordinate) { return false }
                return zone.contains(coordinate)
            }
            .map { zone -> IcelandFeatureInfoRecord in
                IcelandFeatureInfoRecord(
                    identifier: zone.identifier,
                    name: zone.name,
                    restriction: zone.restriction,
                    message: zone.message,
                    authorityName: zone.authorityName,
                    upperLimit: zone.upperLimit,
                    lowerLimit: zone.lowerLimit
                )
            }

        return matches.isEmpty ? .noMatches : .matches(records: matches.map { $0 as any ProviderRawRecord })
    }
}

// MARK: - Normalizer

struct IcelandZoneNormalizer: ZoneFeatureNormalizing, Sendable {
    nonisolated private static let regulationURL = URL(string: "https://island.is/reglugerdir/nr/1360-2024")
    nonisolated private static let protectedAreaRulesURL = URL(string: "https://www.nattura.is/stofnunin/reglur-um-notkun-drona")

    nonisolated func normalize(records: [any ProviderRawRecord]) -> [ZoneFeature] {
        records.compactMap { record in
            guard let isRecord = record as? IcelandFeatureInfoRecord else { return nil }
            let category = IcelandZoneNormalizer.category(authorityName: isRecord.authorityName, name: isRecord.name)
            let verdict = IcelandZoneNormalizer.verdict(for: isRecord.restriction)
            let legal = IcelandZoneNormalizer.legalReference(for: category)

            return ZoneFeature(
                category: category,
                restrictionLevel: verdict,
                name: isRecord.name,
                sourceDeclaredType: isRecord.identifier,
                // The feed's only message ("No drone flights allowed in this area.") is identical on
                // all 220 zones and contradicts its own REQ_AUTHORISATION enum, so a localized note
                // naming the actual Icelandic rule is shown instead.
                sourceDeclaredRestriction: IcelandZoneNormalizer.note(for: category),
                lowerLimit: isRecord.lowerLimit,
                upperLimit: isRecord.upperLimit,
                legalReference: legal?.text,
                legalReferenceURL: legal?.url,
                source: SourceProvenance(providerID: isRecord.providerID, sourceLayerID: IcelandProvider.providerID),
                restrictionSourceLanguage: nil
            )
        }
    }

    // Standard ED-269 restriction enum → flight verdict. The live feed is uniformly
    // REQ_AUTHORISATION, which matches the law: every zone type in it (art. 3a infrastructure,
    // art. 3c airports, protected areas) is closed only "without permission" of its owner,
    // operator or the nature agency. So none is shown as green and none as a flat ban.
    nonisolated static func verdict(for restriction: String?) -> FlightAssessmentOutcome {
        switch restriction {
        case "PROHIBITED":
            return .prohibited
        case "NO_RESTRICTION":
            return .allowed
        case "REQ_AUTHORISATION", "REQ_AUTHORIZATION", "CONDITIONAL":
            return .conditional
        default:
            return .conditional
        }
    }

    // The feed has no `reason` codes, but its zone authority is reliable and specific. Counts
    // in the 19 Dec 2026 feed (220 zones):
    //   ÍSAVÍA 13 (airports, names end in "flugvöllur")            → airport
    //   Lögreglan á/í ... 72 (police stations)                     → policeProperty
    //   "<Country> Sendiráð" 14 (embassies)                        → diplomaticMission
    //   "Fangelsið ... Fangelsi" 4 (prisons)                       → prison
    //   Landspítalinn 5 (hospitals)                                → hospital
    //   Náttúruverndarstofnun 37 (protected sites incl. the
    //     Vatnajökull National Park areas Skaftafell, Askja, ...)  → natureReserve
    //   ...ráðuneyti 24 + Alþingi 2 (ministries, parliament)      → authority
    //   Landsvirkjun, Orka Náttúrunnar, HS Orka, Orkusalan, ... 49
    //     (hydro and geothermal 48 → powerPlant, the Þykkvabær
    //     wind turbines 1 → windFarm)
    // Anything not matched stays a generic restricted area (0 zones today).
    nonisolated static func category(authorityName: String?, name: String?) -> ZoneCategory {
        let auth = (authorityName ?? "").lowercased()
        let zone = (name ?? "").lowercased()
        let both = auth + " " + zone

        if auth.contains("ísavía") || auth.contains("isavia") || zone.contains("flugvöll") {
            return .airport
        }
        if auth.hasPrefix("lögregla") || auth.hasPrefix("lögreglan") {
            return .policeProperty
        }
        if both.contains("sendiráð") {
            return .diplomaticMission
        }
        if both.contains("fangelsi") {
            return .prison
        }
        if auth.contains("landspítal") || both.contains("sjúkrahús") {
            return .hospital
        }
        if auth.contains("náttúruvernd") || auth.contains("vatnajökulsþjóðgarð") {
            return .natureReserve
        }
        if auth.contains("ráðuneyti") || auth == "alþingi" || auth.contains("forseta") {
            return .authority
        }
        if zone.contains("vindmyll") || zone.contains("vindorku") {
            return .windFarm
        }
        if ["virkj", "orka", "orku", "stöð", "mjólká"].contains(where: { both.contains($0) }) {
            return .powerPlant
        }
        return .restrictedArea
    }

    nonisolated static func note(for category: ZoneCategory) -> String {
        switch category {
        case .airport:
            return NSLocalizedString("IS.NOTE.AIRPORT", comment: "Iceland advisory: airport drone ban zone")
        case .natureReserve, .nationalPark:
            return NSLocalizedString("IS.NOTE.PROTECTED_AREA", comment: "Iceland advisory: protected area")
        case .policeProperty, .diplomaticMission, .prison, .hospital, .authority, .powerPlant, .windFarm:
            return NSLocalizedString("IS.NOTE.INFRASTRUCTURE", comment: "Iceland advisory: sensitive public infrastructure")
        default:
            return NSLocalizedString("RESTRICTED_ZONE_CHECK", comment: "Generic restricted zone advisory")
        }
    }

    // The provision behind each zone type. Regulation citations stay untranslated (proper names).
    nonisolated static func legalReference(for category: ZoneCategory) -> (text: String, url: URL?)? {
        switch category {
        case .airport:
            return ("Reglugerð 1360/2024, 3. gr. c", regulationURL)
        case .natureReserve, .nationalPark:
            return ("Náttúruverndarstofnun", protectedAreaRulesURL)
        case .policeProperty, .diplomaticMission, .prison, .hospital, .authority, .powerPlant, .windFarm:
            return ("Reglugerð 1360/2024, 3. gr. a", regulationURL)
        default:
            return nil
        }
    }

    // Vertical extent with its real unit. The feed uses metres AGL (120 / 0 on every zone);
    // feet are converted so the shown value is always metres.
    nonisolated static func limits(for geometry: ISEmbeddedGeometry) -> (upper: AltitudeLimit?, lower: AltitudeLimit?) {
        let upper: AltitudeLimit?
        if let value = meters(geometry.upperLimit, uom: geometry.uomDimensions), value > 0, value < 99_999 {
            upper = AltitudeLimit(value: String(Int(value.rounded())), unit: "m", reference: geometry.upperVerticalReference ?? "AGL")
        } else {
            upper = nil
        }

        let lower: AltitudeLimit?
        if let value = meters(geometry.lowerLimit, uom: geometry.uomDimensions), value > 0 {
            lower = AltitudeLimit(value: String(Int(value.rounded())), unit: "m", reference: geometry.lowerVerticalReference ?? "AGL")
        } else {
            lower = nil
        }
        return (upper, lower)
    }

    nonisolated static func meters(_ value: Double?, uom: String?) -> Double? {
        guard let value else { return nil }
        return (uom ?? "M").uppercased() == "FT" ? value * 0.3048 : value
    }
}
