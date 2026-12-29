//
//  GoldenHourTests.swift
//  safeFLYTests
//

import CoreLocation
import XCTest
@testable import safeFLY

final class GoldenHourTests: XCTestCase {
    private let berlin = CLLocationCoordinate2D(latitude: 52.52, longitude: 13.405)
    private func date(_ string: String) -> Date { ISO8601DateFormatter().date(from: string)! }

    // MARK: Light

    func testLightNeedsClearLowSkyDryAirAndVisibility() {
        func light(low: Int? = 10, mid: Int? = 0, high: Int? = 0, rain: Double? = 0, visibility: Double? = 20_000) -> GoldenLight {
            .evaluate(low: low, mid: mid, high: high, precipitation: rain, visibility: visibility)
        }
        XCTAssertEqual(light(), .clear)
        XCTAssertEqual(light(high: 19), .clear)
        XCTAssertEqual(light(high: 20), .colorful)
        XCTAssertEqual(light(mid: 70), .colorful)
        XCTAssertEqual(light(mid: 71), .unlikely)
        XCTAssertEqual(light(low: 29), .clear)
        XCTAssertEqual(light(low: 30), .unlikely)
        XCTAssertEqual(light(rain: 0.1), .unlikely)
        XCTAssertEqual(light(visibility: 10_000), .unlikely)
    }

    func testMissingValuesNeverPromiseLight() {
        XCTAssertEqual(GoldenLight.evaluate(low: nil, mid: 0, high: 0, precipitation: 0, visibility: 20_000), .unknown)
        XCTAssertEqual(GoldenLight.evaluate(low: 0, mid: 0, high: 0, precipitation: nil, visibility: 20_000), .unknown)
        XCTAssertFalse(GoldenLight.unknown.isPromising)
    }

    // MARK: Times

    /// Berlin, 29 December: sunrise 08:17, sunset 15:59 local time.
    func testTimesSurroundSunriseAndSunset() throws {
        let noon = date("2026-12-29T11:00:00Z")
        let morning = try XCTUnwrap(GoldenHour.times(.morning, noon: noon, coordinate: berlin))
        XCTAssertTrue(morning.start < date("2026-12-29T07:17:00Z") && date("2026-12-29T07:17:00Z") < morning.end)
        let evening = try XCTUnwrap(GoldenHour.times(.evening, noon: noon, coordinate: berlin))
        XCTAssertTrue(evening.start < date("2026-12-29T14:59:00Z") && date("2026-12-29T14:59:00Z") < evening.end)
        for span in [morning, evening] {
            XCTAssertTrue((60 * 60...110 * 60).contains(span.end.timeIntervalSince(span.start)))
        }
    }

    func testPolarNightHasNoGoldenHour() {
        let tromso = CLLocationCoordinate2D(latitude: 69.65, longitude: 18.96)
        XCTAssertNil(GoldenHour.times(.evening, noon: date("2026-12-21T11:00:00Z"), coordinate: tromso))
    }

    // MARK: Notification

    private var golden: GoldenHour {
        GoldenHour(kind: .evening, start: date("2026-12-29T14:10:00Z"), end: date("2026-12-29T15:30:00Z"), light: .clear)
    }

    private func fire(at now: String, sent: Bool = false, background: Bool = false) -> Date? {
        GoldenHourAlerts.fireDate(for: golden, leadMinutes: 60, now: date(now), alreadySent: sent, mayFireNow: background)
    }

    func testFiresLeadTimeBeforeStart() {
        XCTAssertEqual(fire(at: "2026-12-29T09:00:00Z"), date("2026-12-29T13:10:00Z"))
    }

    func testLateCheckFiresAtOnceOnlyInBackground() {
        XCTAssertNil(fire(at: "2026-12-29T13:30:00Z"))
        XCTAssertEqual(fire(at: "2026-12-29T13:30:00Z", background: true), date("2026-12-29T13:30:00Z"))
    }

    func testNeverTwiceAndNeverAfterStart() {
        XCTAssertNil(fire(at: "2026-12-29T13:30:00Z", sent: true, background: true))
        XCTAssertNil(fire(at: "2026-12-29T14:10:00Z", background: true))
    }

    @MainActor
    func testPoorWeatherSaysGroundOnly() {
        let body = GoldenHourAlerts.content(for: golden, verdict: .poor, place: "Berlin, Berlin", timeZone: .current, now: golden.start).body
        XCTAssertTrue(body.contains(NSLocalizedString("Weather not suitable for flying: photos from the ground only.", comment: "")))
        XCTAssertFalse(body.contains(FlightCondition.good.title))
    }
}
