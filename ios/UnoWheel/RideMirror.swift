import ActivityKit
import Foundation
import UIKit
import OnewheelKit
import WidgetKit

/// Pushes board state out of the app: a snapshot for the home and lock screen
/// widgets, and a Live Activity while a board is unlocked.
@MainActor
final class RideMirror {
    private var activity: Activity<RideAttributes>?
    private var lastSnapshot: BoardSnapshot?
    private var lastState: RideAttributes.ContentState?
    private var lastWidgetReload = Date.distantPast
    private var lastActivityUpdate = Date.distantPast
    /// Updates go out one at a time, so a late one can't overwrite a newer state.
    private var activityQueue: Task<Void, Never>?
    /// iOS throttles an activity that updates every second, which delays the
    /// changes that matter; speed and power only go out this often.
    static let minorUpdateInterval: TimeInterval = 3
    private var topSpeed = 0
    /// Alerts already shown during this activity, so each fires once.
    private var alertsFired: Set<String> = []
    private var lastPushbackAlert = Date.distantPast
    private var rideStartedAt: Date?
    private var rideTrip = ""
    private var reportedDisabled = false
    private var lastError: String?
    var log: (String) -> Void = { _ in }

    init() {
        // A crash or force-quit can leave an activity behind; nothing will
        // ever update it again, so clear it out on launch.
        Task {
            for leftover in Activity<RideAttributes>.activities {
                await leftover.end(nil, dismissalPolicy: .immediate)
            }
        }
    }

    /// Read once per sync rather than from UserDefaults on every use.
    private var units = Units.current

    /// `charge` is the charge phase while the board is charging, nil otherwise.
    func sync(name: String?, telemetry t: Telemetry, unlocked: Bool,
              rangeKm: Double?, rangeLearned: Bool, startedAt: Date?, charge: ChargePhase?, ride: Ride?) {
        units = .current
        guard let name else {
            finish()
            return
        }
        let range = rangeKm.map(units.shortDistance)
        let phase = charge?.mapDates(Self.minute)
        if unlocked, !t.isCharging, let speed = currentSpeed(t), speed > 0 {
            topSpeed = max(topSpeed, speed)
            if rideStartedAt == nil { rideStartedAt = .now }
            rideTrip = formattedTrip(t)
        }
        updateSnapshot(name: name, telemetry: t, connected: unlocked, range: range, phase: phase)
        if unlocked {
            updateActivity(name: name, telemetry: t, range: range, rangeLearned: rangeLearned,
                           startedAt: startedAt ?? .now, phase: phase, ride: ride)
        } else {
            endActivity()
        }
    }

    /// The lock screen may show a state the app didn't send, like an optimistic lights tap.
    func resendActivity() {
        lastState = nil
    }

    private static func minute(_ date: Date) -> Date {
        Date(timeIntervalSinceReferenceDate: (date.timeIntervalSinceReferenceDate / 60).rounded() * 60)
    }

    private func currentSpeed(_ t: Telemetry) -> Int? {
        t.speedKPH.map { Int(units.scale($0).rounded()) }
    }

    private func formattedTrip(_ t: Telemetry) -> String {
        t.tripKilometres.map(units.shortDistance) ?? ""
    }

    /// Saves the ride that just ended for the widgets, if there was one.
    private func closeRide() {
        defer {
            topSpeed = 0
            rideStartedAt = nil
            rideTrip = ""
        }
        guard topSpeed > 0, let started = rideStartedAt, var snapshot = lastSnapshot ?? BoardSnapshot.load() else { return }
        snapshot.lastRide = RideSummary(topSpeed: topSpeed, unit: units.speedUnit, trip: rideTrip,
                                        minutes: max(1, Int(Date.now.timeIntervalSince(started) / 60)), endedAt: .now)
        write(snapshot, force: true)
    }

    func finish() {
        closeRide()
        if var snapshot = lastSnapshot, snapshot.connected {
            snapshot.connected = false
            snapshot.updatedAt = .now
            write(snapshot, force: true)
        }
        endActivity()
    }

    private func updateSnapshot(name: String, telemetry t: Telemetry, connected: Bool, range: String?, phase: ChargePhase?) {
        let previous = lastSnapshot ?? BoardSnapshot.load()
        var snapshot = BoardSnapshot(
            name: name,
            model: t.model.displayName,
            batteryPercent: t.batteryPercent ?? previous?.batteryPercent,
            voltage: t.batteryVoltage ?? previous?.voltage,
            rideMode: t.rideMode.map(t.model.rideModeName) ?? previous?.rideMode,
            lifetime: t.lifetimeMiles.map(units.lifetime) ?? previous?.lifetime,
            range: range ?? previous?.range,
            charging: t.status.map(\.charging) ?? previous?.charging,
            chargeWatts: t.chargingWatts.map { Int(($0 / 5).rounded()) * 5 },
            chargePhase: phase,
            lastRide: previous?.lastRide,
            connected: connected,
            updatedAt: previous?.updatedAt ?? .now
        )
        // Only values that matter on a widget decide whether we write. Charge
        // power wobbles every few seconds; the five-minute refresh carries it.
        var comparable = snapshot
        comparable.voltage = previous?.voltage
        if snapshot.chargeWatts != nil, previous?.chargeWatts != nil { comparable.chargeWatts = previous?.chargeWatts }
        comparable.updatedAt = previous?.updatedAt ?? .now
        guard comparable != previous || Date.now.timeIntervalSince(lastWidgetReload) > 300 else { return }
        snapshot.updatedAt = .now
        write(snapshot, force: previous?.connected != connected)
    }

