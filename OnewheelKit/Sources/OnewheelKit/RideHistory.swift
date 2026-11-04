import Foundation

/// How much energy each speed costs, pooled across every second of every
/// ride. Per-ride averages blur a ride's fast and slow stretches together;
/// this keeps them apart, so the curve shows where cruising gets expensive.
public struct EfficiencyCurve: Equatable, Sendable {
    public struct Band: Equatable, Sendable, Identifiable {
        /// Lower edge of the band in km/h.
        public let lowKPH: Double
        public let widthKPH: Double
        public let km: Double
        public let seconds: TimeInterval
        /// Pack energy, crediting regen the way the range estimate does.
        public let whPerKm: Double

        public var id: Double { lowKPH }
        public var midKPH: Double { lowKPH + widthKPH / 2 }
    }

    public let bands: [Band]

    public static let bandKPH = 2.0
    /// Below this the board is creeping or balancing, and power goes to
    /// staying upright rather than covering ground.
    public static let minimumKPH = 4.0
    /// A band needs this much riding before its number means anything.
    public static let minimumBandKm = 0.3

    public init(rides: [Ride], bandKPH: Double = Self.bandKPH) {
        var km: [Int: Double] = [:], wh: [Int: Double] = [:], seconds: [Int: TimeInterval] = [:]
        for ride in rides {
            for (point, next) in zip(ride.points, ride.points.dropFirst()) {
                guard let watts = point.watts, point.speedKPH >= Self.minimumKPH else { continue }
                let gap = next.time.timeIntervalSince(point.time)
                guard gap > 0, gap < 10 else { continue }
                let band = Int(point.speedKPH / bandKPH)
                km[band, default: 0] += point.speedKPH * gap / 3600
                wh[band, default: 0] += (watts < 0 ? watts * RangeEstimator.regenCredit : watts) * gap / 3600
                seconds[band, default: 0] += gap
            }
        }
        bands = km.keys.sorted().compactMap { band in
            guard let distance = km[band], distance >= Self.minimumBandKm else { return nil }
            return Band(lowKPH: Double(band) * bandKPH, widthKPH: bandKPH, km: distance,
                        seconds: seconds[band] ?? 0, whPerKm: max(0, wh[band] ?? 0) / distance)
        }
    }

    /// The cheapest band to cruise in.
    public var sweetSpot: Band? { bands.min { $0.whPerKm < $1.whPerKm } }
}

/// Lifetime numbers across a set of rides.
public struct RideTotals: Equatable, Sendable {
    public let rides: Int
    public let km: Double
    public let movingTime: TimeInterval
    public let energyWh: Double
    public let climbM: Double
    public let topSpeedKPH: Double
    /// Distance-weighted, so a long ride counts for more than a hop across campus.
    public let packWhPerKm: Double?
    public let longest: Ride?
    public let fastest: Ride?
    public let mostClimbing: Ride?

    public init(rides list: [Ride]) {
        rides = list.count
        km = list.reduce(0) { $0 + $1.distanceKm }
        movingTime = list.reduce(0) { $0 + $1.movingTime }
        energyWh = list.reduce(0) { $0 + $1.energyWh }
        climbM = list.reduce(0) { $0 + ($1.elevationGainM ?? 0) }
        topSpeedKPH = list.map(\.topSpeedKPH).max() ?? 0
        longest = list.max { $0.distanceKm < $1.distanceKm }
        fastest = list.max { $0.topSpeedKPH < $1.topSpeedKPH }
        mostClimbing = list.filter { ($0.elevationGainM ?? 0) > 0 }.max { ($0.elevationGainM ?? 0) < ($1.elevationGainM ?? 0) }
        let powered = list.filter { $0.packWhPerKm != nil }
        let poweredKm = powered.reduce(0) { $0 + $1.distanceKm }
        packWhPerKm = poweredKm > 0 ? powered.reduce(0) { $0 + ($1.packWhPerKm ?? 0) * $1.distanceKm } / poweredKm : nil
    }

    public var averageKPH: Double { movingTime > 0 ? km / (movingTime / 3600) : 0 }
}

/// Distance ridden in each calendar day or week, oldest first, with empty
/// periods filled in so a chart shows the gaps.
public struct RidePeriod: Equatable, Sendable, Identifiable {
    public let start: Date
    public let km: Double
    public let rides: Int
    public var id: Date { start }

    public static func periods(_ rides: [Ride], by component: Calendar.Component, calendar: Calendar = .current, through end: Date = .now) -> [RidePeriod] {
        guard let first = rides.map(\.startedAt).min() else { return [] }
        let grouped = Dictionary(grouping: rides) { calendar.dateInterval(of: component, for: $0.startedAt)?.start ?? $0.startedAt }
        guard var cursor = calendar.dateInterval(of: component, for: first)?.start else { return [] }
        let last = max(end, rides.map(\.startedAt).max() ?? end)
        var periods: [RidePeriod] = []
        while cursor <= last {
            let group = grouped[cursor] ?? []
            periods.append(RidePeriod(start: cursor, km: group.reduce(0) { $0 + $1.distanceKm }, rides: group.count))
            guard let next = calendar.date(byAdding: component, value: 1, to: cursor) else { break }
            cursor = next
        }
        return periods
    }
}

