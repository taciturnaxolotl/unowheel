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
        List {
            Section { DistanceCard(rides: rides) }
            Section { SpeedCard(bands: stats.speed, totals: totals, units: units) }
            if !stats.speed.rated.isEmpty {
                Section { EfficiencyBySpeedCard(bands: stats.speed, units: units) }
            }
            if stats.temperature.rated.count >= 2 {
                Section {
                    TemperatureCard(bands: stats.temperature, model: connection.rides.insights(for: connection.boardName)?.efficiency, units: units)
                }
            }
            Section("All time") {
                LabeledContent("Rides", value: "\(rides.count)")
                LabeledContent("Distance", value: units.distance(totals.km))
                LabeledContent("Moving time", value: Units.duration(totals.movingTime))
                LabeledContent("Average speed", value: units.speed(totals.averageKPH))
                if let rate = totals.packWhPerKm {
                    LabeledContent("Efficiency", value: units.efficiency(rate))
                }
                if totals.energyWh > 0 {
                    LabeledContent("Energy", value: String(format: "%.0f Wh", totals.energyWh))
                }
                if totals.climbM > 0 {
                    LabeledContent("Climbed", value: units.height(totals.climbM))
                }
            }
            .monospacedDigit()
            Section("Records") {
                if let ride = totals.longest { RecordRow(label: "Longest", ride: ride, value: units.distance(ride.distanceKm)) }
                if let ride = totals.fastest { RecordRow(label: "Fastest", ride: ride, value: units.speed(ride.topSpeedKPH)) }
                if let ride = totals.mostClimbing, let gain = ride.elevationGainM {
                    RecordRow(label: "Most climbing", ride: ride, value: units.height(gain))
                }
            }
        }
        .navigationTitle("Stats")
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
        .padding(.vertical, 6)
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
                ChartHeader(label: selected.rides == 1 ? "1 ride" : "\(selected.rides) rides",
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
        .padding(.vertical, 6)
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
        .padding(.vertical, 6)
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
                            detail: "\(selected.rides) \(selected.rides == 1 ? "ride" : "rides"), \(units.distance(selected.km))")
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
        .padding(.vertical, 6)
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
            LabeledContent {
                Text(value).monospacedDigit()
            } label: {
                Text(label)
                Text("\(ride.title()), \(ride.startedAt.formatted(date: .abbreviated, time: .omitted))")
            }
        }
    }
}

private func formatMinutes(_ seconds: TimeInterval) -> String {
    seconds < 600 ? String(format: "%.1f", seconds / 60) : String(format: "%.0f", seconds / 60)
}
