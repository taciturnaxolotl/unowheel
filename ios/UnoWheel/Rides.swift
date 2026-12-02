import CoreLocation
import CoreMotion
import Foundation
import Observation
import OnewheelKit

/// Rides saved as one JSON file each, newest first. Files keep the raw
/// GPS; `rides` holds cleaned routes, so the cleanup can be retuned later.
@MainActor
@Observable
final class RideStore {
    private(set) var rides: [Ride] = [] {
        didSet {
            byBoard = Dictionary(grouping: rides) { $0.board.lowercased() }
            insights = byBoard.mapValues(RideInsights.init)
            totals = byBoard.mapValues(RideTotals.init)
        }
    }
    /// Worked out once per change rather than on every redraw.
    private var byBoard: [String: [Ride]] = [:]
    private var insights: [String: RideInsights] = [:]
    private var totals: [String: RideTotals] = [:]

    private let folder: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let url = base.appending(path: "rides", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    /// Hundreds of rides take a while to decode and clean, so they load in
    /// the background and the board screen shows straight away.
    private(set) var isLoaded = false
    @ObservationIgnored private var loading: Task<Void, Never>?
    /// Deleted before loading finished, so the loaded copy mustn't bring them back.
    @ObservationIgnored private var deletedWhileLoading: Set<UUID> = []

    init() {
        loading = Task { [weak self, folder] in
            let loaded = await Self.load(from: folder)
            guard let self else { return }
            // Rides saved while loading are newer than their files as read.
            let kept = Set(rides.map(\.id)).union(deletedWhileLoading)
            rides = (rides + loaded.filter { !kept.contains($0.id) }).sorted { $0.startedAt > $1.startedAt }
            deletedWhileLoading = []
            isLoaded = true
            Task { await self.annotate() }
        }
    }

    func waitUntilLoaded() async {
        await loading?.value
    }

    func insights(for board: String?) -> RideInsights? {
        board.flatMap { insights[$0.lowercased()] }
    }

    func totals(for board: String?) -> RideTotals {
        board.flatMap { totals[$0.lowercased()] } ?? RideTotals(rides: rides(for: board))
    }

    func rename(_ ride: Ride, to title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        update(ride.id) { $0.customTitle = trimmed.isEmpty ? nil : trimmed }
    }

    /// Looks up where rides started and ended, for their titles, and the
    /// weather they started in. Apple rate-limits geocoding, so this goes
    /// one ride at a time.
    private func annotate() async {
        // The pass after loading picks up anything saved before then.
        guard isLoaded else { return }
        guard !annotating else {
            annotateAgain = true
            return
        }
        annotating = true
        defer { annotating = false }
        repeat {
            annotateAgain = false
            // Each ride is asked about once per launch, so a spot with no name isn't looked up forever.
            for ride in rides where looked.insert(ride.id).inserted {
                let first = ride.points.first(where: \.hasLocation)
                if ride.startPlace == nil, let start = await Self.place(for: first) {
                    let end = await Self.place(for: ride.points.last(where: \.hasLocation))
                    update(ride.id) {
                        $0.startPlace = start
                        $0.endPlace = end
                    }
                }
                // Weather is town-scale, so a ride without a fix borrows a nearby ride's.
                if ride.weather == nil, let coordinate = first?.coordinate ?? coordinate(near: ride.startedAt),
                   let weather = await WeatherLookup.weather(at: coordinate, on: ride.startedAt) {
                    update(ride.id) { $0.weather = weather }
                }
            }
        } while annotateAgain
    }

    @ObservationIgnored private var annotating = false
    @ObservationIgnored private var annotateAgain = false
    @ObservationIgnored private var looked: Set<UUID> = []

    /// Where the phone was on the ride with a fix closest to `date`.
    func coordinate(near date: Date) -> CLLocationCoordinate2D? {
        rides.filter(\.hasRoute)
            .min { abs($0.startedAt.timeIntervalSince(date)) < abs($1.startedAt.timeIntervalSince(date)) }?
            .points.first(where: \.hasLocation)?.coordinate
    }

    /// The most specific useful name: a park or landmark, then the
    /// neighbourhood, then the town.
    private static func place(for point: RidePoint?) async -> String? {
        guard let lat = point?.latitude, let lon = point?.longitude else { return nil }
        let placemark = try? await CLGeocoder().reverseGeocodeLocation(CLLocation(latitude: lat, longitude: lon)).first
        return placemark?.areasOfInterest?.first ?? placemark?.subLocality ?? placemark?.locality
    }

    /// Every saved ride, cleaned, decoded across all cores.
    @concurrent private nonisolated static func load(from folder: URL) async -> [Ride] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return await withTaskGroup(of: Ride?.self) { group in
            for file in files {
                group.addTask { read(file)?.cleanedRoute() }
            }
            var rides: [Ride] = []
            for await ride in group {
                if let ride { rides.append(ride) }
            }
            return rides
        }
    }