/// Rides split into list sections: one per day for the past week, then one
/// per month, so a busy history isn't one endless list.
public struct RideSection: Equatable, Sendable, Identifiable {
    public enum Period: Hashable, Sendable {
        case today, yesterday
        /// A day in the past week; the date is its start.
        case day(Date)
        /// A month further back; the date is its first day.
        case month(Date)
    }

    public let period: Period
    /// Newest first.
    public let rides: [Ride]

    public var id: Period { period }
    public var km: Double { rides.reduce(0) { $0 + $1.distanceKm } }

    /// Days this close get their own section.
    static let dailyDays = 7

    public static func sections(_ rides: [Ride], now: Date = .now, calendar: Calendar = .current) -> [RideSection] {
        let today = calendar.startOfDay(for: now)
        func period(_ ride: Ride) -> Period {
            let day = calendar.startOfDay(for: ride.startedAt)
            let daysAgo = calendar.dateComponents([.day], from: day, to: today).day ?? 0
            switch daysAgo {
            case ...0: return .today
            case 1: return .yesterday
            case ..<dailyDays: return .day(day)
            default: return .month(calendar.dateInterval(of: .month, for: day)?.start ?? day)
            }
        }
        var sections: [RideSection] = []
        for ride in rides.sorted(by: { $0.startedAt > $1.startedAt }) {
            let key = period(ride)
            if let last = sections.last, last.period == key {
                sections[sections.count - 1] = RideSection(period: key, rides: last.rides + [ride])
            } else {
                sections.append(RideSection(period: key, rides: [ride]))
            }
        }
        return sections
    }
}

/// Time spent at each speed while moving, with empty bands filled in.
public struct SpeedProfile: Equatable, Sendable {
    public struct Band: Equatable, Sendable, Identifiable {
        public let lowKPH: Double
        public let widthKPH: Double
        public let seconds: TimeInterval

        public var id: Double { lowKPH }
        public var midKPH: Double { lowKPH + widthKPH / 2 }
    }

    public let bands: [Band]
    public var totalSeconds: TimeInterval { bands.reduce(0) { $0 + $1.seconds } }

    public init(rides: [Ride], bandKPH: Double = EfficiencyCurve.bandKPH) {
        var seconds: [Int: TimeInterval] = [:]
        for ride in rides {
            for (point, next) in zip(ride.points, ride.points.dropFirst()) where point.speedKPH >= Ride.movingKPH {
                let gap = next.time.timeIntervalSince(point.time)
                guard gap > 0, gap < 10 else { continue }
                seconds[Int(point.speedKPH / bandKPH), default: 0] += gap
            }
        }
        guard let low = seconds.keys.min(), let high = seconds.keys.max() else {
            bands = []
            return
        }
        bands = (low...high).map { Band(lowKPH: Double($0) * bandKPH, widthKPH: bandKPH, seconds: seconds[$0] ?? 0) }
    }
}

/// Pack energy per distance for rides grouped by the air temperature they
/// started in. Cold cells sag and the range shrinks with them.
public struct TemperatureEfficiency: Equatable, Sendable {
    public struct Band: Equatable, Sendable, Identifiable {
        public let lowC: Double
        public let widthC: Double
        public let rides: Int
        public let km: Double
        public let whPerKm: Double

        public var id: Double { lowC }
        public var midC: Double { lowC + widthC / 2 }
    }

    public let bands: [Band]

    public static let bandC = 3.0
    static let minimumRideKm = 0.2
    static let minimumBandKm = 0.5

    public init(rides: [Ride], bandC: Double = Self.bandC) {
        var km: [Int: Double] = [:], wh: [Int: Double] = [:], count: [Int: Int] = [:]
        for ride in rides where ride.distanceKm >= Self.minimumRideKm {
            guard let rate = ride.packWhPerKm, let temperature = ride.airTemperatureC else { continue }
            let band = Int((temperature / bandC).rounded(.down))
            km[band, default: 0] += ride.distanceKm
            wh[band, default: 0] += rate * ride.distanceKm
            count[band, default: 0] += 1
        }
        bands = km.keys.sorted().compactMap { band in
            guard let distance = km[band], distance >= Self.minimumBandKm else { return nil }
            return Band(lowC: Double(band) * bandC, widthC: bandC, rides: count[band] ?? 0, km: distance,
                        whPerKm: (wh[band] ?? 0) / distance)
        }
    }
}
