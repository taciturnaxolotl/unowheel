import Charts
import OnewheelKit
import SwiftUI

/// Every ride at once, laid out like Health: a big number over each chart
/// that follows your finger as you scrub.
struct RideStatsView: View {
    @Environment(BoardConnection.self) private var connection
    @AppStorage("useMetric") private var useMetric = Locale.current.measurementSystem == .metric
    let rides: [Ride]

    var body: some View {
        let units = Units(metric: useMetric)
        let stats = RideStats(rides: rides, speedBandKPH: units.speedBandKPH, temperatureBandC: units.temperatureBandC)
        let totals = stats.totals
        ScrollView {
            VStack(spacing: 12) {
                DistanceCard(rides: rides).card()
                if !stats.ratedWeeks.isEmpty {
                    EfficiencyTrendCard(weeks: stats.weeks, units: units).card()
                }
                SpeedCard(bands: stats.speed, totals: totals, units: units).card()
                if !stats.speed.rated.isEmpty {
                    EfficiencyBySpeedCard(bands: stats.speed, units: units).card()
                }
                if stats.temperature.rated.count >= 2 {
                    TemperatureCard(bands: stats.temperature, model: connection.rides.insights(for: connection.boardName)?.efficiency, units: units).card()
                }
                RideClockCard(clock: stats.clock).card()
                StatGrid(stats: [
                    ("Rides", "\(totals.rides)"),
                    ("Distance", units.distance(totals.km)),
                    ("Moving time", Units.duration(totals.movingTime)),
                    ("Average speed", units.speed(totals.averageKPH)),
                    ("Energy", totals.energyWh > 0 ? String(format: "%.0f Wh", totals.energyWh) : nil),
                    ("Climbed", totals.climbM > 0 ? units.height(totals.climbM) : nil),
                ].filter { $0.1 != nil })
                RecordsCard(totals: totals, units: units)
            }
            .padding()
        }
        .navigationTitle("Stats")
    }
}

/// The longest, fastest and hilliest rides, each opening its ride.
private struct RecordsCard: View {
    let totals: RideTotals
    let units: Units

    var body: some View {
        let rows: [(String, Ride, String)] = [
            totals.longest.map { ("Longest", $0, units.distance($0.distanceKm)) },
            totals.fastest.map { ("Fastest", $0, units.speed($0.topSpeedKPH)) },
            totals.mostClimbing.flatMap { ride in ride.elevationGainM.map { ("Most climbing", ride, units.height($0)) } },
        ].compactMap { $0 }
        VStack(alignment: .leading, spacing: 0) {
            Text("Records").font(.caption).foregroundStyle(.secondary).padding(.bottom, 4)
            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                if index > 0 { Divider() }
                RecordRow(label: row.0, ride: row.1, value: row.2)
            }
        }
        .card()
    }
}

/// The number above a chart: what the whole chart adds up to, or the
/// value under your finger while you scrub.
struct ChartHeader: View {
    let label: String
    let value: String
    var unit = ""
    var detail: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value).font(.system(.title, design: .rounded).weight(.semibold))
                Text(unit).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            }
            .monospacedDigit()
            Text(detail ?? " ")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The item whose centre is closest to a scrubbed x value.
func nearest<T>(_ items: [T], to x: Double?, by position: (T) -> Double) -> T? {
    guard let x else { return nil }
    return items.min { abs(position($0) - x) < abs(position($1) - x) }
}

private enum DistanceSpan: String, CaseIterable, Identifiable {
    case week = "W", month = "M", halfYear = "6M", year = "Y"
    var id: Self { self }
    var component: Calendar.Component {
        switch self {
        case .week, .month: .day
        case .halfYear: .weekOfYear
        case .year: .month
        }
    }
    var count: Int {
        switch self {
        case .week: 7
        case .month: 30
        case .halfYear: 26
        case .year: 12
        }
    }
}

