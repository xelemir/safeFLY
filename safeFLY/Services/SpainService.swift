//
//  SpainService.swift
//  safeFLY
//
//  Spain drone geo-zones from ENAIRE (the Spanish air navigation service provider), read live
//  from the same public ArcGIS MapServers its official drone map https://drones.enaire.es uses:
//
//      https://servais.enaire.es/insignias/rest/services/NSF/Drones_ZG_Aero_V3/MapServer
//      https://servais.enaire.es/insignias/rest/services/NSF/Drones_ZG_Infra_V0/MapServer
//
//  Both answer `query` without a token (verified 21 Dec 2026, ArcGIS 11.3) and emit GeoJSON, so
//  this works like the Danish provider: polygons per viewport for the map, a point-intersect
//  query per layer for a tap. Geometry goes through the shared `GeoJSONGeometry` bridge.
//
//  Licence: ENAIRE attaches no open licence. The services' metadata only says "AIS", and the
//  enaire.es legal notice reserves rights over the site's content, so written confirmation has
//  been requested (informacion@enaire.es). Same footing as Austria and Romania. Attribution:
//  "ENAIRE".
//
//  What the layers hold (21 Dec 2026) and how they map:
//  - Aero_V3/6  ZG_Aeródromos (1305): the zones around every aerodrome, heliport, ultralight
//    field and Aena airport. Each says up to which height (measured from the aerodrome
//    reference point, not the ground) no coordination is needed, and that above it flight is
//    "NOT permitted except coordination". Conditional. The heights are relative to the ARP, so
//    they are left to the zone's own text instead of being shown as an AGL limit.
//  - Aero_V3/1  ZG_EAC_FIZ (225): controlled airspace (CTR, ATZ, FIZ/RMZ). VLOS is allowed up to
//    60 m AGL outside the aerodrome zones; everything else needs coordination. Conditional,
//    with the 60 m floor (LOWER_VAL_VLOS) shown as the zone's lower limit.
//  - Aero_V3/10 ZG_Restringidas (370): AIP ENR 5.1 areas. P-Prohibida is prohibited ("The
//    flight of RPAS is prohibited"); R-Restringida, TSA and TRA are conditional (the zone's
//    authority, or NOTAM activation, decides); ENR_5_5 are sport aviation and model-flying
//    exemption areas, conditional as a caution.
//  - Aero_V3/2  AVISOS (184): danger areas (conditional), sensitive-fauna areas from AIP ENR 5.6
//    and ATS operating letters (COATS) for regular UAS operations, both of which ENAIRE itself
//    says imply no restriction, so they are `allowed` (not drawn, still listed on a tap).
//  - Aero_V3/3  ZG_RVF (119): restricted for aerial photography (CECAF, Air Staff). Conditional.
//  - Infra_V0/11 ZG_Infraestructuras (14,163): ADIF railway protection zones and two Canary
//    Islands 112 facilities. Conditional (declarative zone or ADIF authorisation below 120 m).
//  - The point layers (0 aerodromes, 4 model-flying sites) duplicate the polygons and are not
//    read. The urban-environment layer (Urbano_V0) is four FIR-wide reminders, not geometry;
//    its rule lives in the residential footnote (RESIDENTIAL.INFO.ES) instead.
//
//  Every layer carries ENAIRE's own drone-relevant floor in metres (`RESTRICCION_LOWER`). Zones
//  that only start above 120 m (upper airspace TRAs, "no VFR" sectors from 1000 ft) cannot touch
//  an open-category flight and are filtered out server-side. Texts: ENAIRE ships every remark in
//  Spanish (`REMARKS_TXT`) and English (`REMARKS_TXT_en`); Spanish devices get Spanish, everyone
//  else English, which the provider-note translation can then carry into the device language.
//

import Foundation

struct SpainFeatureInfoRecord: ProviderRawRecord {
    let layerID: String
    let name: String?
    let code: String?
    let remarks: String?
    let remarksLanguage: String?
    let verdict: FlightAssessmentOutcome
    let category: ZoneCategory
    let lowerLimit: AltitudeLimit?
    let upperLimit: AltitudeLimit?

    nonisolated var providerID: String { SpainProvider.providerID }
}

final class SpainProvider: GeospatialProvider, @unchecked Sendable {
    nonisolated static let providerID = "spain"

