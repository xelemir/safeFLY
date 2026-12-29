//
//  DroneModelTests.swift
//  safeFLYTests
//

import XCTest
@testable import safeFLY

@MainActor
final class DroneModelTests: XCTestCase {
    func testNeo2Limits() {
        let limits = FlightLimits.forModel(.neo2)
        XCTAssertEqual(limits.windCaution, 6, accuracy: 0.001)
        XCTAssertEqual(limits.windNoFly, 8, accuracy: 0.001)
        XCTAssertEqual(limits.gustCaution, 8, accuracy: 0.001)
        XCTAssertEqual(limits.gustNoFly, 10, accuracy: 0.001)
    }

    func testStopsBelowTheMakersWindResistance() {
        for model in DroneModel.allCases {
            let limits = FlightLimits.forModel(model)
            XCTAssertEqual(limits.windLevel(model.windResistance), .poor, model.name)
            XCTAssertEqual(limits.gustLevel(model.windResistance), .poor, model.name)
            XCTAssertTrue(limits.windCaution < limits.windNoFly && limits.gustCaution < limits.gustNoFly, model.name)
        }
    }

    func testClassDecidesWithoutAModel() {
        let weather = WeatherViewModel()
        weather.droneClass = .c0
        XCTAssertEqual(weather.limits.gustNoFly, FlightLimits.forClass(.c0).gustNoFly)
        weather.droneModel = .neo2
        XCTAssertEqual(weather.limits.gustNoFly, 10, accuracy: 0.001)
    }
}