private struct DistanceCard: View {
    @AppStorage("useMetric") private var useMetric = Locale.current.measurementSystem == .metric
    let rides: [Ride]
    @State private var span = DistanceSpan.week

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Range", selection: $span) {
                ForEach(DistanceSpan.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            DistanceChart(periods: RidePeriod.periods(rides, by: span.component, count: span.count), span: span,
                          units: Units(metric: useMetric))
                .id(span)
        }
    }
}

/// The bars and header; scrubbing redraws only this, not the periods.
private struct DistanceChart: View {
    let periods: [RidePeriod]
    let span: DistanceSpan
    let units: Units
    @State private var scrubbed: Date?

    var body: some View {
        let selected = scrubbed.flatMap { date in periods.last { $0.start <= date } }
        VStack(alignment: .leading, spacing: 12) {
            if let selected {
                ChartHeader(label: Units.rides(selected.rides),
                            value: String(format: "%.1f", units.scale(selected.km)), unit: units.distanceUnit,
                            detail: label(for: selected.start))
            } else {
                ChartHeader(label: "Total", value: String(format: "%.1f", units.scale(periods.reduce(0) { $0 + $1.km })),
                            unit: units.distanceUnit, detail: rangeLabel)
            }
            Chart(periods) { period in
                BarMark(x: .value("Date", period.start, unit: span.component), y: .value(units.distanceUnit, units.scale(period.km)))
                    .foregroundStyle(selected == nil || selected == period ? Color.orange : Color.orange.opacity(0.3))
                    .cornerRadius(3)
            }
            .chartXSelection(value: $scrubbed)
            .chartXAxis { axis }
            .frame(height: 180)
        }
        .sensoryFeedback(.selection, trigger: selected?.start)
    }

    private var axis: some AxisContent {
        AxisMarks(values: axisValues) { _ in
            AxisGridLine()
            switch span {
            case .week: AxisValueLabel(format: .dateTime.weekday(.narrow), centered: true)
            case .month: AxisValueLabel(format: .dateTime.day())
            case .halfYear: AxisValueLabel(format: .dateTime.month(.abbreviated))
            case .year: AxisValueLabel(format: .dateTime.month(.narrow), centered: true)
            }
        }
    }

    private var axisValues: AxisMarkValues {
        switch span {
        case .week: .stride(by: .day)
        case .month: .stride(by: .day, count: 7)
        case .halfYear, .year: .stride(by: .month)
        }
    }

    private func label(for start: Date) -> String {
        switch span {
        case .week, .month:
            return start.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
        case .halfYear:
            let end = Calendar.current.date(byAdding: .day, value: 6, to: start) ?? start
            return (start..<end).formatted(.interval.month(.abbreviated).day())
        case .year:
            return start.formatted(.dateTime.month(.wide).year())
        }
    }

    private var rangeLabel: String {
        guard let first = periods.first?.start, let last = periods.last?.start else { return "" }
        let end = Calendar.current.date(byAdding: span.component, value: 1, to: last).flatMap {
            Calendar.current.date(byAdding: .day, value: -1, to: $0)
        } ?? last
        return span == .year
            ? (first..<end).formatted(.interval.month(.abbreviated).year())
            : (first..<end).formatted(.interval.month(.abbreviated).day().year())
    }
}

/// How long you spend at each speed.
private struct SpeedCard: View {
    let bands: Bands
    let totals: RideTotals
    let units: Units
    @State private var scrubbed: Double?

    var body: some View {
        let selected = nearest(bands.all, to: scrubbed) { units.scale($0.mid) }
        VStack(alignment: .leading, spacing: 12) {
            if let selected {
                ChartHeader(label: units.speedRange(selected.low, selected.high),
                            value: formatMinutes(selected.seconds), unit: "min",
                            detail: String(format: "%.0f%% of your riding", selected.seconds / max(bands.totalSeconds, 1) * 100))
            } else {
                ChartHeader(label: "Top speed", value: String(format: "%.0f", units.scale(totals.fastest?.topSpeedKPH ?? 0)), unit: units.speedUnit,
                            detail: "Average \(units.speed(totals.averageKPH)) while moving")
            }
            Chart(bands.all) { band in
                BandBar(band: band, x: units.scale, y: band.seconds / 60, xUnit: units.speedUnit, yUnit: "Minutes",
                        color: .orange, dimmed: selected != nil && selected != band)
            }
            .chartXSelection(value: $scrubbed)
            .chartYAxisLabel("min")
            .chartXAxisLabel(units.speedUnit, alignment: .trailing)
            .frame(height: 180)
        }
        .sensoryFeedback(.selection, trigger: selected?.id)
    }
}

