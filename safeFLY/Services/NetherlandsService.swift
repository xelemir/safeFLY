//
//  NetherlandsService.swift
//  safeFLY
//
//  Netherlands drone geo-zones: the ministry's ED-318 file, converted to the ED-269 shape by the
//  gruettecloud proxy (`?country=NL2`; plain `NL` serves app versions that predate the CTR zones
//  of November 2026). A copy downloaded by such a version still parses here, just without
//  `conditions`, until the daily refresh replaces it.
//  Point queries use ray-casting (polygons) or geodesic checks (circles) offline.
//  Vector rendering uses MapPolygon payloads.
//

import Foundation
import CoreLocation
import MapKit

nonisolated struct NLDDroneZoneFile: Codable, Sendable {
    let title: String
    let description: String
    let features: [NLDZoneFeature]
}

nonisolated struct NLDZoneFeature: Codable, Sendable {
    let identifier: String
    let country: String
    let name: String
    let type: String
    let restriction: String
    let reason: [String]?
    let message: String?
    // ED-318 restrictionConditions, e.g. "UAS_CATEGORY=[SPECIFIC,CERTIFIED]". Who may fly here.
    let conditions: String?
    let geometry: [ED269Geometry]

    var boundingBox: BoundingBox? { geometry.boundingBox }
    func contains(_ coordinate: MapCoordinate) -> Bool { geometry.contains(coordinate) }
}

struct NetherlandsFeatureInfoRecord: ProviderRawRecord {
    let layerName: String?
    let localType: String?
    let sourceText: String?
    let siteName: String?
    let siteCategory: String?
    let conditions: String?
    let lowerLimit: AltitudeLimit?
    let upperLimit: AltitudeLimit?
    let verdict: FlightAssessmentOutcome

    nonisolated var providerID: String { NetherlandsProvider.providerID }
}

final class NetherlandsProvider: ED269DownloadableProvider, @unchecked Sendable {
    nonisolated static let providerID = "netherlands"

    nonisolated let id = NetherlandsProvider.providerID
    nonisolated var displayName: String {
        NSLocalizedString("LVNL/IenW", comment: "Netherlands provider display name")
    }
    nonisolated var attributionName: String {
        "LVNL/IenW"
    }
    nonisolated let capabilities = ProviderCapabilities(
        supportsRendering: true,
        supportsQuerying: true,
        supportsStatusRefresh: true
    )

    let dataset = ED269DownloadableDataset<NLDZoneFeature>(
        fileName: "nld_uas_zones.json",
        remoteURL: URL(string: "https://gruettecloud.com/safefly/download-json?country=NL2")!,
        parse: NetherlandsProvider.parse
    )

    nonisolated var datasets: [ProviderDataset] {
        [
            ProviderDataset(
                id: "airspace.restricted-zones",
                presentation: localizedProviderPresentation(title: "Restricted Zones", groupTitle: "Airspace"),
                capabilities: ProviderDatasetCapabilities(supportsRendering: true, supportsQuerying: true),
                isSelectedByDefault: true
            ),
            ProviderDataset(
                id: "airspace.landing-sites",
                presentation: localizedProviderPresentation(title: "Landing Sites", groupTitle: "Airspace"),
                capabilities: ProviderDatasetCapabilities(supportsRendering: true, supportsQuerying: true),
                isSelectedByDefault: true
            )
        ]
    }

    // Show attribution only over the real European Netherlands: a bounding box spilled into
    // Belgium and the German Rhineland along the diagonal borders it shares with them.
    nonisolated var coverage: CountryCoverage? { CountryBoundaries.netherlands }

    nonisolated func intersects(_ region: MapRegion) -> Bool {
        CountryBoundaries.netherlands.intersects(region)
    }

    nonisolated var referenceLinks: [ProviderReferenceLink] {
        [
            ProviderReferenceLink(
                title: "Dronevluchten | LVNL",
                url: URL(string: "https://www.lvnl.nl/diensten/dronevluchten")!
            ),
            // map.godrone.nl, not godrone.nl: the bare domain now lands on the Operator Portal.
            ProviderReferenceLink(
                title: "GoDrone",
                url: URL(string: "https://map.godrone.nl/")!
            )
        ]
    }