    /// Saves a newly recorded ride and looks up its place and weather.
    func add(_ ride: Ride) {
        save(ride)
        Task { await annotate() }
    }

    /// Saves a ride as recorded.
    func save(_ ride: Ride) {
        guard let data = try? JSONEncoder().encode(ride) else { return }
        try? data.write(to: file(for: ride.id), options: .atomic)
        rides = (rides.filter { $0.id != ride.id } + [ride.cleanedRoute()]).sorted { $0.startedAt > $1.startedAt }
    }

    /// Edits the saved raw ride, not the cleaned copy in `rides`.
    private func update(_ id: UUID, _ change: (inout Ride) -> Void) {
        guard var ride = Self.read(file(for: id)) else { return }
        change(&ride)
        save(ride)
    }

    private nonisolated static func read(_ url: URL) -> Ride? {
        try? JSONDecoder().decode(Ride.self, from: Data(contentsOf: url))
    }

    func delete(_ ride: Ride) {
        try? FileManager.default.removeItem(at: file(for: ride.id))
        if !isLoaded { deletedWhileLoading.insert(ride.id) }
        rides.removeAll { $0.id == ride.id }
    }

    func rides(for board: String?) -> [Ride] {
        guard let board else { return rides }
        return byBoard[board.lowercased()] ?? []
    }

    private func file(for id: UUID) -> URL { folder.appending(path: "\(id.uuidString).json") }
}

enum LocationProblem: Equatable {
    case off, whileUsing, approximate

    var headline: String {
        switch self {
        case .off: "Location is off"
        case .whileUsing: "Location isn't set to Always"
        case .approximate: "Precise Location is off"
        }
    }

    var detail: String {
        switch self {
        case .off: "Rides record without a map or weather."
        case .whileUsing: "Rides that start with your phone locked record without a map."
        case .approximate: "Ride maps will be too rough to follow your path."
        }
    }
}

/// Starts a ride when the board starts moving, samples GPS and board data
/// every second, and saves it when the board stops for a while or drops.
@MainActor
final class RideRecorder: NSObject {
    let store: RideStore
    var log: (String) -> Void = { _ in }

    private(set) var current: Ride?
    private var tripStart: Int?
    private var lastMoving = Date.distantPast
    /// Latest fix, good or not. Each is used once: indoors no new fixes
    /// arrive, and repeating the last one pins the route to a doorway.
    private var lastFix: CLLocation?
    /// Last usable fix while a ride is on; nil otherwise.
    private(set) var latestFix: CLLocation?
    /// Where the phone last knew it was, ride or not.
    var lastKnownCoordinate: CLLocationCoordinate2D? { latestFix?.coordinate ?? manager.location?.coordinate }
    private static let fixFreshness: TimeInterval = 3
    /// Fixes less accurate than this are recorded as accuracy only, which
    /// tells a weak signal apart from no fixes at all.
    private static let usableAccuracyM: CLLocationAccuracy = 20
    private let altimeter = CMAltimeter()
    /// Latest barometric height since the ride began, in metres.
    private var climb: Double?
    /// Board counters at the last sample, for amp-hours since the ride began.
    private var lastCounters: (used: Int, regen: Int)?
    private var usedAh = 0.0
    private var regenAh = 0.0
    private var lastSample = Date.distantPast
    /// After you end a ride by hand, wait for the board to stop before
    /// starting another, so it doesn't restart mid-roll.
    private var holdUntilStopped = false
    private let manager = CLLocationManager()
    private var backgroundSession: CLBackgroundActivitySession?
    private var updating = false

    /// How long the board can sit still before the ride ends.
    static let stopTimeout: TimeInterval = 5 * 60

    /// The ride so far, so it survives iOS ending the app mid-ride.
    private static let checkpoint = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appending(path: "ride-in-progress.json")
    private static let checkpointInterval: TimeInterval = 30
    private var lastCheckpoint = Date.distantPast
    /// Writes and removals run in order, so a late write can't bring back a finished ride.
    private var checkpointQueue: Task<Void, Never>?