/// One band as a bar with a small gap either side.
private struct BandBar: ChartContent {
    let band: Band
    let x: (Double) -> Double
    let y: Double
    var floor = 0.0
    let xUnit: String
    let yUnit: String
    let color: Color
    let dimmed: Bool

    static let gap = 0.08

    var body: some ChartContent {
        let inset = (x(band.high) - x(band.low)) * Self.gap
        RectangleMark(xStart: .value(xUnit, x(band.low) + inset), xEnd: .value(xUnit, x(band.high) - inset),
                      yStart: .value(yUnit, floor), yEnd: .value(yUnit, y))
            .foregroundStyle(color.opacity(dimmed ? 0.3 : 1))
            .cornerRadius(2)
    }
}

/// Energy per distance at each speed, pooled from every second ridden.
private struct EfficiencyBySpeedCard: View {
    let bands: Bands
    let units: Units
    @State private var scrubbed: Double?

    var body: some View {
        let rated = bands.rated
        let cheapest = bands.cheapest
        let selected = nearest(rated, to: scrubbed) { units.scale($0.mid) }
        VStack(alignment: .leading, spacing: 12) {
            if let selected, let rate = selected.whPerKm {
                ChartHeader(label: units.speedRange(selected.low, selected.high),
                            value: String(format: "%.1f", units.rate(rate)), unit: units.rateUnit,
                            detail: "\(units.distance(selected.km)) ridden at this speed")
            } else if let best = cheapest, let rate = best.whPerKm {
                ChartHeader(label: "Most efficient", value: String(format: "%.1f", units.rate(rate)), unit: units.rateUnit,
                            detail: "at \(units.speedRange(best.low, best.high))")
            }
            Chart {
                ForEach(rated) { band in
                    let rate = units.rate(band.whPerKm ?? 0)
                    LineMark(x: .value(units.speedUnit, units.scale(band.mid)), y: .value(units.rateUnit, rate))
                        .foregroundStyle(.orange)
                        .interpolationMethod(.monotone)
                    PointMark(x: .value(units.speedUnit, units.scale(band.mid)), y: .value(units.rateUnit, rate))
                        .foregroundStyle(band == cheapest ? Color.green : Color.orange)
                        .symbolSize(band == selected ? 90 : 30)
                }
                if let selected {
                    RuleMark(x: .value(units.speedUnit, units.scale(selected.mid)))
                        .foregroundStyle(Color.gray.opacity(0.6))
                }
            }
            .chartXSelection(value: $scrubbed)
            .chartYScale(domain: .automatic(includesZero: false))
            .chartYAxisLabel(units.rateUnit)
            .chartXAxisLabel(units.speedUnit, alignment: .trailing)
            .frame(height: 180)
        }
        .sensoryFeedback(.selection, trigger: selected?.id)
    }
}

/// Rides grouped by the air temperature they started in.
private struct TemperatureCard: View {
    let bands: Bands
    let model: EfficiencyModel?
    let units: Units
    @State private var scrubbed: Double?

    /// Below these the pack is cold, cool, or mild; above, warm.
    static let colors: [(belowC: Double, color: Color)] = [(10, .blue), (18, .teal), (25, .orange), (.infinity, .red)]
    /// Bars start a little under the lowest rate, so the differences show.
    static let floorShare = 0.9

