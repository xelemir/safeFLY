//
//  HeightCeiling.swift
//  safeFLY
//
//  How high a drone gets before a zone begins above it. German control zones 2 and 3 leave the
//  lowest 25 and 45 m free, so the weather there is rated at that height instead of the
//  pilot's usual one.
//

import Foundation

/// One area whose zone only begins at `meters` above ground.
nonisolated struct HeightCeiling: Sendable {
    let meters: Int
    /// Outline and holes, each point [longitude, latitude].
    let rings: [[[Double]]]
    let box: BoundingBox

    func contains(_ coordinate: MapCoordinate) -> Bool {
        box.contains(coordinate) && GeoMath.contains(coordinate, rings: rings)
    }

    /// The lowest height at which one of these zones begins; nil when all reach the ground.
    static func lowest(in features: [ZoneFeature]) -> Int? {
        features.compactMap { feature -> Int? in
            if case .temporaryRestrictionInactive = feature.category { return nil }
            guard let limit = feature.lowerLimit, feature.restrictionLevel.severityRank > 0 else { return nil }
            return metersAboveGround(limit)
        }.min()
    }

    /// Only heights above ground count: one above sea level says nothing without the terrain.
    static func metersAboveGround(_ limit: AltitudeLimit) -> Int? {
        guard let reference = limit.reference?.uppercased(), ["AGL", "GND", "SFC"].contains(reference),
              let value = Double(limit.value.replacingOccurrences(of: ",", with: ".")), value > 0 else { return nil }
        switch limit.unit.lowercased() {
        case "m": return Int(value)
        case "ft": return Int(value * 0.3048)
        default: return nil
        }
    }
}

enum HeightCeilingService {
    private nonisolated struct Properties: Decodable, Sendable {
        let lower_limit_m_agl: Double?
    }

    /// Every German control zone that leaves some metres above ground free, about 50 zones.
    @concurrent nonisolated static func fetch() async throws -> [HeightCeiling] {
        var components = URLComponents(string: "https://uas-betrieb.de/geoservices/dipul/wfs")!
        components.queryItems = [
            URLQueryItem(name: "service", value: "WFS"),
            URLQueryItem(name: "version", value: "2.0.0"),
            URLQueryItem(name: "request", value: "GetFeature"),
            URLQueryItem(name: "typeNames", value: "dipul:kontrollzonen"),
            URLQueryItem(name: "outputFormat", value: "application/json"),
            URLQueryItem(name: "cql_filter", value: "lower_limit_m_agl>0 AND lower_limit_m_agl<100")
        ]
        let (data, response) = try await URLSession.shared.data(for: URLRequest(url: components.url!, timeoutInterval: 15))
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try parse(data)
    }

    nonisolated static func parse(_ data: Data) throws -> [HeightCeiling] {
        try JSONDecoder().decode(GeoJSONFeatureCollection<Properties>.self, from: data).features.flatMap { feature -> [HeightCeiling] in
            guard let meters = feature.properties.lower_limit_m_agl, meters > 0 else { return [] }
            return feature.ed269Geometry.compactMap { geometry in
                guard let rings = geometry.horizontalProjection.coordinates, let box = [geometry].boundingBox else { return nil }
                return HeightCeiling(meters: Int(meters), rings: rings, box: box)
            }
        }
    }
}
