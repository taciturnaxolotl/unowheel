import Foundation

/// Where a charge is, and when the next milestone should arrive.
///
/// Measured on a 5208 Pint with its 190 W charger: the percentage climbs
/// steadily until about 88%, then jumps to 99-100% as the charger switches
/// to constant voltage. Power then decays exponentially from about 150 W
/// to a trickle over half an hour, which is roughly a tenth of the pack.
public enum ChargePhase: Codable, Hashable, Sendable {
    /// Constant current, counting up toward the jump.
    case bulk(ninetyAt: Date?, fullAt: Date?)
    /// Past the jump: the board reads 99-100% while the charger tapers.
    case toppingOff(fullAt: Date?)
    /// The charger is trickling; unplugging loses nothing.
    case full

    /// What the percentage alone says, when there's no session to measure.
    public init(percent: Int?) {
        self = (percent ?? 0) >= ChargeSession.jumpPercent ? .toppingOff(fullAt: nil) : .bulk(ninetyAt: nil, fullAt: nil)
    }

    public func mapDates(_ transform: (Date) -> Date) -> ChargePhase {
        switch self {
        case let .bulk(ninetyAt, fullAt): .bulk(ninetyAt: ninetyAt.map(transform), fullAt: fullAt.map(transform))
        case let .toppingOff(fullAt): .toppingOff(fullAt: fullAt.map(transform))
        case .full: .full
        }
    }
}

/// Follows one charging session and learns how fast this board charges.
public struct ChargeSession: Codable, Equatable, Sendable, Identifiable {
    public struct Sample: Codable, Equatable, Sendable, Identifiable {
        public let date: Date
        public let percent: Int
        public let watts: Double?
        public var volts: Double?
        public var batteryTempC: Int?
        public var id: Date { date }
    }

    public private(set) var samples: [Sample] = []
    public let id: UUID
    public let startedAt: Date
    public let board: String?
    /// How long a percent took on this board's past charges, used until
    /// this session has measured its own rate.
    public let typicalSecondsPerPercent: Double?
    /// How fast the top-off taper decayed on past charges, used until this
    /// session has measured its own.
    public let typicalTaperSeconds: Double?

    /// Percent change needed before the measured rate replaces the power guess.
    static let minimumMeasuredPoints = 3
    /// Where the board stops counting up and jumps to 100%.
    static let jumpPercent = 88

    /// Below this the charger is only trickling, about C/20 for a Pint pack.
    static let doneWatts = 8.0
    /// Power right after the jump, with the Pint's 190 W charger.
    static let taperStartWatts = 150.0
    /// The taper's decay time, measured on a 5208 Pint.
    static let defaultTaperSeconds = 510.0
    /// Lower readings come in steps of a few watts, too coarse to fit.
    static let taperFitMinimumWatts = 12.0
    static let taperFitMinimumSamples = 5
    static let taperFitMinimumSeconds: TimeInterval = 240
    /// Fits outside this are noise, not a taper.
    static let plausibleTaperSeconds: ClosedRange<TimeInterval> = 120...1800
    /// Charge power wobbles sample to sample, so average this far back.
    static let recentWattsWindow: TimeInterval = 90

    public init(id: UUID = UUID(), startedAt: Date = .now, board: String? = nil,
                typicalSecondsPerPercent: Double? = nil, typicalTaperSeconds: Double? = nil) {
        self.id = id
        self.startedAt = startedAt
        self.board = board
        self.typicalSecondsPerPercent = typicalSecondsPerPercent
        self.typicalTaperSeconds = typicalTaperSeconds
    }

    public var startPercent: Int? { samples.first?.percent }
    public var latestPercent: Int? { samples.last?.percent }

    /// Records a reading, keeping at most one sample every 30 seconds unless
    /// the percentage changed.
    public mutating func record(percent: Int, watts: Double?, volts: Double? = nil, batteryTempC: Int? = nil,
                                at date: Date = .now) {
        if let last = samples.last, last.percent == percent, date.timeIntervalSince(last.date) < 30 { return }
        samples.append(Sample(date: date, percent: percent, watts: watts, volts: volts, batteryTempC: batteryTempC))
    }

    /// Samples where the percentage changed. Measuring between these avoids
    /// skew from a session that starts partway through a percent.
    var steps: [Sample] {
        zip(samples.dropFirst(), samples).filter { $0.percent != $1.percent }.map(\.0)
    }