    nonisolated let id = SpainProvider.providerID
    nonisolated var displayName: String {
        NSLocalizedString("ENAIRE", comment: "Spain provider display name")
    }
    nonisolated var attributionName: String { "ENAIRE" }
    nonisolated let capabilities = ProviderCapabilities(
        supportsRendering: true,
        supportsQuerying: true,
        supportsStatusRefresh: true
    )

    nonisolated fileprivate enum Kind: Sendable {
        case aerodromes, controlledAirspace, restricted, notices, photography, infrastructure
    }

    nonisolated private struct ZoneLayer: Sendable {
        let id: String
        let url: String
        let datasetID: String
        let kind: Kind
        // Fields the render path needs to classify a polygon. ArcGIS rejects unknown field
        // names, so each layer lists only what it actually has.
        let renderFields: [String]
        // Widest viewport (degrees) the layer is drawn at. Railway buffers are thin strips that
        // number in the thousands per region and are invisible from further out.
        let maxRenderSpan: Double
    }

    nonisolated private static let aero = "https://servais.enaire.es/insignias/rest/services/NSF/Drones_ZG_Aero_V3/MapServer"
    nonisolated private static let infra = "https://servais.enaire.es/insignias/rest/services/NSF/Drones_ZG_Infra_V0/MapServer"

    nonisolated private static let aerodromesDataset = "aviation.aerodromes"
    nonisolated private static let controlledDataset = "aviation.controlled-airspace"
    nonisolated private static let restrictedDataset = "airspace.restricted"
    nonisolated private static let photographyDataset = "security.photography"
    nonisolated private static let infrastructureDataset = "infrastructure.facilities"

    nonisolated private let layers: [ZoneLayer] = [
        ZoneLayer(id: "es.aerodromes", url: "\(aero)/6", datasetID: aerodromesDataset, kind: .aerodromes,
                  renderFields: ["TYPE_CODE"], maxRenderSpan: 6),
        ZoneLayer(id: "es.controlled", url: "\(aero)/1", datasetID: controlledDataset, kind: .controlledAirspace,
                  renderFields: ["TYPE_CODE"], maxRenderSpan: 6),
        ZoneLayer(id: "es.restricted", url: "\(aero)/10", datasetID: restrictedDataset, kind: .restricted,
                  renderFields: ["TYPE_CODE"], maxRenderSpan: 6),
        ZoneLayer(id: "es.notices", url: "\(aero)/2", datasetID: restrictedDataset, kind: .notices,
                  renderFields: ["TYPE_CODE"], maxRenderSpan: 6),
        ZoneLayer(id: "es.photography", url: "\(aero)/3", datasetID: photographyDataset, kind: .photography,
                  renderFields: ["OBJECTID"], maxRenderSpan: 6),
        ZoneLayer(id: "es.infrastructure", url: "\(infra)/11", datasetID: infrastructureDataset, kind: .infrastructure,
                  renderFields: ["type_code"], maxRenderSpan: 0.6)
    ]

    // Drops zones whose drone-relevant floor is above the open-category ceiling.
    nonisolated private static let floorFilter = "RESTRICCION_LOWER IS NULL OR RESTRICCION_LOWER <= 120"

    nonisolated var datasets: [ProviderDataset] {
        [
            ProviderDataset(
                id: SpainProvider.aerodromesDataset,
                presentation: localizedProviderPresentation(title: "Airport & Heliport Zones", groupTitle: "Aviation"),
                capabilities: ProviderDatasetCapabilities(supportsRendering: true, supportsQuerying: true),
                isSelectedByDefault: true
            ),
            ProviderDataset(
                id: SpainProvider.controlledDataset,
                presentation: localizedProviderPresentation(title: "Controlled Airspace", groupTitle: "Aviation"),
                capabilities: ProviderDatasetCapabilities(supportsRendering: true, supportsQuerying: true),
                isSelectedByDefault: true
            ),
            ProviderDataset(
                id: SpainProvider.restrictedDataset,
                presentation: localizedProviderPresentation(title: "Restricted & Danger Areas", groupTitle: "Airspace"),
                capabilities: ProviderDatasetCapabilities(supportsRendering: true, supportsQuerying: true),
                isSelectedByDefault: true
            ),
            ProviderDataset(
                id: SpainProvider.photographyDataset,
                presentation: localizedProviderPresentation(title: "Aerial Photography Zones", groupTitle: "Security"),
                capabilities: ProviderDatasetCapabilities(supportsRendering: true, supportsQuerying: true),
                isSelectedByDefault: true
            ),
            ProviderDataset(
                id: SpainProvider.infrastructureDataset,
                presentation: localizedProviderPresentation(title: "Railways & Critical Infrastructure", groupTitle: "Infrastructure"),
                capabilities: ProviderDatasetCapabilities(supportsRendering: true, supportsQuerying: true),
                isSelectedByDefault: true
            )
        ]
    }

