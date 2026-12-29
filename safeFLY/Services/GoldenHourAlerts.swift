//
//  GoldenHourAlerts.swift
//  safeFLY
//
//  A notification before the golden hour, only when the light looks promising. The app checks
//  when it comes to the foreground and when iOS grants a background refresh; each check
//  replaces what the one before it had planned.
//

import BackgroundTasks
import Combine
import Foundation
import UserNotifications

@MainActor
final class GoldenHourAlerts: ObservableObject {
    static let shared = GoldenHourAlerts()
    nonisolated static let taskID = "com.gruettecloud.safefly.goldenhour"
    static let leadOptions = [30, 60, 90, 120]

    @Published var mornings: Bool { didSet { store.set(mornings, forKey: "goldenHour.mornings") } }
    @Published var evenings: Bool { didSet { store.set(evenings, forKey: "goldenHour.evenings") } }
    /// Minutes before the golden hour starts.
    @Published var leadMinutes: Int { didSet { store.set(leadMinutes, forKey: "goldenHour.lead") } }
    @Published private(set) var isDenied = false
    /// What the last successful check found.
    @Published private(set) var next: GoldenHour?
    @Published private(set) var checkedAt: Date?

    private let store = UserDefaults.standard
    private let center = UNUserNotificationCenter.current()
    private var isChecking = false

    private init() {
        mornings = store.bool(forKey: "goldenHour.mornings")
        evenings = store.bool(forKey: "goldenHour.evenings")
        leadMinutes = store.object(forKey: "goldenHour.lead") as? Int ?? 60
        checkedAt = store.object(forKey: "goldenHour.checkedAt") as? Date
        next = store.data(forKey: "goldenHour.next").flatMap { try? JSONDecoder().decode(GoldenHour.self, from: $0) }
    }

    var isOn: Bool { mornings || evenings }

    // MARK: Checking

    /// Called when a setting changes: asks for permission once something is switched on.
    func settingsChanged() async {
        if isOn {
            let granted = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
            isDenied = !granted
        }
        await check()
        scheduleBackgroundCheck()
    }

    func checkIfStale() async {
        guard isOn else { return }
        isDenied = await center.notificationSettings().authorizationStatus == .denied
        guard checkedAt.map({ Date.now.timeIntervalSince($0) > 30 * 60 }) ?? true else { return }
        await check()
    }

    /// `inBackground`: a check that comes late may still notify at once. In the foreground
    /// iOS wouldn't show it.
    func check(inBackground: Bool = false) async {
        guard isOn else {
            center.removePendingNotificationRequests(withIdentifiers: await pendingIDs())
            planned = planned.filter { $0.value <= .now }
            return
        }
        guard !isChecking, let coordinate = SharedStore.lastLocation else { return }
        isChecking = true
        defer { isChecking = false }

        let weather = WeatherViewModel()
        weather.droneClass = SharedStore.droneClass
        weather.droneModel = SharedStore.droneModel
        weather.flightHeight = SharedStore.flightHeight
        // Without a new forecast, what is planned stays.
        guard await weather.load(for: coordinate), let response = weather.currentWeather else { return }

        let now = Date.now
        let upcoming = GoldenHour.upcoming(after: now, coordinate: coordinate, weather: response).filter(isWanted)
        next = upcoming.first
        checkedAt = now
        store.set(now, forKey: "goldenHour.checkedAt")
        store.set(try? JSONEncoder().encode(next), forKey: "goldenHour.next")

        var plan = planned.filter { $0.value <= now && $0.value > now.addingTimeInterval(-3 * 86_400) }
        center.removePendingNotificationRequests(withIdentifiers: await pendingIDs())
        for golden in upcoming where golden.light.isPromising {
            guard let date = Self.fireDate(for: golden, leadMinutes: leadMinutes, now: now, alreadySent: plan[golden.id] != nil, mayFireNow: inBackground) else { continue }
            // Nothing is claimed about flying where the hourly verdicts don't reach.
            guard let verdict = Self.verdict(for: golden, hours: weather.hourAssessments) else { continue }
            let content = Self.content(for: golden, verdict: verdict, place: weather.locationName, timeZone: response.timeZone, now: date)
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, date.timeIntervalSinceNow), repeats: false)
            do {
                try await center.add(UNNotificationRequest(identifier: golden.id, content: content, trigger: trigger))
                plan[golden.id] = date
            } catch { continue }
        }
        planned = plan
    }

    private func isWanted(_ golden: GoldenHour) -> Bool { golden.kind == .morning ? mornings : evenings }

    private func pendingIDs() async -> [String] {
        await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix("goldenhour.") }
    }

    /// When each golden hour's notification fires or fired, so none is sent twice.
    private var planned: [String: Date] {
        get { store.dictionary(forKey: "goldenHour.planned") as? [String: Date] ?? [:] }
        set { store.set(newValue, forKey: "goldenHour.planned") }
    }

    nonisolated static func fireDate(for golden: GoldenHour, leadMinutes: Int, now: Date, alreadySent: Bool, mayFireNow: Bool) -> Date? {
        guard !alreadySent, golden.start > now else { return nil }
        let date = golden.start.addingTimeInterval(-Double(leadMinutes) * 60)
        if date > now { return date }
        return mayFireNow ? now : nil
    }

    /// The verdict while the sun is up: the first hour of an evening, the last of a morning.
    static func verdict(for golden: GoldenHour, hours: [WeatherViewModel.HourAssessment]) -> FlightCondition? {
        let moment = golden.kind == .evening ? golden.start : golden.end
        return hours.last { $0.forecast.time <= moment && moment < $0.forecast.time.addingTimeInterval(3600) }?.assessment.condition
    }

    static func content(for golden: GoldenHour, verdict: FlightCondition, place: String?, timeZone: TimeZone, now: Date) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = String(format: NSLocalizedString("Golden hour from %@", comment: "Notification title with a start time"), WeatherFormat.dayTime(golden.start, in: timeZone, now: now))
        let flight = verdict == .poor
            ? NSLocalizedString("Weather not suitable for flying: photos from the ground only.", comment: "Golden hour notification: do not fly")
            : String(format: NSLocalizedString("Flight weather: %@.", comment: "Golden hour notification: the flight verdict"), verdict.title)
        let light = [golden.light.title, place?.components(separatedBy: ",").first].compactMap { $0 }.joined(separator: ", ")
        content.body = "\(light). \(flight)"
        content.sound = .default
        return content
    }

    // MARK: Background

    /// iOS decides when, and whether, the check runs.
    func scheduleBackgroundCheck() {
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.taskID)
        guard isOn else { return }
        let request = BGAppRefreshTaskRequest(identifier: Self.taskID)
        request.earliestBeginDate = .now.addingTimeInterval(2 * 3600)
        try? BGTaskScheduler.shared.submit(request)
    }
}
