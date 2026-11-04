import Foundation

/// Follows one charging session and estimates when the board will say 100%.
///
/// Measured on a 5208 Pint: the charger holds about 3.1 A (190 W) and the
/// percentage climbs linearly at about 28 s per point. At about 88% the
/// pack reaches 63 V (4.2 V per cell), the charger switches to constant
/// voltage, and the board jumps straight to 99-100%. It keeps charging
/// for 30+ minutes after that while the power tapers from ~150 W to ~20 W.
/// So "100%" arrives at the start of the taper. The estimate stops at the
/// jump, which is also when the board passes 90%: past that point the cells
/// gain little for a lot of waiting.
///
/// The taper after the jump is close to exponential: about 150 W falling
/// by a factor of e every 8.5 minutes, down to a trickle of 3-6 W after
/// half an hour. That tail is roughly a tenth of the pack, so the charge
/// is done when the taper finishes, not when the board says 100%.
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

    /// Below this the charger is only trickling; the cells are as full as
    /// they will get. About C/20 for a Pint pack.
    public static let doneWatts = 8.0
    /// Power at the start of the taper, right after the jump.
    static let taperStartWatts = 150.0
    /// The taper's decay time, measured on a 5208 Pint.
    static let defaultTaperSeconds = 510.0
    /// Readings this low are quantised into steps of a few watts, too
    /// coarse to fit the decay.
    static let taperFitMinimumWatts = 12.0
    static let taperFitMinimumSeconds: TimeInterval = 240
    /// How far back to average the charge power, which wobbles sample to sample.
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

    /// Past the jump the board reads 99-100% while the charger tapers.
    /// Charge power gets small and noisy there, so the percentage alone
    /// decides; the charging bit says whether the charger is still on.
    public static func isToppingOff(percent: Int?, watts: Double? = nil) -> Bool {
        (percent ?? 0) >= jumpPercent
    }

    /// Average charge power over the session.
    public var averageWatts: Double? {
        let watts = samples.compactMap(\.watts)
        guard !watts.isEmpty else { return nil }
        return watts.reduce(0, +) / Double(watts.count)
    }

    public func secondsToFull(packWattHours: Double) -> TimeInterval? {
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

    /// The taper's decay time on this charge: a least-squares fit of log
    /// power against time while topping off.
    var measuredTaperSeconds: Double? {
        let taper = samples.filter { $0.percent >= Self.jumpPercent && ($0.watts ?? 0) >= Self.taperFitMinimumWatts }
        guard taper.count >= 5, let first = taper.first, let last = taper.last,
              last.date.timeIntervalSince(first.date) >= Self.taperFitMinimumSeconds else { return nil }
        let xs = taper.map { $0.date.timeIntervalSince(first.date) }
        let ys = taper.map { log($0.watts ?? 1) }
        let meanX = xs.reduce(0, +) / Double(xs.count), meanY = ys.reduce(0, +) / Double(ys.count)
        let sxx = xs.reduce(0) { $0 + ($1 - meanX) * ($1 - meanX) }
        let sxy = zip(xs, ys).reduce(0) { $0 + ($1.0 - meanX) * ($1.1 - meanY) }
        guard sxx > 0, sxy < 0 else { return nil }
        let seconds = -sxx / sxy
        return (120...1800).contains(seconds) ? seconds : nil
    }

    var taperSeconds: Double { measuredTaperSeconds ?? typicalTaperSeconds ?? Self.defaultTaperSeconds }

    /// Charge power averaged over the last minute and a half.
    var recentWatts: Double? {
        guard let last = samples.last else { return nil }
        let recent = samples.filter { last.date.timeIntervalSince($0.date) <= Self.recentWattsWindow }.compactMap(\.watts)
        return recent.isEmpty ? nil : recent.reduce(0, +) / Double(recent.count)
    }

    /// Time until the charger is down to a trickle and the pack is truly
    /// full. Before the jump this adds a whole taper to the time to 90%.
    public func secondsToDone(packWattHours: Double) -> TimeInterval? {
        guard let percent = latestPercent else { return nil }
        let taper = taperSeconds
        if percent < Self.jumpPercent {
            guard let toJump = secondsToFull(packWattHours: packWattHours) else { return nil }
            return toJump + taper * log(Self.taperStartWatts / Self.doneWatts)
        }
        guard let watts = recentWatts else { return nil }
        guard watts > Self.doneWatts else { return 0 }
        return taper * log(min(watts, Self.taperStartWatts) / Self.doneWatts)
    }

    /// The charger has finished tapering, so unplugging loses nothing.
    public var isDone: Bool {
        guard let percent = latestPercent, percent >= Self.jumpPercent, let watts = recentWatts else { return false }
        return watts <= Self.doneWatts
    }
}
