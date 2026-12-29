//
//  FlightWeatherMapTests.swift
//  safeFLYTests
//

import MapKit
import XCTest
@testable import safeFLY

@MainActor
final class FlightWeatherMapTests: XCTestCase {
    private func region(_ latitude: Double, _ longitude: Double, span: Double) -> MKCoordinateRegion {
        MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: latitude, longitude: longitude),
                           span: MKCoordinateSpan(latitudeDelta: span, longitudeDelta: span))
    }

    // MARK: Grid

    func testGridCoversTheMapWithFewSquares() throws {
        for span in [0.01, 0.1, 0.5, 2, 6] {
            let region = region(52.52, 13.4, span: span)
            let cells = try XCTUnwrap(WeatherCell.grid(for: region), "\(span)")
            XCTAssertLessThanOrEqual(cells.count, WeatherCell.maximumCount)
            XCTAssertLessThanOrEqual(cells.map(\.south).min()!, 52.52 - span / 2 + 1e-9)
            XCTAssertGreaterThanOrEqual(cells.map(\.north).max()!, 52.52 + span / 2 - 1e-9)
            XCTAssertLessThanOrEqual(cells.map(\.west).min()!, 13.4 - span / 2 + 1e-9)
            XCTAssertGreaterThanOrEqual(cells.map(\.east).max()!, 13.4 + span / 2 - 1e-9)
            XCTAssertTrue(cells.contains(.containing(region.center, step: cells[0].step)))
        }
        XCTAssertNil(WeatherCell.grid(for: region(52.52, 13.4, span: 40)))
    }

    func testSquaresStayPutWhenTheMapMoves() throws {
        let before = Set(try XCTUnwrap(WeatherCell.grid(for: region(52.52, 13.40, span: 0.1))))
        let after = Set(try XCTUnwrap(WeatherCell.grid(for: region(52.53, 13.41, span: 0.1))))
        XCTAssertFalse(before.isDisjoint(with: after))
    }

    func testSquaresWestOfGreenwich() {
        let cell = WeatherCell.containing(CLLocationCoordinate2D(latitude: 43.5, longitude: -5.01), step: 2)
        XCTAssertLessThanOrEqual(cell.west, -5.01)
        XCTAssertGreaterThan(cell.east, -5.01)
    }

    // MARK: Ceilings

    private func limit(_ value: String, _ unit: String, _ reference: String?) -> Int? {
        HeightCeiling.metersAboveGround(AltitudeLimit(value: value, unit: unit, reference: reference))
    }

    func testOnlyHeightsAboveGroundCount() {
        XCTAssertEqual(limit("25.0", "m", "AGL"), 25)
        XCTAssertEqual(limit("150", "ft", "AGL"), 45)
        XCTAssertNil(limit("0", "m", "AGL"))
        XCTAssertNil(limit("483.9", "ft", "MSL"))
        XCTAssertNil(limit("30", "m", nil))
    }

    /// Shape of dipul's answer, with a hole in the square.
    func testControlZoneParsing() throws {
        let json = """
        {"type":"FeatureCollection","features":[
          {"type":"Feature","geometry":{"type":"Polygon","coordinates":[
            [[13,52],[14,52],[14,53],[13,53],[13,52]],[[13.4,52.4],[13.6,52.4],[13.6,52.6],[13.4,52.6],[13.4,52.4]]]},
           "properties":{"lower_limit_m_agl":25,"type_code_detail":"U_CONTROL_ZONE_2"}},
          {"type":"Feature","geometry":{"type":"Polygon","coordinates":[[[9,48],[10,48],[10,49],[9,48]]]},
           "properties":{"lower_limit_m_agl":0}}]}
        """
        let ceilings = try HeightCeilingService.parse(Data(json.utf8))
        XCTAssertEqual(ceilings.map(\.meters), [25])
        XCTAssertTrue(ceilings[0].contains(MapCoordinate(latitude: 52.2, longitude: 13.2)))
        XCTAssertFalse(ceilings[0].contains(MapCoordinate(latitude: 52.5, longitude: 13.5)))
        XCTAssertFalse(ceilings[0].contains(MapCoordinate(latitude: 51.9, longitude: 13.2)))
    }

    func testShownHeightsEndAtTheLimit() {
        XCTAssertEqual(SpotWeatherSection.heights(upTo: 25), [25, 10])
        XCTAssertEqual(SpotWeatherSection.heights(upTo: 45), [45, 30, 10])
        XCTAssertEqual(SpotWeatherSection.heights(upTo: 50), [50, 30, 10])
        XCTAssertEqual(SpotWeatherSection.heights(upTo: 5), [10])
    }

    // MARK: Weather

    private let place = """
    {"current":{"temperature_2m":10,"is_day":1,"precipitation":0,"weather_code":3,"visibility":20000,
     "wind_speed_10m":4,"wind_gusts_10m":6,"wind_speed_80m":9,"wind_speed_120m":11},
     "hourly":{"precipitation_probability":[50,3]}}
    """

    func testOnePlaceAndSeveral() throws {
        XCTAssertEqual(try SpotWeatherService.decode(Data(place.utf8)).count, 1)
        XCTAssertEqual(try SpotWeatherService.decode(Data("[\(place),\(place)]".utf8)).count, 2)
    }

    /// 4 m/s at 10 m and 9 m/s at 80 m: fine for a Neo 2 near the ground, not at 100 m.
    func testVerdictDependsOnTheHeight() throws {
        let spot = try XCTUnwrap(SpotWeatherService.spot(SpotWeatherService.decode(Data(place.utf8))[0], drone: nil, fetchedAt: .now))
        XCTAssertEqual(spot.precipChance, 3)
        func verdict(_ height: Int) -> FlightCondition? { spot.assessment(at: height, limits: .forModel(.neo2), kp: nil)?.condition }
        XCTAssertEqual(verdict(10), .good)
        XCTAssertEqual(verdict(25), .marginal)
        XCTAssertEqual(verdict(100), .poor)
    }

    func testMissingValuesAreNeverGood() throws {
        for key in ["visibility", "wind_gusts_10m", "precipitation", "temperature_2m"] {
            let broken = place.replacingOccurrences(of: "\"\(key)\"", with: "\"x\"")
            XCTAssertNil(SpotWeatherService.spot(try SpotWeatherService.decode(Data(broken.utf8))[0], drone: nil, fetchedAt: .now), key)
        }
    }
}
