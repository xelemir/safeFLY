//
//  NetherlandsZoneNormalizerTests.swift
//  safeFLYTests
//
//  Since 26 November 2026 the civil Dutch CTRs are divided into zones, and the outer one is open
//  to the open category. Conditions and texts are copied from the ministry's ED-318 file v3.8, as
//  the proxy delivers them (?country=NL2).
//

import XCTest
@testable import safeFLY

final class NetherlandsZoneNormalizerTests: XCTestCase {

    private let specificOnly = "(UAS_CATEGORY=[SPECIFIC,CERTIFIED] AND AUTHORIZED)"
    private let lowFly = "OPEN A1/2 toegestaan tot max 30m hoogte boven de grond; A3 niet toegestaan / OPEN A1/2 are allowed up to a max height of 30m above the ground; A3 not allowed"

    private func zone(
        _ name: String, conditions: String?, message: String = "Raw", lower: Int = 0, upper: Int = 120
    ) throws -> NLDZoneFeature {
        let conditionsField = conditions.map { "\"conditions\":\"\($0)\"," } ?? ""
        let json = """
        {"identifier":"T1","country":"NLD","name":"\(name)","type":"COMMON","restriction":"CONDITIONAL",
         \(conditionsField)"reason":["AIR_TRAFFIC"],"message":"\(message)",
         "geometry":[{"uomDimensions":"M","lowerLimit":\(lower),"lowerVerticalReference":"AGL","upperLimit":\(upper),
           "upperVerticalReference":"AGL","horizontalProjection":{"type":"Circle","center":[4.76,52.31],"radius":5000}}]}
        """
        return try JSONDecoder().decode(NLDZoneFeature.self, from: Data(json.utf8))
    }

    private func note(_ zone: NLDZoneFeature) -> String? {
        NetherlandsZoneNormalizer.localizedRestriction(
            name: zone.name, message: zone.message ?? "", conditions: zone.conditions
        ).text
    }

    func testOuterCTRZoneIsOpenToTheOpenCategory() throws {
        let zone3 = try zone("CTR Zone 3 Schiphol", conditions: "(UAS_CATEGORY=[OPEN,SPECIFIC,CERTIFIED] AND AUTHORIZED)")
        XCTAssertEqual(NetherlandsZoneNormalizer.verdict(for: zone3), .allowed)
        XCTAssertEqual(note(zone3), NSLocalizedString("NLD.NOTE.CTR_ZONE_3", comment: ""))
    }

    func testInnerCTRZonesStayClosed() throws {
        for (name, key) in [("1", "NLD.NOTE.CTR_ZONE_1"), ("2A", "NLD.NOTE.CTR_ZONE_2A"), ("2B", "NLD.NOTE.CTR_ZONE_2B")] {
            let inner = try zone("CTR Zone \(name) Schiphol", conditions: specificOnly)
            XCTAssertEqual(NetherlandsZoneNormalizer.verdict(for: inner), .prohibited, name)
            XCTAssertEqual(note(inner), NSLocalizedString(key, comment: ""), name)
        }
    }

    // Zone 3 must not be described as open if a later file closes it again.
    func testClosedZone3IsNotDescribedAsOpen() throws {
        let closed = try zone("CTR Zone 3 Schiphol", conditions: specificOnly)
        XCTAssertEqual(NetherlandsZoneNormalizer.verdict(for: closed), .prohibited)
        XCTAssertNotEqual(note(closed), NSLocalizedString("NLD.NOTE.CTR_ZONE_3", comment: ""))
    }

    // Zone 4 lies on top of zone 3; a ban from 120 m up must not turn the ground below it red.
    func testZonesStartingAt120MetresDoNotRestrictTheOpenCategory() throws {
        XCTAssertEqual(NetherlandsZoneNormalizer.verdict(for: try zone("CTR Zone 4 Schiphol", conditions: specificOnly, lower: 120, upper: 914)), .allowed)
        XCTAssertEqual(NetherlandsZoneNormalizer.verdict(for: try zone("CTR Zone 2B Schiphol", conditions: specificOnly, lower: 45)), .prohibited)
    }

    func testZone4CardExplainsItsHeightInOneText() throws {
        let record = NetherlandsFeatureInfoRecord(
            layerName: nil, localType: nil, sourceText: "Raw", siteName: "CTR Zone 4 Schiphol", siteCategory: nil,
            conditions: specificOnly, lowerLimit: AltitudeLimit(value: "120", unit: "m", reference: "AGL"),
            upperLimit: nil, verdict: .allowed
        )
        let feature = try XCTUnwrap(NetherlandsZoneNormalizer().normalize(records: [record]).first)
        XCTAssertEqual(feature.sourceDeclaredRestriction, NSLocalizedString("NLD.NOTE.CTR_ZONE_4", comment: ""))
        XCTAssertNil(feature.supplementaryNote)
    }

    // 23 military areas were published with the low-flying-route text.
    func testConditionsOutrankAWrongMessage() throws {
        XCTAssertEqual(NetherlandsZoneNormalizer.verdict(for: try zone("Defensie oefengebied EHTSA 55", conditions: "AUTHORIZED", message: lowFly)), .prohibited)
        XCTAssertEqual(NetherlandsZoneNormalizer.verdict(for: try zone("GLV I", conditions: "(UAS_CATEGORY=[SPECIFIC,CERTIFIED] OR ((UAS_CATEGORY=OPEN) AND (UAS_CLASS=[C0,C1,C2])))", message: lowFly)), .conditional)
        XCTAssertEqual(NetherlandsZoneNormalizer.verdict(for: try zone("EHP 30", conditions: "SPECIALOPERATION")), .prohibited)
    }

    // A package downloaded by an older app version has no conditions.
    func testOldPackageStillWorks() throws {
        XCTAssertEqual(NetherlandsZoneNormalizer.verdict(for: try zone("GLV I", conditions: nil, message: lowFly)), .conditional)
        XCTAssertEqual(NetherlandsZoneNormalizer.verdict(for: try zone("EHAM SCHIPHOL CTR 1", conditions: nil, upper: 914)), .prohibited)
    }
}
