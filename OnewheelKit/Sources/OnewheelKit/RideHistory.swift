import Foundation

/// One slice of a speed or temperature range, and the riding that fell in it.
public struct Band: Equatable, Sendable, Identifiable {
    public let low: Double
    public let width: Double
    public internal(set) var seconds: TimeInterval = 0
    /// Distance with power readings, which is what `whPerKm` divides by.
    public internal(set) var km = 0.0
    /// Pack energy, crediting regen the way the range estimate does.
    public internal(set) var wh = 0.0
    public internal(set) var rides = 0

    public var id: Double { low }
    public var mid: Double { low + width / 2 }
    public var high: Double { low + width }
    public var whPerKm: Double? { km > 0 ? max(0, wh) / km : nil }
}

/// Rides bucketed by speed or by temperature.
public struct Bands: Equatable, Sendable {
    public let all: [Band]
    /// Less riding than this and a band's efficiency is noise.
    let minimumKm: Double

    /// Bands with enough riding to rate their efficiency.
    public var rated: [Band] { all.filter { $0.km >= minimumKm } }
    public var cheapest: Band? { rated.min { ($0.whPerKm ?? 0) < ($1.whPerKm ?? 0) } }
    public var totalSeconds: TimeInterval { all.reduce(0) { $0 + $1.seconds } }

    public static let speedBandKPH = 2.0
    public static let temperatureBandC = 3.0
    /// Below this the board is creeping, and power goes to balancing rather than distance.
    static let poweredMinimumKPH = 4.0
    static let minimumSpeedBandKm = 0.3
    static let minimumTemperatureBandKm = 0.5
    static let minimumRideKm = 0.2

    /// Every second ridden, pooled by speed, so a ride's fast and slow stretches stay apart.
    public static func bySpeed(_ rides: [Ride], width: Double = speedBandKPH) -> Bands {
        var bands: [Int: Band] = [:]
        for ride in rides {
            ride.points.forEachSegment { i, seconds in
                let speed = ride.points[i].speedKPH
                guard speed >= Ride.movingKPH else { return }
                let index = Int((speed / width).rounded(.down))
                bands[index, default: Band(low: Double(index) * width, width: width)].seconds += seconds
                if let watts = ride.points[i].watts, speed >= poweredMinimumKPH {
                    bands[index]?.km += speed * seconds / 3600
                    bands[index]?.wh += RangeEstimator.packWatts(watts) * seconds / 3600
                }
            }
        }
        guard let low = bands.keys.min(), let high = bands.keys.max() else { return Bands(all: [], minimumKm: minimumSpeedBandKm) }
        return Bands(all: (low...high).map { bands[$0] ?? Band(low: Double($0) * width, width: width) },
                     minimumKm: minimumSpeedBandKm)
    }

    /// Whole rides, by the air temperature they started in.
    public static func byTemperature(_ rides: [Ride], width: Double = temperatureBandC) -> Bands {
        var bands: [Int: Band] = [:]
        for ride in rides where ride.distanceKm >= minimumRideKm {
            guard let rate = ride.packWhPerKm, let temperature = ride.airTemperatureC else { continue }
            let index = Int((temperature / width).rounded(.down))
            var band = bands[index] ?? Band(low: Double(index) * width, width: width)
            band.km += ride.distanceKm
            band.wh += rate * ride.distanceKm
            band.rides += 1
            bands[index] = band
        }
        return Bands(all: bands.keys.sorted().compactMap { bands[$0] }, minimumKm: minimumTemperatureBandKm)
    }
}

/// Lifetime numbers across a set of rides.
public struct RideTotals: Equatable, Sendable {
    public let rides: Int
    public let km: Double
    public let movingTime: TimeInterval
    public let energyWh: Double
    public let climbM: Double
    /// Distance-weighted, so a long ride counts for more than a hop across campus.
    public let packWhPerKm: Double?
    public let longest: Ride?
    public let fastest: Ride?
    public let mostClimbing: Ride?

    public init(rides: [Ride]) {
        self.rides = rides.count
        km = rides.reduce(0) { $0 + $1.distanceKm }
        movingTime = rides.reduce(0) { $0 + $1.movingTime }
        energyWh = rides.reduce(0) { $0 + $1.energyWh }
        climbM = rides.reduce(0) { $0 + ($1.elevationGainM ?? 0) }
        longest = rides.max { $0.distanceKm < $1.distanceKm }
        fastest = rides.max { $0.topSpeedKPH < $1.topSpeedKPH }
        mostClimbing = rides.filter { ($0.elevationGainM ?? 0) > 0 }.max { ($0.elevationGainM ?? 0) < ($1.elevationGainM ?? 0) }
        let powered = rides.compactMap { ride in ride.packWhPerKm.map { (rate: $0, km: ride.distanceKm) } }
        let poweredKm = powered.reduce(0) { $0 + $1.km }
        packWhPerKm = poweredKm > 0 ? powered.reduce(0) { $0 + $1.rate * $1.km } / poweredKm : nil
    }

