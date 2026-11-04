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
        let totals = RideTotals(rides: rides)
        let units = Units(metric: useMetric)
        List {
            Section { DistanceCard(rides: rides) }
            Section { SpeedCard(rides: rides, totals: totals) }
            if rides.contains(where: \.hasPower) {
                Section { EfficiencyBySpeedCard(rides: rides) }
                if TemperatureEfficiency(rides: rides).bands.count >= 2 {
                    Section {
                        TemperatureCard(rides: rides, model: connection.rides.insights(for: connection.boardName)?.efficiency)
                    }
                }
            }
            Section("All time") {
                LabeledContent("Rides", value: "\(totals.rides)")
                LabeledContent("Distance", value: units.distance(totals.km))
                LabeledContent("Moving time", value: formatDuration(totals.movingTime))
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

/// Unit conversions for whichever system you picked.
struct Units {
    let metric: Bool

    var speedFactor: Double { metric ? 1 : 0.621371 }
    var speedUnit: String { metric ? "km/h" : "mph" }
    var distanceUnit: String { metric ? "km" : "mi" }
    var rateUnit: String { metric ? "Wh/km" : "Wh/mi" }
    var temperatureUnit: String { metric ? "°C" : "°F" }
    /// One band on the speed charts: 2 km/h, or a whole mph.
    var speedBandKPH: Double { metric ? 2 : 1.609344 }
    /// One band on the temperature chart: 3 °C, or 5 °F.
    var temperatureBandC: Double { metric ? 3 : 5.0 * 5 / 9 }

    func km(_ km: Double) -> Double { km * speedFactor }
    func kph(_ kph: Double) -> Double { kph * speedFactor }
    func rate(_ whPerKm: Double) -> Double { whPerKm / speedFactor }
    func temperature(_ celsius: Double) -> Double { metric ? celsius : celsius * 9 / 5 + 32 }

    func distance(_ km: Double) -> String { formatDistance(km, metric: metric) }
    func speed(_ kph: Double) -> String { formatSpeed(kph, metric: metric) }
    func efficiency(_ whPerKm: Double) -> String { formatEfficiency(whPerKm, metric: metric) }
    func height(_ metres: Double) -> String { metric ? String(format: "%.0f m", metres) : String(format: "%.0f ft", metres * 3.28084) }
    func speedRange(_ lowKPH: Double, _ widthKPH: Double) -> String {
        String(format: "%.0f–%.0f %@", kph(lowKPH), kph(lowKPH + widthKPH), speedUnit)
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

private struct DistanceCard: View {
    @AppStorage("useMetric") private var useMetric = Locale.current.measurementSystem == .metric
    let rides: [Ride]

    enum Span: String, CaseIterable, Identifiable {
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

    @State private var span = Span.week
    @State private var scrubbed: Date?

    var body: some View {
        let units = Units(metric: useMetric)
        let periods = Array(RidePeriod.periods(rides, by: span.component).suffix(span.count))
        let selected = scrubbed.flatMap { date in periods.last { $0.start <= date } }
        VStack(alignment: .leading, spacing: 12) {
            Picker("Range", selection: $span) {
                ForEach(Span.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            if let selected {
                ChartHeader(label: selected.rides == 1 ? "1 ride" : "\(selected.rides) rides",
                            value: String(format: "%.1f", units.km(selected.km)), unit: units.distanceUnit,
                            detail: label(for: selected.start))
            } else {
                ChartHeader(label: "Total", value: String(format: "%.1f", units.km(periods.reduce(0) { $0 + $1.km })),
                            unit: units.distanceUnit, detail: rangeLabel(periods))
            }
            Chart(periods) { period in
                BarMark(x: .value("Date", period.start, unit: span.component), y: .value(units.distanceUnit, units.km(period.km)))
                    .foregroundStyle(selected == nil || selected == period ? Color.orange : Color.orange.opacity(0.3))
                    .cornerRadius(3)
            }
            .chartXSelection(value: $scrubbed)
            .chartXAxis { axis }
            .frame(height: 180)
        }
        .padding(.vertical, 6)
        .sensoryFeedback(.selection, trigger: selected?.start)
        .onChange(of: span) { scrubbed = nil }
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

    private func rangeLabel(_ periods: [RidePeriod]) -> String {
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
    @AppStorage("useMetric") private var useMetric = Locale.current.measurementSystem == .metric
    let rides: [Ride]
    let totals: RideTotals
    @State private var scrubbed: Double?

    var body: some View {
        let units = Units(metric: useMetric)
        let profile = SpeedProfile(rides: rides, bandKPH: units.speedBandKPH)
        let selected = nearest(profile.bands, to: scrubbed) { units.kph($0.midKPH) }
        VStack(alignment: .leading, spacing: 12) {
            if let selected {
                ChartHeader(label: units.speedRange(selected.lowKPH, selected.widthKPH),
                            value: formatMinutes(selected.seconds), unit: "min",
                            detail: String(format: "%.0f%% of your riding", selected.seconds / max(profile.totalSeconds, 1) * 100))
            } else {
                ChartHeader(label: "Top speed", value: String(format: "%.0f", units.kph(totals.topSpeedKPH)), unit: units.speedUnit,
                            detail: "Average \(units.speed(totals.averageKPH)) while moving")
            }
            Chart {
                ForEach(profile.bands) { band in
                    bar(band, units: units, dimmed: selected != nil && selected != band)
                }
            }
            .chartXSelection(value: $scrubbed)
            .chartYAxisLabel("min")
            .chartXAxisLabel(units.speedUnit, alignment: .trailing)
            .frame(height: 180)
        }
        .padding(.vertical, 6)
        .sensoryFeedback(.selection, trigger: selected?.id)
    }

    private func bar(_ band: SpeedProfile.Band, units: Units, dimmed: Bool) -> some ChartContent {
        let gap = units.kph(band.widthKPH) * 0.08
        let low = units.kph(band.lowKPH) + gap
        let high = units.kph(band.lowKPH + band.widthKPH) - gap
        return RectangleMark(xStart: .value(units.speedUnit, low), xEnd: .value(units.speedUnit, high),
                             yStart: .value("Minutes", 0.0), yEnd: .value("Minutes", band.seconds / 60))
            .foregroundStyle(Color.orange.opacity(dimmed ? 0.3 : 1))
            .cornerRadius(2)
    }
}

/// Energy per distance at each speed, pooled from every second ridden.
private struct EfficiencyBySpeedCard: View {
    @AppStorage("useMetric") private var useMetric = Locale.current.measurementSystem == .metric
    let rides: [Ride]
    @State private var scrubbed: Double?

    var body: some View {
        let units = Units(metric: useMetric)
        let curve = EfficiencyCurve(rides: rides, bandKPH: units.speedBandKPH)
        let selected = nearest(curve.bands, to: scrubbed) { units.kph($0.midKPH) }
        VStack(alignment: .leading, spacing: 12) {
            if let selected {
                ChartHeader(label: units.speedRange(selected.lowKPH, selected.widthKPH),
                            value: String(format: "%.1f", units.rate(selected.whPerKm)), unit: units.rateUnit,
                            detail: "\(units.distance(selected.km)) ridden at this speed")
            } else if let best = curve.sweetSpot {
                ChartHeader(label: "Most efficient", value: String(format: "%.1f", units.rate(best.whPerKm)), unit: units.rateUnit,
                            detail: "at \(units.speedRange(best.lowKPH, best.widthKPH))")
            } else {
                ChartHeader(label: "Efficiency by speed", value: "–", detail: "Needs more rides with power readings")
            }
            if !curve.bands.isEmpty {
                Chart {
                    ForEach(curve.bands) { band in
                        LineMark(x: .value(units.speedUnit, units.kph(band.midKPH)), y: .value(units.rateUnit, units.rate(band.whPerKm)))
                            .foregroundStyle(.orange)
                            .interpolationMethod(.monotone)
                        PointMark(x: .value(units.speedUnit, units.kph(band.midKPH)), y: .value(units.rateUnit, units.rate(band.whPerKm)))
                            .foregroundStyle(band == curve.sweetSpot ? Color.green : Color.orange)
                            .symbolSize(band == selected ? 90 : 30)
                    }
                    if let selected {
                        RuleMark(x: .value(units.speedUnit, units.kph(selected.midKPH)))
                            .foregroundStyle(Color.gray.opacity(0.6))
                    }
                }
                .chartXSelection(value: $scrubbed)
                .chartYScale(domain: .automatic(includesZero: false))
                .chartYAxisLabel(units.rateUnit)
                .chartXAxisLabel(units.speedUnit, alignment: .trailing)
                .frame(height: 180)
            }
        }
        .padding(.vertical, 6)
        .sensoryFeedback(.selection, trigger: selected?.id)
    }
}

/// Rides grouped by how warm the board was when they started.
private struct TemperatureCard: View {
    @AppStorage("useMetric") private var useMetric = Locale.current.measurementSystem == .metric
    let rides: [Ride]
    let model: EfficiencyModel?
    @State private var scrubbed: Double?

    var body: some View {
        let units = Units(metric: useMetric)
        let bands = TemperatureEfficiency(rides: rides, bandC: units.temperatureBandC).bands
        let selected = nearest(bands, to: scrubbed) { units.temperature($0.midC) }
        let floorRate = (units.rate(bands.map(\.whPerKm).min() ?? 0) * 0.9).rounded(.down)
        VStack(alignment: .leading, spacing: 12) {
            if let selected {
                ChartHeader(label: String(format: "%.0f–%.0f%@", units.temperature(selected.lowC),
                                          units.temperature(selected.lowC + selected.widthC), units.temperatureUnit),
                            value: String(format: "%.1f", units.rate(selected.whPerKm)), unit: units.rateUnit,
                            detail: "\(selected.rides) \(selected.rides == 1 ? "ride" : "rides"), \(units.distance(selected.km))")
            } else if let model, model.perDegreeCold > 0 {
                let perDegree = units.rate(model.perDegreeCold) * (useMetric ? 1 : 5.0 / 9)
                ChartHeader(label: "Cold costs", value: String(format: "+%.2f", perDegree), unit: "\(units.rateUnit) per degree",
                            detail: "below \(useMetric ? "20°C" : "68°F"), from \(model.rides) rides")
            } else {
                ChartHeader(label: "By temperature", value: "\(bands.count)", unit: "bands",
                            detail: "air temperature at the start of each ride")
            }
            Chart {
                ForEach(bands) { band in
                    bar(band, units: units, floorRate: floorRate, dimmed: selected != nil && selected != band)
                }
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

    private func bar(_ band: TemperatureEfficiency.Band, units: Units, floorRate: Double, dimmed: Bool) -> some ChartContent {
        let gap = (units.temperature(band.lowC + band.widthC) - units.temperature(band.lowC)) * 0.08
        let low = units.temperature(band.lowC) + gap
        let high = units.temperature(band.lowC + band.widthC) - gap
        let rate = units.rate(band.whPerKm)
        return RectangleMark(xStart: .value(units.temperatureUnit, low), xEnd: .value(units.temperatureUnit, high),
                             yStart: .value(units.rateUnit, floorRate), yEnd: .value(units.rateUnit, rate))
            .foregroundStyle(color(band.midC).opacity(dimmed ? 0.3 : 1))
            .cornerRadius(2)
    }

    private func color(_ celsius: Double) -> Color {
        celsius < 10 ? .blue : celsius < 18 ? .teal : celsius < 25 ? .orange : .red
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

func formatEfficiency(_ whPerKm: Double, metric: Bool) -> String {
    metric ? String(format: "%.1f Wh/km", whPerKm) : String(format: "%.1f Wh/mi", whPerKm * 1.609344)
}