    init(store: RideStore) {
        self.store = store
        super.init()
        manager.delegate = self
        manager.activityType = .otherNavigation
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.distanceFilter = kCLDistanceFilterNone
        // iOS can mistake a smooth board ride for sitting still and pause
        // updates, and they don't come back while the phone is locked.
        manager.pausesLocationUpdatesAutomatically = false
        recoverCheckpoint()
    }

    /// Saves a ride cut short by the app being ended, as if it had finished then.
    private func recoverCheckpoint() {
        guard let data = try? Data(contentsOf: Self.checkpoint),
              let ride = try? JSONDecoder().decode(Ride.self, from: data) else { return }
        current = ride
        finish()
    }

    private func saveCheckpoint(_ ride: Ride, now: Date) {
        guard now.timeIntervalSince(lastCheckpoint) >= Self.checkpointInterval else { return }
        lastCheckpoint = now
        let url = Self.checkpoint, previous = checkpointQueue
        checkpointQueue = Task.detached(priority: .utility) {
            await previous?.value
            guard let data = try? JSONEncoder().encode(ride) else { return }
            try? data.write(to: url, options: .atomic)
        }
    }

    private func clearCheckpoint() {
        lastCheckpoint = .distantPast
        let url = Self.checkpoint, previous = checkpointQueue
        checkpointQueue = Task.detached(priority: .utility) {
            await previous?.value
            try? FileManager.default.removeItem(at: url)
        }
    }

    var isRecording: Bool { current != nil }

    /// Why rides would record without a usable map, if they would. Rides
    /// that start with the phone locked need Always; routes need Precise.
    var locationProblem: LocationProblem? {
        if Launch.demo { return nil }
        switch manager.authorizationStatus {
        case .notDetermined: return nil
        case .denied, .restricted: return .off
        case .authorizedWhenInUse: return .whileUsing
        default: return manager.accuracyAuthorization == .reducedAccuracy ? .approximate : nil
        }
    }

    /// Ask on the board screen, not mid-ride when the prompt can't be tapped.
    func requestPermissionIfNeeded() {
        if Launch.demo { return }
        switch manager.authorizationStatus {
        case .notDetermined: manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse: manager.requestAlwaysAuthorization()
        default: break
        }
    }

    /// Call once a second with the latest board state. `volts` is the pack
    /// voltage, worked out when the board doesn't report it.
    func update(board: String?, telemetry t: Telemetry, volts: Double?, live: Bool, now: Date = .now) {
        guard live, let board, !t.isCharging else {
            if current != nil { finish() }
            return
        }
        // Called from both the 1 s timer and board notifications; keep one
        // sample per second.
        guard now.timeIntervalSince(lastSample) >= 0.9 else { return }
        lastSample = now
        let speed = t.speedKPH ?? 0
        if speed >= Ride.movingKPH { lastMoving = now } else { holdUntilStopped = false }

        if current == nil {
            guard speed >= 3, !holdUntilStopped else { return }
            start(board: board, telemetry: t, now: now)
        }
        guard var ride = current else { return }
        let fix = lastFix.flatMap { now.timeIntervalSince($0.timestamp) < Self.fixFreshness ? $0 : nil }
        let location = fix.flatMap { $0.horizontalAccuracy <= Self.usableAccuracyM ? $0 : nil }
        lastFix = nil
        ride.points.append(RidePoint(time: now,
                                     latitude: location?.coordinate.latitude,
                                     longitude: location?.coordinate.longitude,
                                     altitude: location?.altitude,
                                     speedKPH: speed,
                                     batteryPercent: t.batteryPercent,
                                     watts: t.motorWatts,
                                     motorTempC: t.motorTemperatureC,
                                     controllerTempC: t.controllerTemperatureC,
                                     batteryTempC: t.batteryTemperatureC,
                                     volts: volts,
                                     climbM: climb,
                                     rideMode: t.rideMode,
                                     status: t.statusError,
                                     pitch: t.pitch,
                                     usedAh: usedAh,
                                     regenAh: regenAh,
                                     accuracyM: fix?.horizontalAccuracy))
        countAmpHours(t)
        // The trip counter can arrive a moment after the ride starts.
        if tripStart == nil { tripStart = t.tripRevolutions }
        if let start = tripStart, let trip = t.tripRevolutions, trip >= start {
            ride.odometerKm = Double(trip - start) * t.model.wheelCircumferenceMM / 1_000_000
        }
        current = ride
        saveCheckpoint(ride, now: now)
        if now.timeIntervalSince(lastMoving) > Self.stopTimeout { finish() }
    }