    public var averageKPH: Double { movingTime > 0 ? km / (movingTime / 3600) : 0 }
}

/// The riding done in one calendar period.
public struct RidePeriod: Equatable, Sendable, Identifiable {
    public let start: Date
    public let totals: RideTotals
    public var id: Date { start }
    public var km: Double { totals.km }
    public var rides: Int { totals.rides }
    /// Pack energy per km over the period's powered rides, weighted by distance.
    public var whPerKm: Double? { totals.packWhPerKm }

    /// The last `count` periods up to `end`, oldest first, empty ones included.
    public static func periods(_ rides: [Ride], by component: Calendar.Component, count: Int,
                               through end: Date = .now, calendar: Calendar = .current) -> [RidePeriod] {
        guard let last = calendar.dateInterval(of: component, for: end)?.start else { return [] }
        let dated = rides.compactMap { ride in calendar.dateInterval(of: component, for: ride.startedAt).map { ($0.start, ride) } }
        let grouped = Dictionary(grouping: dated, by: \.0).mapValues { $0.map(\.1) }
        return (0..<count).reversed().compactMap { back in
            guard let start = calendar.date(byAdding: component, value: -back, to: last) else { return nil }
            return RidePeriod(start: start, totals: RideTotals(rides: grouped[start] ?? []))
        }
    }
}

/// Time spent riding by weekday and time of day.
public struct RideClock: Equatable, Sendable {
    public struct Cell: Equatable, Sendable, Identifiable {
        /// `Calendar` weekday, 1 is Sunday.
        public let weekday: Int
        /// First hour of the block.
        public let hour: Int
        public internal(set) var seconds: TimeInterval = 0
        public internal(set) var rides = 0
        public var id: Int { weekday * 100 + hour }
    }

    /// Every weekday and block, empty ones included, Sunday first.
    public let cells: [Cell]
    public static let blockHours = 3

    public init(rides: [Ride], calendar: Calendar = .current) {
        var cells = (1...7).flatMap { day in
            stride(from: 0, to: 24, by: Self.blockHours).map { Cell(weekday: day, hour: $0) }
        }
        for ride in rides {
            let day = calendar.component(.weekday, from: ride.startedAt)
            let block = calendar.component(.hour, from: ride.startedAt) / Self.blockHours
            let index = (day - 1) * (24 / Self.blockHours) + block
            cells[index].seconds += ride.movingTime
            cells[index].rides += 1
        }
        self.cells = cells
    }

    /// The block you ride in most, or nil before any riding.
    public var busiest: Cell? { Self.most(cells) }

    /// The weekday you ride most in the block holding `hour`, or nil if you never ride then.
    public func busiestOn(hour: Int) -> Cell? {
        let block = hour / Self.blockHours * Self.blockHours
        return Self.most(cells.filter { $0.hour == block })
    }

    private static func most(_ cells: [Cell]) -> Cell? {
        cells.filter { $0.seconds > 0 }.max { $0.seconds < $1.seconds }
    }
}

/// Rides split into list sections: one per day for the past week, then one per month.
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
    public internal(set) var rides: [Ride]

    public var id: Period { period }
    public var totals: RideTotals { RideTotals(rides: rides) }

    static let dailyDays = 7

    public static func sections(_ rides: [Ride], now: Date = .now, calendar: Calendar = .current) -> [RideSection] {
        let today = calendar.startOfDay(for: now)
        func period(_ ride: Ride) -> Period {
            let day = calendar.startOfDay(for: ride.startedAt)
            switch calendar.dateComponents([.day], from: day, to: today).day ?? 0 {
            case ...0: return .today
            case 1: return .yesterday
            case ..<dailyDays: return .day(day)
            default: return .month(calendar.dateInterval(of: .month, for: day)?.start ?? day)
            }
        }
        var sections: [RideSection] = []
        for ride in rides.sorted(by: { $0.startedAt > $1.startedAt }) {
            let key = period(ride)
            if sections.last?.period == key {
                sections[sections.count - 1].rides.append(ride)
            } else {
                sections.append(RideSection(period: key, rides: [ride]))
            }
        }
        return sections
    }
}

/// Everything the Stats screen shows, worked out once per set of rides.
public struct RideStats: Equatable, Sendable {
    public let totals: RideTotals
    public let speed: Bands
    public let temperature: Bands
    public let clock: RideClock
    /// Efficiency week by week, for the last few months.
    public let weeks: [RidePeriod]
    /// The weeks with enough power readings to rate.
    public var ratedWeeks: [RidePeriod] { weeks.filter { $0.whPerKm != nil } }

    public static let trendWeeks = 12

    public init(rides: [Ride], speedBandKPH: Double = Bands.speedBandKPH, temperatureBandC: Double = Bands.temperatureBandC) {
        totals = RideTotals(rides: rides)
        speed = Bands.bySpeed(rides, width: speedBandKPH)
        temperature = Bands.byTemperature(rides, width: temperatureBandC)
        clock = RideClock(rides: rides)
        weeks = RidePeriod.periods(rides, by: .weekOfYear, count: Self.trendWeeks)
    }
}
