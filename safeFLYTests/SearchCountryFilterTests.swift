//
//  SearchCountryFilterTests.swift
//  safeFLYTests
//
//  Apple Maps writes the country of a search result in the app's language, so the country filter
//  has to know every covered country's name in every language safeFLY ships. The subtitles below
//  are real MKLocalSearchCompleter answers captured with the app set to that language.
//

import XCTest
@testable import safeFLY

final class SearchCountryFilterTests: XCTestCase {
    private func accepts(_ subtitle: String, enabled: Set<String>) -> Bool {
        let terms = SearchManager.filterTerms(for: enabled)
        return SearchManager.subtitle(subtitle, matchesIndicators: terms.indicators, countryNames: terms.countryNames)
    }

    func testLocalizedCountryNamesAreAccepted() {
        XCTAssertTrue(accepts("Múnich, Alemania", enabled: ["DE"]))
        XCTAssertTrue(accepts("Mnichov, Německo", enabled: ["DE"]))
        XCTAssertTrue(accepts("Μόναχο, Γερμανία", enabled: ["DE"]))
        XCTAssertTrue(accepts("Las Palmas, Španělsko", enabled: ["ES"]))
        XCTAssertTrue(accepts("Λας Πάλμας, Ισπανία", enabled: ["ES"]))
        XCTAssertTrue(accepts("Limasol, Chipre", enabled: ["CY"]))
        XCTAssertTrue(accepts("Λεμεσός, Κύπρος", enabled: ["CY"]))
        XCTAssertTrue(accepts("Lemesos, Kypr", enabled: ["CY"]))
        XCTAssertTrue(accepts("Praha 1, Česko", enabled: ["CZ"]))
    }

    func testMapsLongFormsAreAccepted() {
        XCTAssertTrue(accepts("Praha 1, República Checa", enabled: ["CZ"]))
        XCTAssertTrue(accepts("Prague 1, Τσεχική Δημοκρατία", enabled: ["CZ"]))
        XCTAssertTrue(accepts("Brno, Repubblica Ceca", enabled: ["CZ"]))
        XCTAssertTrue(accepts("Brno, République tchèque", enabled: ["CZ"]))
        XCTAssertTrue(accepts("Brno, Republica Cehă", enabled: ["CZ"]))
        XCTAssertTrue(accepts("Amsterdam, Pays Bas", enabled: ["NL"]))
    }

    func testLiechtensteinFollowsSwitzerland() {
        XCTAssertTrue(accepts("Vaduz Municipality, Λιχτενστάιν", enabled: ["CH"]))
        XCTAssertTrue(accepts("Lichtenštejnsko", enabled: ["CH"]))
        XCTAssertFalse(accepts("Städtle 44, 9490 Vaduz, Liechtenstein", enabled: ["AT"]))
    }

    func testOnlyEnabledCountriesAreAccepted() {
        XCTAssertFalse(accepts("Múnich, Alemania", enabled: ["ES"]))
        XCTAssertFalse(accepts("Limasol, Chipre", enabled: ["ES"]))
        XCTAssertFalse(accepts("Lisboa, Portugal", enabled: ["ES"]))
    }

    func testCountryNamesMatchWholePartsOnly() {
        // "Irlanda" (Spanish/Italian for Ireland) must not let Northern Ireland through.
        XCTAssertFalse(accepts("Belfast, Irlanda del Norte, Reino Unido", enabled: ["IE"]))
        XCTAssertTrue(accepts("Galway, Irlanda", enabled: ["IE"]))
    }
}
