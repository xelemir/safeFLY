//
//  KpIndexService.swift
//  safeFLY
//
//  Planetary Kp index from NOAA's Space Weather Prediction Center. Geomagnetic storms (Kp 5
//  and up) can degrade satellite positioning and disturb the compass. The index is one value
//  for the whole planet per three-hour period, so no location is sent.
//

import Foundation

struct KpForecast {
    struct Period: Equatable {
        let start: Date
        let kp: Double

        static let duration: TimeInterval = 3 * 3600
        var end: Date { start.addingTimeInterval(Self.duration) }
    }

    /// From here the flight verdict turns to caution: a moderate storm (G2) on NOAA's scale.
    static let cautionThreshold = 6

    let periods: [Period]   // sorted ascending by start

    /// Kp as a whole number, as NOAA's storm scale counts it (6- or 5.67 is 6), for the period containing `date`; nil when the data doesn't cover it.
    func value(at date: Date) -> Int? {
        periods.first { $0.start <= date && date < $0.end }.map { Self.whole($0.kp) }
    }

    private static func whole(_ kp: Double) -> Int { Int(kp.rounded()) }
}

enum KpIndexService {
    /// Observed values of the past week, then estimates for today and predictions for the
    /// coming days, all in one list.
    private static let url = URL(string: "https://services.swpc.noaa.gov/products/noaa-planetary-k-index-forecast.json")!

    static func fetch() async throws -> KpForecast {
        var request = URLRequest(url: url)
        request.timeoutInterval = 10
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        return try parse(data)
    }

    static func parse(_ data: Data) throws -> KpForecast {
        struct Entry: Decodable {
            let time_tag: String
            let kp: Double?
        }

        // UTC without a zone suffix, marking the start of the three-hour period.
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"

        let periods = try JSONDecoder().decode([Entry].self, from: data).compactMap { entry -> KpForecast.Period? in
            guard let start = formatter.date(from: entry.time_tag), let kp = entry.kp else { return nil }
            return KpForecast.Period(start: start, kp: kp)
        }
        return KpForecast(periods: periods.sorted { $0.start < $1.start })
    }
}