    nonisolated var coverage: CountryCoverage? { CountryBoundaries.spain }

    nonisolated func intersects(_ region: MapRegion) -> Bool {
        CountryBoundaries.spain.intersects(region)
    }

    nonisolated var referenceLinks: [ProviderReferenceLink] {
        [
            ProviderReferenceLink(title: "ENAIRE Drones", url: URL(string: "https://drones.enaire.es/")!),
            ProviderReferenceLink(
                title: "AESA: Drones",
                url: URL(string: "https://www.seguridadaerea.gob.es/es/ambitos/drones")!
            )
        ]
    }

    // MARK: Status

    nonisolated func refreshStatus() async -> ProviderStatusSnapshot {
        let statuses = await withTaskGroup(of: (String, ProviderAvailabilityStatus).self, returning: [(String, ProviderAvailabilityStatus)].self) { group in
            for layer in layers {
                group.addTask {
                    let up = await Self.probe(layer)
                    return (layer.datasetID, up ? .available : .unavailable)
                }
            }
            var collected: [(String, ProviderAvailabilityStatus)] = []
            for await result in group { collected.append(result) }
            return collected
        }

        var datasetStatuses: [String: ProviderAvailabilityStatus] = [:]
        for (datasetID, status) in statuses where datasetStatuses[datasetID] == nil || status == .available {
            datasetStatuses[datasetID] = status
        }

        let values = datasetStatuses.values
        let providerStatus: ProviderAvailabilityStatus
        if values.allSatisfy({ $0 == .available }) {
            providerStatus = .available
        } else if values.contains(.available) {
            providerStatus = .degraded
        } else {
            providerStatus = .unavailable
        }

        return ProviderStatusSnapshot(
            providerStatus: providerStatus,
            datasetStatuses: datasetStatuses,
            brokenLayerIDs: [],
            refreshedAt: Date()
        )
    }

    nonisolated private static func probe(_ layer: ZoneLayer) async -> Bool {
        guard let url = URL(string: "\(layer.url)?f=json"),
              let (data, response) = try? await URLSession.shared.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200 else {
            return false
        }
        // ArcGIS answers errors (e.g. a renamed service) with HTTP 200 and an `error` object.
        struct Probe: Decodable { let error: JSONScalar? }
        return (try? JSONDecoder().decode(Probe.self, from: data))?.error == nil
    }

    // MARK: Rendering

    nonisolated func renderPayloads(
        for request: ProviderRenderRequest,
        selectedDatasetIDs: Set<String>,
        status: ProviderStatusSnapshot
    ) async -> [ProviderRenderPayload] {
        let span = Swift.max(request.region.latitudeDelta, request.region.longitudeDelta)
        let activeLayers = layers.filter {
            selectedDatasetIDs.contains($0.datasetID)
                && status.status(for: $0.datasetID) != .unavailable
                && span <= $0.maxRenderSpan
        }
        guard !activeLayers.isEmpty else { return [] }

        let payloadsByLayer = await withTaskGroup(of: [ProviderRenderPayload].self, returning: [[ProviderRenderPayload]].self) { group in
            for layer in activeLayers {
                group.addTask { await Self.renderLayer(layer, region: request.region) }
            }
            var collected: [[ProviderRenderPayload]] = []
            for await payloads in group { collected.append(payloads) }
            return collected
        }
        return payloadsByLayer.flatMap { $0 }
    }