    var body: some View {
        let rated = bands.rated
        let selected = nearest(rated, to: scrubbed) { units.temperature($0.mid) }
        let floor = (units.rate(rated.compactMap(\.whPerKm).min() ?? 0) * Self.floorShare).rounded(.down)
        VStack(alignment: .leading, spacing: 12) {
            if let selected, let rate = selected.whPerKm {
                ChartHeader(label: String(format: "%.0f–%.0f%@", units.temperature(selected.low), units.temperature(selected.high), units.temperatureUnit),
                            value: String(format: "%.1f", units.rate(rate)), unit: units.rateUnit,
                            detail: "\(Units.rides(selected.rides)), \(units.distance(selected.km))")
            } else if let model, model.perDegreeCold > 0 {
                ChartHeader(label: "Cold costs", value: String(format: "+%.2f", units.rate(model.perDegreeCold) / units.degrees(1)),
                            unit: "\(units.rateUnit) per degree",
                            detail: String(format: "below %.0f%@, from %d rides", units.temperature(EfficiencyModel.comfortableC), units.temperatureUnit, model.rides))
            } else {
                ChartHeader(label: "By temperature", value: "\(rated.count)", unit: "bands", detail: "air temperature at the start of each ride")
            }
            Chart(rated) { band in
                BandBar(band: band, x: units.temperature, y: units.rate(band.whPerKm ?? 0), floor: floor,
                        xUnit: units.temperatureUnit, yUnit: units.rateUnit,
                        color: Self.color(band.mid), dimmed: selected != nil && selected != band)
            }
            .chartXSelection(value: $scrubbed)
            .chartYScale(domain: .automatic(includesZero: false))
            .chartXScale(domain: .automatic(includesZero: false))
            .chartYAxisLabel(units.rateUnit)
            .chartXAxisLabel(units.temperatureUnit, alignment: .trailing)
            .frame(height: 180)
        }
        .sensoryFeedback(.selection, trigger: selected?.id)
    }

    static func color(_ celsius: Double) -> Color {
        colors.first { celsius < $0.belowC }?.color ?? .red
    }
}

private struct RecordRow: View {
    let label: String
    let ride: Ride
    let value: String

