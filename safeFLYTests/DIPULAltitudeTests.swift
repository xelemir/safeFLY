//
//  DIPULAltitudeTests.swift
//  safeFLYTests
//
//  DIPUL renamed its altitude fields in 2026, which silently dropped every German altitude limit
//  from the app. The samples are live GetFeatureInfo responses from December 2026, one per naming
//  scheme in use.
//

import XCTest
@testable import safeFLY

final class DIPULAltitudeTests: XCTestCase {

    private func zone(layer: String, _ fields: String) throws -> ZoneFeature {
        let text = """
        Results for FeatureType 'de.dfs.dipul:\(layer)':
        --------------------------------------------
        \(fields)
        --------------------------------------------
        """
        guard case .matches(let records) = DIPULProvider().parseFeatureInfo(Data(text.utf8)) else {
            throw XCTestError(.failureWhileWaiting)
        }
        return try XCTUnwrap(DIPULZoneNormalizer().normalize(records: records).first)
    }

    func testControlZone4KeepsItsFloorAndWarnsAboutHighGround() throws {
        let zone = try zone(layer: "kontrollzonen", """
        lower_limit_m_agl = 100.0
        legal_ref = NfL 2026-1-3960
        lower_limit_ft_msl = 1815.1
        type_code_detail = U_CONTROL_ZONE_4
        name = Muenchen (EDDM) Zone 4
        upper_limit_ft_msl = 3500.0
        """)
        XCTAssertEqual(zone.restrictionLevel, .conditional)
        XCTAssertEqual(zone.supplementaryNote, NSLocalizedString("DE.CTR.ZONE4", comment: ""))
        XCTAssertEqual(ZonePresentation.formattedAltitude(for: zone), "100 m AGL - 3500 ft MSL")
    }

    func testControlZone1StartsAtTheGround() throws {
        let zone = try zone(layer: "kontrollzonen", """
        lower_limit_m_agl = 0.0
        lower_limit_ft_msl = 1487.0
        type_code_detail = U_CONTROL_ZONE_1
        upper_limit_ft_msl = 3500.0
        """)
        XCTAssertNil(zone.lowerLimit)
        XCTAssertEqual(zone.supplementaryNote, NSLocalizedString("DE.CTR.ZONE1", comment: ""))
    }

    func testControlZone3NamesItsHeight() throws {
        let zone = try zone(layer: "kontrollzonen", """
        lower_limit_m_agl = 45.0
        type_code_detail = U_CONTROL_ZONE_3
        """)
        XCTAssertTrue(try XCTUnwrap(zone.supplementaryNote).contains("45 m"))
    }

    func testFlightLevelsAndNullFields() throws {
        let zone = try zone(layer: "flugbeschraenkungsgebiete", """
        lower_limit_ft_msl = 0.0
        upper_limit_fl_pa = 105.0
        upper_limit_ft_msl = null
        """)
        XCTAssertNil(zone.lowerLimit)
        XCTAssertEqual(zone.upperLimit?.value, "FL 105")
    }

    func testTemporaryRestrictionLayersUseTheirOwnFieldNames() throws {
        let active = try zone(layer: "temporaere_betriebseinschraenkungen", """
        lower_limit_altitude = 0.0
        upper_limit_altitude = 2299.86884
        upper_limit_unit = FT
        upper_limit_alt_ref = MSL
        """)
        XCTAssertEqual(active.upperLimit?.stableIDComponent, "2299.86884|FT|MSL")
        let inactive = try zone(layer: "inaktive_temporaere_betriebseinschraenkungen", """
        upper_limit_value = 305.0
        upper_limit_unit = M
        upper_limit_reference = AGL
        """)
        XCTAssertEqual(inactive.upperLimit?.stableIDComponent, "305.0|M|AGL")
    }
}