    nonisolated private static func parse(_ data: Data) throws -> [NLDZoneFeature] {
        try JSONDecoder().decode(NLDDroneZoneFile.self, from: ed269StrippedJSONData(data)).features
    }

    nonisolated func refreshStatus() async -> ProviderStatusSnapshot {
        let status: ProviderAvailabilityStatus = dataset.isDownloaded ? .available : .downloadRequired
        return ProviderStatusSnapshot(
            providerStatus: status,
            datasetStatuses: [
                "airspace.restricted-zones": status,
                "airspace.landing-sites": status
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
        guard dataset.isDownloaded else { return [] }

        let features = await selectedFeatures(in: selectedDatasetIDs)
        var payloads: [ProviderRenderPayload] = []

        for feature in features {
            if let bbox = feature.boundingBox, !bbox.intersects(request.region) {
                continue
            }

            // Zones without limits for the open category (CTR zone 3, everything starting above
            // 120 m) have no style and stay off the map; a tap still explains them.
            guard let style = ED269RenderStyle.forVerdict(NetherlandsZoneNormalizer.verdict(for: feature)) else { continue }

            for ring in feature.geometry.renderRings() {
                payloads.append(.polygon(PolygonRenderPayload(
                    id: "\(feature.identifier).\(payloads.count)",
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
        guard dataset.isDownloaded else {
            return .unavailable(reason: .providerNoData)
        }

        let coordinate = request.coordinate
        let matches = await selectedFeatures(in: selectedDatasetIDs)
            .filter { feature in
                if let bbox = feature.boundingBox, !bbox.contains(coordinate) {
                    return false
                }
                return feature.contains(coordinate)
            }
            .map { feature -> NetherlandsFeatureInfoRecord in
                let datasetID = NetherlandsZoneNormalizer.datasetID(
                    for: NetherlandsZoneNormalizer.determineCategory(name: feature.name, message: feature.message ?? "")
                )
                let limits = feature.geometry.altitudeLimits()
                return NetherlandsFeatureInfoRecord(
                    layerName: datasetID == "airspace.landing-sites" ? "landingsite" : "luchtvaartgebieden",
                    localType: feature.restriction,
                    sourceText: feature.message,
                    siteName: feature.name,
                    siteCategory: feature.type,
                    conditions: feature.conditions,
                    lowerLimit: limits.lower,
                    upperLimit: limits.upper,
                    verdict: NetherlandsZoneNormalizer.verdict(for: feature)
                )
            }

        if matches.isEmpty {
            return .noMatches
        }

        return .matches(records: matches.map { $0 as any ProviderRawRecord })
    }

    // Features whose derived dataset is among the selected ones. Shared by render and query
    // so category → dataset mapping lives in exactly one place.
    @MainActor private func selectedFeatures(in selectedDatasetIDs: Set<String>) async -> [NLDZoneFeature] {
        await dataset.features.filter { feature in
            let category = NetherlandsZoneNormalizer.determineCategory(name: feature.name, message: feature.message ?? "")
            return selectedDatasetIDs.contains(NetherlandsZoneNormalizer.datasetID(for: category))
        }
    }
}

struct NetherlandsZoneNormalizer: ZoneFeatureNormalizing, Sendable {
    nonisolated func normalize(records: [any ProviderRawRecord]) -> [ZoneFeature] {
        records.compactMap { record in
            guard let nldRecord = record as? NetherlandsFeatureInfoRecord else {
                return nil
            }
            return normalize(nldRecord)
        }
    }

    nonisolated private func normalize(_ record: NetherlandsFeatureInfoRecord) -> ZoneFeature {
        let category = NetherlandsZoneNormalizer.determineCategory(name: record.siteName ?? "", message: record.sourceText ?? "")

        // Localize the known Dutch advisory messages here so the presentation layer receives
        // ready-to-show text. Unknown messages pass through as raw Dutch and are tagged so
        // they can still be machine-translated downstream.
        let localized = NetherlandsZoneNormalizer.localizedRestriction(
            name: record.siteName ?? "", message: record.sourceText ?? "", conditions: record.conditions
        )
        // A zone above the open category's ceiling says just that: its own text opens with "banned
        // here", which reads as if it applied on the ground.
        let aboveOpen = NetherlandsZoneNormalizer.startsAboveOpenCategory(record.lowerLimit)
            ? NetherlandsZoneNormalizer.aboveOpenCategoryText(name: record.siteName ?? "")
            : nil

        return ZoneFeature(
            category: category,
            restrictionLevel: record.verdict,
            name: record.siteName,
            sourceDeclaredType: record.siteCategory,
            sourceDeclaredRestriction: aboveOpen ?? localized.text,
            lowerLimit: record.lowerLimit,
            upperLimit: record.upperLimit,
            legalReference: nil,
            source: SourceProvenance(providerID: record.providerID, sourceLayerID: record.layerName ?? "luchtvaartgebieden"),
            restrictionSourceLanguage: aboveOpen == nil ? localized.sourceLanguage : nil
        )
    }

    nonisolated static func isLowFlyZone(message: String) -> Bool {
        message.contains("OPEN A1/2 toegestaan") || message.contains("allowed up to a max height of 30m")
    }

    // The open category ends at 120 m above ground, so a zone starting there or higher (CTR zone 4,
    // the upper military areas) does not restrict it.
    nonisolated static func startsAboveOpenCategory(_ lowerLimit: AltitudeLimit?) -> Bool {
        guard let lowerLimit, lowerLimit.unit == "m", lowerLimit.reference == "AGL",
              let meters = Double(lowerLimit.value) else { return false }
        return meters >= 120
    }

    nonisolated private static func aboveOpenCategoryText(name: String) -> String {
        ctrZone(name: name) == "4"
            ? NSLocalizedString("NLD.NOTE.CTR_ZONE_4", comment: "Dutch CTR zone 4, which starts at the open category's 120 m ceiling")
            : NSLocalizedString("NLD.NOTE.ABOVE_OPEN", comment: "Dutch zone that starts above the open category's 120 m ceiling")
    }

    // Verdict for open-category flights, from the zone's machine-readable conditions. The message
    // text is only the fallback for packages without conditions: the authority's texts have been
    // wrong before (23 military areas were published with the low-flying-route text).
    nonisolated static func verdict(for feature: NLDZoneFeature) -> FlightAssessmentOutcome {
        if startsAboveOpenCategory(feature.geometry.altitudeLimits().lower) {
            return .allowed
        }
        guard let conditions = feature.conditions else {
            return isLowFlyZone(message: feature.message ?? "") ? .conditional : .prohibited
        }
        guard conditions.range(of: #"\bOPEN\b"#, options: .regularExpression) != nil else {
            return .prohibited
        }
        // Low-flying routes admit the open category for certain drone classes only.
        return conditions.contains("UAS_CLASS") ? .conditional : .allowed
    }

    // "2A" for "CTR Zone 2A Schiphol": the zones the civil CTRs are divided into since
    // 26 November 2026 (Regeling zonering onbemande luchtvaartuigen, art. 3a).
    nonisolated static func ctrZone(name: String) -> String? {
        guard let match = name.range(of: #"^CTR zone (1|2A|2B|3|4)\b"#, options: [.regularExpression, .caseInsensitive]) else {
            return nil
        }
        return name[match].split(separator: " ").last.map { $0.uppercased() }
    }

    nonisolated private static func ctrNoteKey(name: String, conditions: String?) -> String? {
        switch ctrZone(name: name) {
        case "1": return "NLD.NOTE.CTR_ZONE_1"
        case "2A": return "NLD.NOTE.CTR_ZONE_2A"
        case "2B": return "NLD.NOTE.CTR_ZONE_2B"
        // Only promise free access while the data still says so.
        case "3" where conditions?.range(of: #"\bOPEN\b"#, options: .regularExpression) != nil:
            return "NLD.NOTE.CTR_ZONE_3"
        default: return nil
        }
    }

    // Maps the small, enumerable set of official Dutch advisory strings to localized text.
    // A match returns localized text with a nil source language (already in the user's
    // language); anything else passes through as raw Dutch tagged "nl".
    nonisolated static func localizedRestriction(
        name: String, message: String, conditions: String?
    ) -> (text: String?, sourceLanguage: String?) {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return (nil, nil)
        }

        if let key = ctrNoteKey(name: name, conditions: conditions) ?? noteKey(for: trimmed) {
            return (NSLocalizedString(key, comment: "Curated Netherlands provider note translation"), nil)
        }

        return (trimmed, "nl")
    }

    nonisolated private static func noteKey(for sourceText: String) -> String? {
        switch sourceText {
        case "Alle vluchten zijn hier verboden / All flights are prohibited here":
            return "NLD.NOTE.ALL_PROHIBITED"
        case "Alle vluchten zijn hier verboden op 4 mei / all flights are prohibted on the 4th of may":
            return "NLD.NOTE.MAY_4"
        case "Alle vuchten zijn hier verboden tenzij er toestemming is gegeven door de Militaire luchverkeersdienstverlener / All flights are prohibited unless permission is granted (Military air traffic control)":
            return "NLD.NOTE.MILITARY_ATC"
        case "OPEN A1/2 toegestaan tot max 30m hoogte boven de grond; A3 niet toegestaan / OPEN A1/2 are allowed up to a max height of 30m above the ground; A3 not allowed":
            return "NLD.NOTE.LOW_FLY_30M"
        case "OPEN cat. vluchten zijn hier verboden SPEC cat. vluchten vereisen een privilege op de exploitatievergunning / Flights in the OPEN cat. are not allowed in SPEC cat. a privilege on the OA is required":
            return "NLD.NOTE.CTR_NO_OPEN"
        case "Vluchten in de OPEN categorie zijn hier niet toegestaan / Flights in the OPEN category are not allowed here":
            return "NLD.NOTE.NO_OPEN"
        default:
            return nil
        }
    }

    nonisolated static func determineCategory(name: String, message: String) -> ZoneCategory {
        let text = "\(name) \(message)".lowercased()
        if text.contains("ctr") || text.contains("schiphol") || text.contains("eelde") || text.contains("rotterdam") || text.contains("eindhoven") {
            return .controlZone
        }
        if text.contains("ziekenhuis") || text.contains("traumahelikopter") || text.contains("medisch centrum") || text.contains("hospital") || text.contains("umc") {
            return .hospital
        }
        if text.contains("vliegveld") || text.contains("luchthaven") || text.contains("vliegbasis") || text.contains("luchtvaartterrein") || text.contains("airport") || text.contains("heliport") || text.contains("landingsite") || text.contains("landingsplaats") {
            return .aerodrome
        }
        if text.contains("defensie") || text.contains("defensiegebied") || text.contains("ehtra") || text.contains("ehtsa") || text.contains("ehr") || text.contains("ehd") || text.contains("militaire") || text.contains("military") {
            return .militaryInstallation
        }
        if text.contains("industriegebied") || text.contains("industrie") || text.contains("industrial") {
            return .industrialInstallation
        }
        if text.contains("beveiligd gebied") || text.contains("vitale processen") || text.contains("beveiligingsoverwegingen") {
            return .securityAuthority
        }
        if text.contains("natuur") || text.contains("natura") || text.contains("duinen") || text.contains("waddenzee") || text.contains("milieubeschermingsgebied") {
            return .natureReserve
        }
        if text.contains("laagvlieg") || text.contains("glv") {
            return .restrictedArea
        }
        return .restrictedArea
    }

    nonisolated static func datasetID(for category: ZoneCategory) -> String {
        switch category {
        case .controlZone, .aerodrome, .airport, .hospital:
            return "airspace.landing-sites"
        default:
            return "airspace.restricted-zones"
        }
    }
}
