//
//  WeatherPlaceTests.swift
//  safeFLYTests
//

import CoreLocation
import XCTest
@testable import safeFLY

final class WeatherPlaceTests: XCTestCase {
    private let here = CLLocationCoordinate2D(latitude: 1, longitude: 1)
    private let before = CLLocationCoordinate2D(latitude: 2, longitude: 2)
    private let map = CLLocationCoordinate2D(latitude: 3, longitude: 3)

    private func latitude(_ place: WeatherPlace, authorized: Bool = true, location: CLLocationCoordinate2D?, lastKnown: CLLocationCoordinate2D?) -> Double? {
        place.coordinate(isAuthorized: authorized, location: location, lastKnown: lastKnown, mapCenter: map)?.latitude
    }

    func testDefaultDependsOnThePermission() {
        XCTAssertEqual(WeatherPlace.chosen(nil, isAuthorized: true), .mine)
        XCTAssertEqual(WeatherPlace.chosen(nil, isAuthorized: false), .map)
        XCTAssertEqual(WeatherPlace.chosen("map", isAuthorized: true), .map)
        XCTAssertEqual(WeatherPlace.chosen("mine", isAuthorized: false), .mine)
    }

    func testMyLocationNeverFallsBackToTheMap() {
        XCTAssertEqual(latitude(.mine, location: here, lastKnown: before), 1)
        XCTAssertEqual(latitude(.mine, location: nil, lastKnown: before), 2)
        XCTAssertNil(latitude(.mine, location: nil, lastKnown: nil))
        XCTAssertNil(latitude(.mine, authorized: false, location: here, lastKnown: before))
    }

    func testMapCentreIgnoresTheLocation() {
        XCTAssertEqual(latitude(.map, location: here, lastKnown: before), 3)
        XCTAssertEqual(latitude(.map, authorized: false, location: nil, lastKnown: nil), 3)
    }
}