    private func write(_ snapshot: BoardSnapshot, force: Bool) {
        snapshot.save()
        lastSnapshot = snapshot
        guard force || Date.now.timeIntervalSince(lastWidgetReload) > 60 else { return }
        lastWidgetReload = .now
        WidgetCenter.shared.reloadAllTimelines()
    }

    private func updateActivity(name: String, telemetry t: Telemetry, range: String?, rangeLearned: Bool,
                                startedAt: Date, phase: ChargePhase?, ride: Ride?) {
        // Swiped away: leave it gone until the next connection.
        if activity?.activityState == .dismissed { return }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            if !reportedDisabled {
                reportedDisabled = true
                log("Live Activities are off in Settings")
            }
            return
        }
        let speed = currentSpeed(t) ?? 0
        let rideState: RideState = t.status?.charging == true ? .charging
            : speed < 1 ? .stopped : t.isRegenerating ? .braking : .riding
        let state = RideAttributes.ContentState(
            speed: speed,
            unit: units.speedUnit,
            batteryPercent: t.batteryPercent ?? 0,
            rideMode: t.rideMode.map(t.model.rideModeName) ?? "",
            trip: formattedTrip(t),
            range: range ?? "",
            rangeLearned: rangeLearned,
            state: rideState,
            topSpeed: topSpeed,
            speedMax: Int(units.scale(t.model.topSpeedMPH(mode: t.rideMode) / Units.milesPerKm).rounded()),
            chargeWatts: Int(((t.chargingWatts ?? 0) / 5).rounded()) * 5,
            chargePhase: phase,
            lightsOn: t.lightsOn ?? false,
            rideDistance: ride.map { units.distance($0.distanceKm) } ?? "",
            rideMinutes: ride.map { Int($0.movingTime / 60) } ?? 0
        )
        guard state != lastState else { return }
        let major = lastState.map { state.isMajorChange(from: $0) } ?? true
        guard major || Date.now.timeIntervalSince(lastActivityUpdate) >= Self.minorUpdateInterval else { return }
        lastState = state
        lastActivityUpdate = .now
        let content = ActivityContent(state: state, staleDate: .now.addingTimeInterval(60))

        if let activity, activity.activityState == .active {
            let id = activity.id
            let alert = alert(for: t, speed: speed, max: state.speedMax, phase: phase)
            let previous = activityQueue
            activityQueue = Task {
                await previous?.value
                if let alert {
                    await Self.find(id)?.update(content, alertConfiguration: alert)
                } else {
                    await Self.find(id)?.update(content)
                }
            }
            return
        }
        // iOS only lets an app start a Live Activity from the foreground, so a
        // board that auto-connects in the background gets one next time you
        // open UnoWheel.
        guard UIApplication.shared.applicationState == .active else {
            lastState = nil
            return
        }
        do {
            activity = try Activity.request(attributes: RideAttributes(boardName: name, startedAt: startedAt), content: content)
            log("Live Activity started")
        } catch {
            // Forget the state so the next tick tries again.
            lastState = nil
            let message = error.localizedDescription
            if message != lastError {
                lastError = message
                log("Live Activity failed: \(message)")
            }
        }
    }

    /// One-off alerts that light up the lock screen. Each fires once per
    /// activity, except pushback, which can repeat after a minute.
    private func alert(for t: Telemetry, speed: Int, max: Int, phase: ChargePhase?) -> AlertConfiguration? {
        func once(_ key: String, _ title: String, _ body: String) -> AlertConfiguration? {
            guard !alertsFired.contains(key) else { return nil }
            alertsFired.insert(key)
            return AlertConfiguration(title: LocalizedStringResource(stringLiteral: title),
                                      body: LocalizedStringResource(stringLiteral: body), sound: .default)
        }
        if let error = t.status?.error {
            return once("error\(error.code)", error.title, error.advice)
        }
        let battery = t.batteryPercent ?? 100
        switch phase {
        case .full: return once("done", "Fully charged", "The charger has finished topping off.")
        case .toppingOff: return once("charged", "Topping off", "Nearly full. Unplug now, or leave it to finish.")
        case .bulk: return nil
        case nil: break
        }
        if battery <= 10 { return once("battery10", "Battery 10%", "Head home soon.") }
        if battery <= 20 { return once("battery20", "Battery 20%", "Range is getting short.") }
        if max > 0, Double(speed) >= Double(max) * 0.9, Date.now.timeIntervalSince(lastPushbackAlert) > 60 {
            lastPushbackAlert = .now
            return AlertConfiguration(title: "Near top speed", body: "Pushback is close.", sound: .default)
        }
        return nil
    }

    private func endActivity() {
        alertsFired = []
        guard let activity else { return }
        self.activity = nil
        let id = activity.id
        let final = lastState.map { ActivityContent(state: $0, staleDate: nil) }
        lastState = nil
        Task { await Self.find(id)?.end(final, dismissalPolicy: .after(.now.addingTimeInterval(120))) }
    }

    private nonisolated static func find(_ id: String) -> Activity<RideAttributes>? {
        Activity<RideAttributes>.activities.first { $0.id == id }
    }
}

private extension RideAttributes.ContentState {
    /// Changes worth showing straight away: riding to charging, a new battery
    /// percent, the charge estimate moving on, or the lights.
    func isMajorChange(from old: Self) -> Bool {
        state != old.state || batteryPercent != old.batteryPercent || chargePhase != old.chargePhase
            || lightsOn != old.lightsOn || rideMode != old.rideMode || range != old.range
    }
}
