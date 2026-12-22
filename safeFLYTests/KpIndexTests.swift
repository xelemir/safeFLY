//
//  KpIndexTests.swift
//  safeFLYTests
//
//  The JSON is in the format of NOAA's noaa-planetary-k-index-forecast.json.
//

import XCTest
@testable import safeFLY

final class KpIndexTests: XCTestCase {
    private let json = Data("""
    [{"time_tag":"2026-12-22T09:00:00","kp":1.00,"observed":"observed","noaa_scale":null},
     {"time_tag":"2026-12-22T12:00:00","kp":2.33,"observed":"estimated","noaa_scale":null},
     {"time_tag":"2026-12-22T15:00:00","kp":null,"observed":"estimated","noaa_scale":null},
     {"time_tag":"2026-12-23T12:00:00","kp":4.67,"observed":"predicted","noaa_scale":"G1"},
     {"time_tag":"2026-12-23T15:00:00","kp":6.33,"observed":"predicted","noaa_scale":"G2"}]
    """.utf8)

    private func date(_ string: String) -> Date { ISO8601DateFormatter().date(from: string)! }

    func testValueComesFromTheThreeHourPeriodInUTC() throws {
        let forecast = try KpIndexService.parse(json)
        XCTAssertEqual(forecast.value(at: date("2026-12-22T11:59:59Z")), 1)
        XCTAssertEqual(forecast.value(at: date("2026-12-22T12:00:00Z")), 2)
        XCTAssertEqual(forecast.value(at: date("2026-12-23T13:00:00Z")), 5, "5- counts as 5, like NOAA's G1")
    }

    func testNoValueWhereTheDataHasAGap() throws {
        let forecast = try KpIndexService.parse(json)
        XCTAssertNil(forecast.value(at: date("2026-12-22T16:00:00Z")))
        XCTAssertNil(forecast.value(at: date("2026-12-24T00:00:00Z")))
    }

    private func assessment(kp: Int?, wind: Double = 2) -> FlightAssessment {
        FlightAssessment.evaluate(
            FlightInputs(wind: wind, windHeight: 10, gust: 3, visibility: 20_000, rain: 0, snow: 0, precipChance: 0,
                         precipChanceIsNextHour: false, weathercode: 0, temperature: 15, isNight: false, kp: kp),
            limits: .forClass(.c1)
        )
    }

    func testStormTurnsTheVerdictToCautionFromKp6ButNeverToRed() {
        XCTAssertEqual(assessment(kp: nil).condition, .good)
        XCTAssertEqual(assessment(kp: 5).condition, .good)
        XCTAssertEqual(assessment(kp: 6).condition, .marginal)
        XCTAssertEqual(assessment(kp: 6).factors.count, 1)
        XCTAssertEqual(assessment(kp: 9).condition, .marginal)
        XCTAssertEqual(assessment(kp: 9, wind: 20).condition, .poor, "Other factors still decide on red")
    }
}