    var body: some View {
        NavigationLink {
            RideDetailView(ride: ride)
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(label).font(.subheadline.weight(.semibold))
                    Text("\(ride.title()), \(ride.startedAt.formatted(date: .abbreviated, time: .omitted))")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Text(value).font(.headline.monospacedDigit()).foregroundStyle(.orange)
                Chevron()
            }
            .padding(.vertical, 10)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

/// Efficiency week by week; a rising line means the cold or the pack is costing more.
private struct EfficiencyTrendCard: View {
    let weeks: [RidePeriod]
    let units: Units
    @State private var scrubbed: Date?

    static let height: CGFloat = 150

    var body: some View {
        let rated = weeks.filter { $0.whPerKm != nil }
        let selected = scrubbed.flatMap { date in rated.last { $0.start <= date } }
        VStack(alignment: .leading, spacing: 12) {
            if let week = selected ?? rated.last, let rate = week.whPerKm {
                ChartHeader(label: Self.label(week), value: String(format: "%.1f", units.rate(rate)), unit: units.rateUnit,
                            detail: selected == nil ? change : "\(Units.rides(week.rides)), \(units.distance(week.km))")
            }
            Chart(rated) { week in
                let rate = units.rate(week.whPerKm ?? 0)
                LineMark(x: .value("Week", week.start, unit: .weekOfYear), y: .value(units.rateUnit, rate))
                    .foregroundStyle(.green)
                    .interpolationMethod(.monotone)
                PointMark(x: .value("Week", week.start, unit: .weekOfYear), y: .value(units.rateUnit, rate))
                    .foregroundStyle(.green)
                    .symbolSize(week == selected ? 80 : 30)
            }
            .chartXSelection(value: $scrubbed)
            .chartYScale(domain: .automatic(includesZero: false))
            .chartYAxisLabel(units.rateUnit)
            .frame(height: Self.height)
        }
        .sensoryFeedback(.selection, trigger: selected?.start)
    }

    private static func label(_ week: RidePeriod) -> String {
        Calendar.current.isDate(week.start, equalTo: .now, toGranularity: .weekOfYear)
            ? "This week" : "Week of \(week.start.formatted(.dateTime.month(.abbreviated).day()))"
    }

    /// This week against last, only when both were rated; anything else would compare the wrong weeks.
    private var change: String {
        guard let now = weeks.last?.whPerKm, let before = weeks.dropLast().last?.whPerKm, before > 0 else {
            return "Weekly, from your rides with power readings"
        }
        let percent = (now - before) / before * 100
        return abs(percent) < 1 ? "About the same as last week"
            : String(format: "%.0f%% %@ than last week", abs(percent), percent < 0 ? "better" : "worse")
    }
}

/// Weekday against time of day, shaded by how long you rode then.
private struct RideClockCard: View {
    let clock: RideClock
    @State private var scrubbed: Int?

    static let height: CGFloat = 170
    /// Any riding at all shows at least this strong, so a single short ride isn't invisible.
    static let leastOpacity = 0.15
    static let emptyOpacity = 0.05

    var body: some View {
        let most = max(clock.cells.map(\.seconds).max() ?? 1, 1)
        let selected = scrubbed.flatMap { hour in clock.busiestOn(hour: hour) }
        VStack(alignment: .leading, spacing: 12) {
            if let header = selected ?? clock.busiest {
                ChartHeader(label: selected == nil ? "Most often" : "Busiest at this time",
                            value: Self.weekday(header.weekday), unit: Self.block(header.hour),
                            detail: "\(Units.rides(header.rides)), \(Units.duration(header.seconds)) moving")
            }
            Chart(clock.cells) { cell in
                RectangleMark(xStart: .value("Hour", cell.hour), xEnd: .value("Hour", cell.hour + RideClock.blockHours),
                              yStart: .value("Day", Self.top(cell.weekday) - 1), yEnd: .value("Day", Self.top(cell.weekday)))
                    .foregroundStyle(Color.orange.opacity(cell.seconds > 0
                        ? Self.leastOpacity + (1 - Self.leastOpacity) * cell.seconds / most : Self.emptyOpacity))
                    .cornerRadius(4)
            }
            .chartXSelection(value: $scrubbed)
            .chartXScale(domain: 0...24)
            .chartYScale(domain: 0...7)
            .chartYAxis {
                // Labels sit at each row's middle, so they need no centring.
                AxisMarks(position: .leading, values: (1...7).map { Double($0) - 0.5 }) { value in
                    AxisValueLabel {
                        if let y = value.as(Double.self) { Text(Self.symbol(Self.weekday(top: Int(y.rounded(.up))))) }
                    }
                }
            }
            .chartXAxis {
                AxisMarks(values: [0, 6, 12, 18, 24]) { value in
                    AxisValueLabel { if let h = value.as(Int.self) { Text(Self.hourLabel(h)) } }
                }
            }
            .frame(height: Self.height)
        }
        .sensoryFeedback(.selection, trigger: selected?.id)
    }

    /// The row's upper edge on a 0...7 axis, with the locale's first weekday at the top.
    static func top(_ weekday: Int) -> Int { 7 - (weekday - Calendar.current.firstWeekday + 7) % 7 }
    static func weekday(top: Int) -> Int { (7 - top + Calendar.current.firstWeekday - 1) % 7 + 1 }
    static func symbol(_ weekday: Int) -> String { Calendar.current.veryShortWeekdaySymbols[weekday - 1] }
    static func weekday(_ day: Int) -> String { Calendar.current.weekdaySymbols[day - 1] }
    static func hourLabel(_ hour: Int) -> String {
        (Calendar.current.date(bySettingHour: hour % 24, minute: 0, second: 0, of: .now) ?? .now).formatted(.dateTime.hour())
    }
    static func block(_ hour: Int) -> String { "\(hourLabel(hour))–\(hourLabel(hour + RideClock.blockHours))" }
}

private func formatMinutes(_ seconds: TimeInterval) -> String {
    seconds < 600 ? String(format: "%.1f", seconds / 60) : String(format: "%.0f", seconds / 60)
}
