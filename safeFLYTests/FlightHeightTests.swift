//
//  FlightHeightTests.swift
//  safeFLYTests
//

import XCTest
@testable import safeFLY

final class FlightHeightTests: XCTestCase {
    private func winds(_ speeds: [Int: Double]) -> [DIPULWeatherData.WindAtHeight] {
        speeds.map { DIPULWeatherData.WindAtHeight(heightMeters: $0.key, speed: $0.value, directionDegrees: Double($0.key), gust: nil) }
    }

    private func speed(_ height: Int, _ speeds: [Int: Double]) -> Double? {
        WeatherViewModel.wind(at: height, in: winds(speeds))?.speed
    }

    func testUsesTheForecastsOwnHeight() {
        let dipul = [10: 5.0, 50: 9, 100: 11, 150: 12]
        XCTAssertEqual(speed(10, dipul), 5)
        XCTAssertEqual(speed(50, dipul), 9)
        XCTAssertEqual(speed(100, dipul), 11)
    }

    /// Open-Meteo has 10, 80 and 120 m.
    func testFillsTheGapsBetweenHeights() throws {
        let openMeteo = [10: 4.0, 80: 8, 120: 10]
        XCTAssertEqual(try XCTUnwrap(speed(50, openMeteo)), 4 + 4 * log(5) / log(8), accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(speed(100, openMeteo)), 9, accuracy: 0.001)
    }

    /// No forecast has 30 m, so it is always worked out: here from DIPUL's 10 and 50 m.
    func testThirtyMetres() throws {
        XCTAssertEqual(try XCTUnwrap(speed(30, [10: 5, 50: 9, 100: 11, 150: 12])), 5 + 4 * log(3) / log(5), accuracy: 0.001)
    }

    func testNoValueOutsideTheData() {
        XCTAssertNil(speed(50, [10: 4]))
        XCTAssertNil(speed(100, [10: 4, 80: 8]))
        XCTAssertNil(speed(10, [:]))
    }
}
