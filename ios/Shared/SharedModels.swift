import ActivityKit
import Foundation
import OnewheelKit

enum AppGroup {
    static let id = "group.sh.dunkirk.unowheel"
    static var defaults: UserDefaults { UserDefaults(suiteName: id) ?? .standard }
}

/// What the widgets know about the board: the last values the app saw.
struct BoardSnapshot: Codable, Equatable {
    var name: String
    var model: String
    var batteryPercent: Int?
    var voltage: Double?
    var rideMode: String?
    var lifetime: String?
    var range: String?
    var charging: Bool? = nil
    var chargeWatts: Int? = nil
    /// Set while charging, with times rounded to the minute.
    var chargePhase: ChargePhase? = nil
    var lastRide: RideSummary? = nil
    var connected: Bool
    var updatedAt: Date

    /// Serials read better in caps (OW292642); nicknames keep their own case.
    var title: String { name.lowercased().hasPrefix("ow") && name.count > 2 ? name.uppercased() : name }

    private static let key = "boardSnapshot"

    static func load() -> BoardSnapshot? {
        guard let data = AppGroup.defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(BoardSnapshot.self, from: data)
    }

    func save() {
        guard let data = try? JSONEncoder().encode(self) else { return }
        AppGroup.defaults.set(data, forKey: Self.key)
    }

    static let preview = BoardSnapshot(name: "Turbo", model: "Pint", batteryPercent: 72, voltage: nil,
                                       rideMode: "Pacific", lifetime: "412 mi", range: "5.1 mi",
                                       lastRide: RideSummary(topSpeed: 17, unit: "mph", trip: "3.2 mi", minutes: 24, endedAt: .now),
                                       connected: false, updatedAt: .now)

    static let chargingPreview = BoardSnapshot(name: "Turbo", model: "Pint", batteryPercent: 46, voltage: nil,
                                               rideMode: "Pacific", lifetime: "412 mi", range: "3.3 mi",
                                               charging: true, chargeWatts: 170,
                                               chargePhase: .bulk(ninetyAt: .now.addingTimeInterval(1800), fullAt: .now.addingTimeInterval(3300)),
                                               connected: true, updatedAt: .now)
}

extension ChargePhase {
    /// One line for the widgets and the Live Activity; nil until there's an estimate.
    func summary(at now: Date) -> String? {
        switch self {
        case .full: "Fully charged"
        case .toppingOff(nil): "Topping off"
        case let .toppingOff(fullAt?): fullAt > now ? "Topping off, ~\(Self.wait(until: fullAt, from: now))" : "Fully charged"
        case let .bulk(ninetyAt?, _) where ninetyAt > now: "~\(Self.wait(until: ninetyAt, from: now)) to 90%"
        case .bulk: nil
        }
    }

    private static func wait(until date: Date, from now: Date) -> String {
        Units.duration(max(60, date.timeIntervalSince(now)), rounding: .toNearestOrAwayFromZero)
    }
}

struct RideSummary: Codable, Equatable, Hashable {
    var topSpeed: Int
    var unit: String
    var trip: String
    var minutes: Int
    var endedAt: Date
}

enum RideState: String, Codable, Hashable {
    case riding, braking, stopped, charging

    var label: String {
        switch self {
        case .riding: "Riding"
        case .braking: "Regen"
        case .stopped: "Stopped"
        case .charging: "Charging"
        }
    }

    var symbol: String {
        switch self {
        case .riding: "figure.skateboarding"
        case .braking: "arrow.uturn.backward"
        case .stopped: "pause.circle"
        case .charging: "bolt.fill"
        }
    }
}

struct RideAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var speed: Int
        var unit: String
        var batteryPercent: Int
        var rideMode: String
        var trip: String
        var range: String
        var rangeLearned: Bool
        var state: RideState
        var topSpeed: Int
        /// Full-scale value for the speedometer arc.
        var speedMax: Int = 20
        var chargeWatts: Int = 0
        var chargePhase: ChargePhase? = nil
        var lightsOn: Bool = false
        /// This ride, from the recorder: distance text and minutes moving.
        var rideDistance: String = ""
        var rideMinutes: Int = 0
    }

    var boardName: String
    var startedAt: Date
}
