//
//  CyprusZoneNormalizerTests.swift
//  safeFLYTests
//
//  The DCA's Cyprus file carries its rules only as fixed Greek sentences, so the normalizer maps
//  them by phrase. These samples are copied verbatim from "CYPZoneVersion 30-04-2026"; if the
//  DCA rewords a sentence, the matching test fails here instead of the app silently falling
//  back to raw Greek.
//

import XCTest
@testable import safeFLY

final class CyprusZoneNormalizerTests: XCTestCase {

    private func zone(restriction: String, authority: String, message: String) throws -> CYZone {
        let json = """
        {"identifier":"T1","name":"Test","restriction":"\(restriction)","reason":["SENSITIVE"],
         "message":"\(message)","zoneAuthority":[{"name":"\(authority)","email":"info@drones.gov.cy","phone":"22404167"}],
         "geometry":[{"uomDimensions":"M","lowerLimit":0,"lowerVerticalReference":"AGL","upperLimit":120,
           "upperVerticalReference":"AGL","horizontalProjection":{"type":"Circle","center":[33.38,34.86],"radius":180.0}}]}
        """
        let feature = try JSONDecoder().decode(CYFeature.self, from: Data(json.utf8))
        return try XCTUnwrap(CyprusZoneNormalizer.zone(from: feature))
    }

    func testDatedBanExpiresAfterItsWindow() throws {
        let z = try zone(
            restriction: "PROHIBITED",
            authority: "Εθνική Φρουρά",
            message: "Απαγορεύονται οι πτήσεις ΣμηΕΑ στην περιοχή αυτή από 26/05/2026 έως και 29/05/2026."
        )
        XCTAssertEqual(z.verdict, .prohibited)
        XCTAssertEqual(z.category, .militaryInstallation)

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Nicosia")!
        let during = calendar.date(from: DateComponents(year: 2026, month: 5, day: 29, hour: 23))!
        let after = calendar.date(from: DateComponents(year: 2026, month: 5, day: 30, hour: 0, minute: 1))!
        let before = calendar.date(from: DateComponents(year: 2026, month: 5, day: 25, hour: 23))!
        XCTAssertTrue(z.isActive(at: during))
        XCTAssertFalse(z.isActive(at: after))
        XCTAssertFalse(z.isActive(at: before))
    }

    func testNationalGuardZoneWarnsAboutCounterDroneSystems() throws {
        let z = try zone(
            restriction: "REQ_AUTHORISATION",
            authority: "Εθνική Φρουρά",
            message: "Πτήση ΣμηΕΑ, μόνο κατόπιν έγκρισης του Διαχειριστή. Δύναται να λειτουργούν ηλεκτρονικά αντίμετρα πτήσης ΣμηΕΑ, που πιθανόν να προκαλέσουν την πτώση αυτού."
        )
        XCTAssertEqual(z.verdict, .conditional)
        XCTAssertNil(z.validUntil)
        let note = CyprusZoneNormalizer.note(for: z)
        XCTAssertNil(note.language, "Known sentence must map to a localized note, not raw Greek")
        XCTAssertTrue(note.text.contains(NSLocalizedString("CY.MSG.OPERATOR_APPROVAL", comment: "")))
        XCTAssertTrue(note.text.contains(NSLocalizedString("CY.MSG.COUNTER_UAS", comment: "")))
    }

    func testPermitWithLeadTimeNamesAuthorityAndDays() throws {
        let z = try zone(
            restriction: "REQ_AUTHORISATION",
            authority: "ΟΚΥπΥ",
            message: "Για πτήσεις σε αυτήν την περιοχή, απαιτείται άδεια από τo ΟΚΥπΥ . Υποβολή αίτησης τουλάχιστον 1 βδομάδα πριν από την προγραμματισμένη ημερομηνία."
        )
        XCTAssertEqual(z.category, .hospital)
        let note = CyprusZoneNormalizer.note(for: z)
        XCTAssertNil(note.language)
        XCTAssertTrue(note.text.contains("OKYpY"))
        XCTAssertTrue(note.text.contains("7"))
    }

    func testAirportAccessConditionsAndUnknownTextFallback() throws {
        let airport = try zone(
            restriction: "REQ_AUTHORISATION",
            authority: "Τμήμα Πολιτικής Αεροπορίας (ΤΠΑ)",
            message: "Για τους όρους πρόσβασης στις γεωγραφικές ζώνες ΣμηΕΑ επισκευτείτε την ιστοσελίδα https://drones.gov.cy"
        )
        XCTAssertEqual(airport.category, .airport)
        XCTAssertEqual(
            CyprusZoneNormalizer.note(for: airport).text,
            NSLocalizedString("CY.MSG.ACCESS_CONDITIONS", comment: "")
        )

        let unknown = try zone(restriction: "REQ_AUTHORISATION", authority: "Άγνωστη Αρχή", message: "Νέο κείμενο.")
        XCTAssertEqual(unknown.category, .restrictedArea)
        let note = CyprusZoneNormalizer.note(for: unknown)
        XCTAssertEqual(note.text, "Νέο κείμενο.")
        XCTAssertEqual(note.language, "el")
    }
}