    nonisolated private static func renderLayer(_ layer: ZoneLayer, region: MapRegion) async -> [ProviderRenderPayload] {
        let minLat = region.center.latitude - region.latitudeDelta / 2
        let maxLat = region.center.latitude + region.latitudeDelta / 2
        let minLon = region.center.longitude - region.longitudeDelta / 2
        let maxLon = region.center.longitude + region.longitudeDelta / 2
        let offset = Swift.max(region.latitudeDelta, region.longitudeDelta) / 1024.0

        var components = URLComponents(string: "\(layer.url)/query")
        components?.queryItems = [
            URLQueryItem(name: "where", value: floorFilter),
            URLQueryItem(name: "geometry", value: "\(minLon),\(minLat),\(maxLon),\(maxLat)"),
            URLQueryItem(name: "geometryType", value: "esriGeometryEnvelope"),
            URLQueryItem(name: "inSR", value: "4326"),
            URLQueryItem(name: "spatialRel", value: "esriSpatialRelIntersects"),
            URLQueryItem(name: "outFields", value: layer.renderFields.joined(separator: ",")),
            URLQueryItem(name: "returnGeometry", value: "true"),
            URLQueryItem(name: "maxAllowableOffset", value: "\(offset)"),
            URLQueryItem(name: "outSR", value: "4326"),
            URLQueryItem(name: "f", value: "geojson")
        ]

        guard let url = components?.url,
              let (data, _) = try? await URLSession.shared.data(from: url),
              let collection = try? JSONDecoder().decode(GeoJSONFeatureCollection<ESRenderProperties>.self, from: data) else {
            return []
        }

        var payloads: [ProviderRenderPayload] = []
        for feature in collection.features {
            let classification = SpainZoneNormalizer.classify(
                kind: layer.kind,
                typeCode: feature.properties.typeCode,
                remarks: nil
            )
            guard let style = ED269RenderStyle.forVerdict(classification.verdict) else { continue }
            for ring in feature.ed269Geometry.renderRings() {
                payloads.append(.polygon(PolygonRenderPayload(
                    id: "\(providerID).\(layer.id).\(payloads.count)",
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

    // MARK: Queries

    nonisolated func query(
        for request: ProviderPointQueryRequest,
        selectedDatasetIDs: Set<String>,
        status: ProviderStatusSnapshot
    ) async -> ProviderQueryOutcome {
        guard CountryBoundaries.spain.contains(request.coordinate) else {
            return .unavailable(reason: .outsideCoverage)
        }

        let activeLayers = layers.filter {
            selectedDatasetIDs.contains($0.datasetID) && status.status(for: $0.datasetID) != .unavailable
        }
        guard !activeLayers.isEmpty else {
            return .unavailable(reason: .providerNoData)
        }

        let recordsByLayer = await withTaskGroup(of: [SpainFeatureInfoRecord].self, returning: [[SpainFeatureInfoRecord]].self) { group in
            for layer in activeLayers {
                group.addTask { await Self.identify(layer: layer, coordinate: request.coordinate) }
            }
            var collected: [[SpainFeatureInfoRecord]] = []
            for await records in group { collected.append(records) }
            return collected
        }

        let records = recordsByLayer.flatMap { $0 }
        return records.isEmpty ? .noMatches : .matches(records: records.map { $0 as any ProviderRawRecord })
    }

    nonisolated private static func identify(layer: ZoneLayer, coordinate: MapCoordinate) async -> [SpainFeatureInfoRecord] {
        var components = URLComponents(string: "\(layer.url)/query")
        components?.queryItems = [
            URLQueryItem(name: "where", value: floorFilter),
            URLQueryItem(name: "geometry", value: "\(coordinate.longitude),\(coordinate.latitude)"),
            URLQueryItem(name: "geometryType", value: "esriGeometryPoint"),
            URLQueryItem(name: "inSR", value: "4326"),
            URLQueryItem(name: "spatialRel", value: "esriSpatialRelIntersects"),
            URLQueryItem(name: "outFields", value: "*"),
            URLQueryItem(name: "returnGeometry", value: "false"),
            URLQueryItem(name: "f", value: "json")
        ]

        guard let url = components?.url,
              let (data, _) = try? await URLSession.shared.data(from: url) else {
            return []
        }

        struct QueryResponse: Decodable {
            struct Feature: Decodable { let attributes: [String: JSONScalar]? }
            let features: [Feature]?
        }
        guard let features = (try? JSONDecoder().decode(QueryResponse.self, from: data))?.features else {
            return []
        }

        let spanish = SpainZoneNormalizer.prefersSpanish
        return features.map { feature in
            let attributes = feature.attributes ?? [:]
            func text(_ key: String) -> String? { attributes[key]?.stringValue }
            func number(_ key: String) -> Double? {
                if case .number(let value)? = attributes[key] { return value }
                return text(key).flatMap(Double.init)
            }

            let rawRemarks = spanish
                ? (text("REMARKS_TXT") ?? text("REMARKS_TXT_en"))
                : (text("REMARKS_TXT_en") ?? text("REMARKS_TXT"))
            let remarks = rawRemarks.map(SpainZoneNormalizer.plainText)
            let classification = SpainZoneNormalizer.classify(
                kind: layer.kind,
                typeCode: text("TYPE_CODE") ?? text("type_code"),
                remarks: text("REMARKS_TXT")
            )

            var lower: AltitudeLimit?
            var upper: AltitudeLimit?
            switch layer.kind {
            case .controlledAirspace:
                // "VLOS operations are permitted at a height maximum of 60m AGL": the zone bites
                // from that height up.
                if let floor = number("LOWER_VAL_VLOS"), floor > 0 {
                    lower = AltitudeLimit(value: String(Int(floor)), unit: "m", reference: "AGL")
                }
            case .restricted, .notices:
                lower = SpainZoneNormalizer.limit(text("NIVEL_INF"))
                upper = SpainZoneNormalizer.limit(text("NIVEL_SUP"))
            case .aerodromes, .photography, .infrastructure:
                // Aerodrome heights are measured from the aerodrome reference point, not the
                // ground; the other two apply across the whole open-category band.
                break
            }

            return SpainFeatureInfoRecord(
                layerID: layer.id,
                name: text("NAME_TXT") ?? text("NOMBRE_50") ?? text("name"),
                code: text("IDENT_TXT") ?? text("identifier"),
                remarks: remarks?.isEmpty == false ? remarks : nil,
                remarksLanguage: rawRemarks == nil ? nil : (spanish ? "es" : "en"),
                verdict: classification.verdict,
                category: classification.category,
                lowerLimit: lower,
                upperLimit: upper
            )
        }
    }
}

// Properties the render path reads; everything is optional because each layer has a different
// subset and missing fields simply fall back to the layer default.
// The aero layers name the field `TYPE_CODE`, the infrastructure layer `type_code`.
nonisolated struct ESRenderProperties: Decodable, Sendable {
    let typeCode: String?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        typeCode = (try? c.decodeIfPresent(String.self, forKey: .upper))
            ?? (try? c.decodeIfPresent(String.self, forKey: .lower))
    }

    private enum CodingKeys: String, CodingKey {
        case upper = "TYPE_CODE"
        case lower = "type_code"
    }
}

// MARK: - Normalizer

struct SpainZoneNormalizer: ZoneFeatureNormalizing, Sendable {
    nonisolated func normalize(records: [any ProviderRawRecord]) -> [ZoneFeature] {
        records.compactMap { record in
            guard let es = record as? SpainFeatureInfoRecord else { return nil }
            return ZoneFeature(
                category: es.category,
                restrictionLevel: es.verdict,
                name: es.name,
                sourceDeclaredType: es.code,
                sourceDeclaredRestriction: es.remarks,
                lowerLimit: es.lowerLimit,
                upperLimit: es.upperLimit,
                legalReference: es.code,
                source: SourceProvenance(providerID: es.providerID, sourceLayerID: es.layerID),
                restrictionSourceLanguage: es.remarksLanguage
            )
        }
    }

    nonisolated static var prefersSpanish: Bool {
        (Locale.preferredLanguages.first.map { String($0.prefix(2)) } ?? "en").lowercased() == "es"
    }

    // Verdict and category from the layer and ENAIRE's own type code (see the file header).
    // `remarks` (Spanish) only refines the category of sport/model-flying areas.
    nonisolated fileprivate static func classify(
        kind: SpainProvider.Kind,
        typeCode: String?,
        remarks: String?
    ) -> (verdict: FlightAssessmentOutcome, category: ZoneCategory) {
        let type = (typeCode ?? "").uppercased()
        switch kind {
        case .aerodromes:
            // AD_* are Aena airports (AD_0, AD_45, AD_CTR_0, AD_ATZ_45, ...); the named types are
            // aerodromes, heliports, ultralight fields and the Pollensa seaplane base.
            return (.conditional, type.hasPrefix("AD_") ? .airport : .aerodrome)
        case .controlledAirspace:
            return (.conditional, .controlZone)
        case .restricted:
            if type.hasPrefix("P-") || type.contains("PROHIBIDA") {
                return (.prohibited, .restrictedArea)
            }
            if type.hasPrefix("TSA") || type == "TRA" {
                return (.conditional, .temporaryRestrictionActive)
            }
            if type == "ENR_5_5" {
                let text = (remarks ?? "").lowercased()
                let isModelFlying = text.contains("exención") || text.contains("aeromodel")
                return (.conditional, isModelFlying ? .modelFlyingField : .recreationalArea)
            }
            return (.conditional, .restrictedArea)
        case .notices:
            if type.contains("FAUNA") {
                // "This does not imply a restriction or authorization for overflight."
                return (.allowed, .birdSanctuary)
            }
            if type == "COATS" {
                // Regular UAS operations under an ATS operating letter: a heads-up only.
                return (.allowed, .restrictedArea)
            }
            return (.conditional, .restrictedArea)
        case .photography:
            return (.conditional, .restrictedArea)
        case .infrastructure:
            // ADIF railway zones are CONDITIONAL, the other sites REQ_AUTHORIZATION; both mean
            // "check the conditions / ask first". type_code names the operator (verified Dec 2026):
            // ADIF (railways, about 14,000 of the 14,163), ENAIRE radars, navaids and radio sites
            // ("Enaire-Radar", "Enaire-DVOR DME", ...), Endesa, Repsol, Moeve, Hispasat,
            // Telefonica, Puerto, the 112 centres, Catastro and the Banco de España.
            return (.conditional, infrastructureCategory(type))
        }
    }

    nonisolated private static func infrastructureCategory(_ type: String) -> ZoneCategory {
        switch true {
        case type.isEmpty, type == "ADIF": return .railway
        case type.hasPrefix("ENDESA"): return .powerPlant
        case type.hasPrefix("PUERTO"): return .shippingInstallation
        case type.hasPrefix("ENAIRE"), type.hasPrefix("REPSOL"), type.hasPrefix("MOEVE"),
             type.hasPrefix("HISPASAT"), type.hasPrefix("TELEFONICA"):
            return .industrialInstallation
        default: return .authority  // 112 centres, Catastro, Banco de España
        }
    }

    // "400ft AGL", "120m AGL", "4000ft ALT", "1000ft AMSL", "FL210". SFC/GND/UNL carry no limit.
    nonisolated static func limit(_ text: String?) -> AltitudeLimit? {
        guard let raw = text?.trimmingCharacters(in: .whitespaces).uppercased(), !raw.isEmpty,
              !["SFC", "GND", "UNL"].contains(raw) else { return nil }
        if raw.hasPrefix("FL") {
            return AltitudeLimit(value: raw, unit: "", reference: nil)
        }
        guard let match = raw.firstMatch(of: /^(\d+(?:[.,]\d+)?)\s*(FT|M)\s*(AGL|AMSL|ALT|MSL)?$/) else {
            return nil
        }
        let value = String(match.1)
        let unit = match.2 == "FT" ? "ft" : "m"
        let reference = match.3.map { $0 == "AGL" ? "AGL" : "AMSL" }
        return AltitudeLimit(value: value, unit: unit, reference: reference)
    }

    // ENAIRE's remarks are HTML fragments (<p>, <b>, <font>, <br>, &nbsp;). Paragraph breaks are
    // kept, everything else is flattened to plain text.
    nonisolated static func plainText(_ html: String) -> String {
        var text = html
            .replacingOccurrences(of: #"<\s*(br|/p|/li|/div)\s*/?>"#, with: "\n", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: #"<[^>]+>"#, with: " ", options: .regularExpression)
        for (entity, value) in [("&nbsp;", " "), ("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"),
                                ("&quot;", "\""), ("&#39;", "'"), ("&#039;", "'")] {
            text = text.replacingOccurrences(of: entity, with: value)
        }
        let lines = text
            .components(separatedBy: "\n")
            .map { $0.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        return lines.joined(separator: "\n")
    }
}
