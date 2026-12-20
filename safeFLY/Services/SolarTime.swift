//
//  SolarTime.swift
//  safeFLY
//
//  When the sun crosses a given altitude, for the "night from" tile on the weather tab. The
//  EU drone rules count night from the end of evening civil twilight (sun 6° below the
//  horizon) to the start of morning civil twilight, and Open-Meteo only gives sunrise and
//  sunset, so the twilight times are worked out here.
//
//  The sunrise equation (NOAA's simplified form, as on Wikipedia): accurate to about a
//  minute, plenty for a tile that shows hours and minutes.
//

import Foundation
import CoreLocation

nonisolated enum SolarTime {
    /// Sun altitude at the end and start of civil twilight.
    static let civilTwilight = -6.0

    enum Event {
        case time(Date)
        /// The sun stays above the altitude all day (e.g. midsummer in northern Finland).
        case alwaysAbove
        /// The sun never gets up to the altitude (polar night).
        case alwaysBelow
    }

    /// The moment the sun sinks below (`rising == false`) or climbs above (`rising == true`)
    /// `altitude` degrees on the day that contains `noon`, which should be local noon at the
    /// coordinate.
    static func event(altitude: Double, rising: Bool, noon: Date, coordinate: CLLocationCoordinate2D) -> Event {
        let rad = Double.pi / 180
        let julianDay = noon.timeIntervalSince1970 / 86_400 + 2_440_587.5
        let n = (julianDay - 2_451_545.0 + 0.0008).rounded()

        // Mean solar time at the longitude (east positive).
        let meanSolarTime = n - coordinate.longitude / 360
        let anomaly = (357.5291 + 0.98560028 * meanSolarTime).truncatingRemainder(dividingBy: 360)
        let center = 1.9148 * sin(anomaly * rad) + 0.02 * sin(2 * anomaly * rad) + 0.0003 * sin(3 * anomaly * rad)
        let eclipticLongitude = (anomaly + center + 180 + 102.9372).truncatingRemainder(dividingBy: 360)
        let transit = 2_451_545.0 + meanSolarTime + 0.0053 * sin(anomaly * rad) - 0.0069 * sin(2 * eclipticLongitude * rad)

        let declination = asin(sin(eclipticLongitude * rad) * sin(23.4397 * rad))
        let latitude = coordinate.latitude * rad
        let cosHourAngle = (sin(altitude * rad) - sin(latitude) * sin(declination)) / (cos(latitude) * cos(declination))

        if cosHourAngle < -1 { return .alwaysAbove }
        if cosHourAngle > 1 { return .alwaysBelow }

        let hourAngle = acos(cosHourAngle) / rad
        let julian = rising ? transit - hourAngle / 360 : transit + hourAngle / 360
        return .time(Date(timeIntervalSince1970: (julian - 2_440_587.5) * 86_400))
    }
}