    var measuredSecondsPerPercent: Double? {
        let steps = steps
        guard let first = steps.first, let last = steps.last else { return nil }
        let points = last.percent - first.percent
        guard points >= Self.minimumMeasuredPoints else { return nil }
        let span = last.date.timeIntervalSince(first.date)
        return span > 0 ? span / Double(points) : nil
    }

    /// Charger energy per percent, between the first and last steps below
    /// the jump.
    var measuredWattHoursPerPercent: Double? {
        let steps = steps.filter { $0.percent < Self.jumpPercent }
        guard let first = steps.first, let last = steps.last,
              last.percent - first.percent >= Self.minimumMeasuredPoints else { return nil }
        let span = samples.filter { $0.date >= first.date && $0.date <= last.date }
        let wh = zip(span, span.dropFirst()).reduce(0.0) { total, pair in
            guard let watts = pair.0.watts else { return total }
            return total + watts * pair.1.date.timeIntervalSince(pair.0.date) / 3600
        }
        return wh > 0 ? wh / Double(last.percent - first.percent) : nil
    }

    public var isMeasured: Bool { measuredSecondsPerPercent != nil }

    /// Average charge power over the session.
    public var averageWatts: Double? {
        let watts = samples.compactMap(\.watts)
        guard !watts.isEmpty else { return nil }
        return watts.reduce(0, +) / Double(watts.count)
    }

    /// Seconds until the jump to 99-100%, nil once past it.
    func secondsToJump(packWattHours: Double) -> TimeInterval? {
        guard let percent = latestPercent, percent < Self.jumpPercent else { return nil }
        let perPercent: Double
        if let measured = measuredSecondsPerPercent ?? typicalSecondsPerPercent {
            perPercent = measured
        } else if let watts = samples.last?.watts ?? averageWatts, watts > 20 {
            perPercent = packWattHours / 100 / watts * 3600
        } else {
            return nil
        }
        return Double(max(1, Self.jumpPercent - percent)) * perPercent
    }

    /// The taper's decay time on this charge, fitted to log power over time.
    public var measuredTaperSeconds: Double? {
        let taper = samples.compactMap { sample -> (date: Date, watts: Double)? in
            guard sample.percent >= Self.jumpPercent, let watts = sample.watts, watts >= Self.taperFitMinimumWatts else { return nil }
            return (sample.date, watts)
        }
        guard taper.count >= Self.taperFitMinimumSamples, let first = taper.first, let last = taper.last,
              last.date.timeIntervalSince(first.date) >= Self.taperFitMinimumSeconds else { return nil }
        let xs = taper.map { $0.date.timeIntervalSince(first.date) }
        let ys = taper.map { log($0.watts) }
        let meanX = xs.reduce(0, +) / Double(xs.count), meanY = ys.reduce(0, +) / Double(ys.count)
        let sxx = xs.reduce(0) { $0 + ($1 - meanX) * ($1 - meanX) }
        let sxy = zip(xs, ys).reduce(0) { $0 + ($1.0 - meanX) * ($1.1 - meanY) }
        guard sxx > 0, sxy < 0 else { return nil }
        let seconds = -sxx / sxy
        return Self.plausibleTaperSeconds.contains(seconds) ? seconds : nil
    }

    var taperSeconds: Double { measuredTaperSeconds ?? typicalTaperSeconds ?? Self.defaultTaperSeconds }

    var recentWatts: Double? {
        guard let last = samples.last else { return nil }
        let recent = samples.filter { last.date.timeIntervalSince($0.date) <= Self.recentWattsWindow }.compactMap(\.watts)
        return recent.isEmpty ? nil : recent.reduce(0, +) / Double(recent.count)
    }

    /// Seconds for the taper to fall from `watts` to a trickle.
    func taperRemaining(from watts: Double) -> TimeInterval {
        taperSeconds * log(max(Self.doneWatts, min(watts, Self.taperStartWatts)) / Self.doneWatts)
    }

    public func phase(packWattHours: Double, now: Date = .now) -> ChargePhase {
        guard let percent = latestPercent else { return ChargePhase(percent: nil) }
        if percent < Self.jumpPercent {
            let toJump = secondsToJump(packWattHours: packWattHours)
            return .bulk(ninetyAt: toJump.map { now + $0 },
                         fullAt: toJump.map { now + $0 + taperRemaining(from: Self.taperStartWatts) })
        }
        guard let watts = recentWatts else { return .toppingOff(fullAt: nil) }
        return watts <= Self.doneWatts ? .full : .toppingOff(fullAt: now + taperRemaining(from: watts))
    }
}