    /// Ends the current ride now. Discarding throws it away.
    func end(save: Bool) {
        holdUntilStopped = true
        if save {
            finish()
        } else {
            stopLocation()
            current = nil
            clearCheckpoint()
            log("ride discarded")
        }
    }

    func finish() {
        stopLocation()
        guard var ride = current else { return }
        current = nil
        clearCheckpoint()
        // Drop the idle tail after the last movement.
        if let lastMove = ride.points.lastIndex(where: { $0.speedKPH >= Ride.movingKPH }) {
            ride.points = Array(ride.points.prefix(through: min(lastMove + 1, ride.points.count - 1)))
        }
        let cleaned = ride.cleanedRoute()
        guard cleaned.isWorthSaving else {
            log("ride too short, not saved")
            return
        }
        store.add(ride)
        log(String(format: "ride saved: %.2f km", cleaned.distanceKm))
    }

    /// Adds up the board's own charge counters, which move in 0.18 mAh steps.
    private func countAmpHours(_ t: Telemetry) {
        guard let used = t.tripAmpHoursRaw, let regen = t.tripRegenAmpHoursRaw else { return }
        defer { lastCounters = (used, regen) }
        guard let last = lastCounters else { return }
        // A 16-bit counter wrapped, or the board restarted it.
        guard used >= last.used, regen >= last.regen else { return }
        let scale = t.ampHoursPerUnit
        usedAh += Double(used - last.used) * scale
        regenAh += Double(regen - last.regen) * scale
    }

    private func start(board: String, telemetry t: Telemetry, now: Date) {
        current = Ride(board: board)
        lastCounters = nil
        usedAh = 0
        regenAh = 0
        tripStart = t.tripRevolutions
        lastMoving = now
        log("ride started")
        startLocation()
        startAltimeter()
    }

    /// Relative height needs Motion & Fitness access, asked on the first
    /// ride. Without a barometer or access, climb falls back to GPS.
    private func startAltimeter() {
        guard CMAltimeter.isRelativeAltitudeAvailable(), CMAltimeter.authorizationStatus() != .denied else { return }
        altimeter.startRelativeAltitudeUpdates(to: .main) { [weak self] data, _ in
            guard let data else { return }
            MainActor.assumeIsolated { self?.climb = data.relativeAltitude.doubleValue }
        }
    }

    private func startLocation() {
        // Screenshots run without a permission prompt in the way.
        if Launch.demo { return }
        switch manager.authorizationStatus {
        case .notDetermined:
            // Starts once you answer, via the authorization callback.
            manager.requestWhenInUseAuthorization()
            return
        case .authorizedWhenInUse:
            // Always lets a ride that starts with the phone locked get a map.
            // iOS shows this upgrade prompt once.
            manager.requestAlwaysAuthorization()
        case .denied, .restricted:
            log("location off, recording without a map")
            return
        default:
            break
        }
        guard !updating else { return }
        updating = true
        // With Always access location can start in the background; the
        // session covers While Using, where it must start in the foreground.
        if manager.authorizationStatus == .authorizedWhenInUse {
            backgroundSession = CLBackgroundActivitySession()
        }
        manager.allowsBackgroundLocationUpdates = true
        manager.showsBackgroundLocationIndicator = false
        manager.startUpdatingLocation()
    }

    private func stopLocation() {
        altimeter.stopRelativeAltitudeUpdates()
        climb = nil
        updating = false
        manager.stopUpdatingLocation()
        manager.allowsBackgroundLocationUpdates = false
        backgroundSession?.invalidate()
        backgroundSession = nil
        lastFix = nil
        latestFix = nil
    }
}

extension RideRecorder: @preconcurrency CLLocationManagerDelegate {
    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let latest = locations.last, latest.horizontalAccuracy >= 0 else { return }
        lastFix = latest
        if latest.horizontalAccuracy <= Self.usableAccuracyM { latestFix = latest }
    }

    func locationManagerDidPauseLocationUpdates(_ manager: CLLocationManager) {
        log("location paused by iOS, restarting")
        if isRecording { manager.startUpdatingLocation() }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) {
        log("location error: \(error.localizedDescription)")
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        if isRecording, status == .authorizedWhenInUse || status == .authorizedAlways {
            startLocation()
        }
    }
}
