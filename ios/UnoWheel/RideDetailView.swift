import Charts
import MapKit
import OnewheelKit
import SwiftUI

struct RideDetailView: View {
    @Environment(BoardConnection.self) private var connection
    @Environment(\.dismiss) private var dismiss
    @AppStorage("useMetric") private var useMetric = Locale.current.measurementSystem == .metric
    private var units: Units { Units(metric: useMetric) }
    let ride: Ride
    @State private var renaming = false
    @State private var draftTitle = ""

    /// The saved copy, so a rename or a place lookup shows up straight away.
    private var current: Ride { connection.rides.rides.first { $0.id == ride.id } ?? ride }

    var body: some View {
        ScrollView {
            Text(current.startedAt.formatted(date: .complete, time: .shortened))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal)
            VStack(spacing: 12) {
                if ride.hasRoute {
                    RideMap(ride: ride)
                        .frame(height: 320)
                        .clipShape(.rect(cornerRadius: Card.radius))
                        .padding(.bottom, 8)
                } else {
                    Label("No map. The phone recorded no location for this ride; check location access.", systemImage: "location.slash")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                        .background(.fill.tertiary, in: .rect(cornerRadius: 16))
                }
                details
                if ride.points.count > 2 { RideCharts(ride: ride) }
            }
            .padding()
        }
        .navigationTitle(current.title())
        .navigationBarTitleDisplayMode(.inline)
        .alert("Rename ride", isPresented: $renaming) {
            TextField(current.title(), text: $draftTitle)
            Button("Save") { connection.rides.rename(current, to: draftTitle) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Leave blank to name it automatically.")
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Rename", systemImage: "pencil") {
                    draftTitle = current.customTitle ?? ""
                    renaming = true
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("Delete", systemImage: "trash", role: .destructive) {
                    connection.rides.delete(ride)
                    dismiss()
                }
            }
        }
    }

    /// Related numbers share a card; the odd ones out are tiles.
    @ViewBuilder private var details: some View {
        ReadingsCard(title: "Ride", readings: [
            ("Distance", units.distance(ride.distanceKm)),
            ("Moving", Units.duration(ride.movingTime)),
            ("Climbed", ride.elevationGainM.map(units.height)),
        ])
        ReadingsCard(title: "Speed", readings: [
            ("Average", units.speed(ride.averageMovingKPH)),
            ("Top", units.speed(ride.topSpeedKPH)),
            ("Pushback", ride.pushbackKPH.map(units.speed)),
        ])
        if ride.hasPower {
            ReadingsCard(title: "Battery", readings: [
                ("Used", ride.batteryUsed.map { "\($0)%" }),
                ("Drawn", String(format: "%.0f Wh", ride.energyWh)),
                ("Regen", String(format: "%.1f Wh", ride.regenWh)),
            ])
            StatGrid(stats: [
                ("Efficiency", ride.whPerKm.map(units.efficiency)),
                ("Peak power", ride.peakWatts.map { String(format: "%.0f W", $0) }),
            ])
        } else if let used = ride.batteryUsed {
            Stat("Battery used", "\(used)%")
        }
        if ride.maxMotorTempC != nil {
            ReadingsCard(title: "Highest temperature", readings: [
                ("Motor", ride.maxMotorTempC.map(units.temperatureLabel)),
                ("Controller", ride.maxControllerTempC.map(units.temperatureLabel)),
                ("Battery", ride.points.compactMap(\.batteryTempC).max().map(units.temperatureLabel)),
            ])
        }
        if let weather = ride.weather {
            ReadingsCard(title: "Weather", readings: [
                ("Air", units.temperatureLabel(Int(weather.temperatureC.rounded()))),
                ("Wind", units.speed(weather.windKPH)),
                weather.precipitationMM > 0.1
                    ? ("Rain", String(format: "%.1f mm", weather.precipitationMM))
                    : ("Humidity", weather.humidityPercent.map { String(format: "%.0f%%", $0) }),
            ])
        }
    }
}

enum RideChartKind: String, CaseIterable, Identifiable {
    case speed = "Speed", power = "Power", battery = "Battery", temperature = "Heat", pitch = "Nose"
    var id: String { rawValue }
}

/// What one chart kind draws for a ride: its lines, unit and resting header.
private struct RideChartSpec {
    struct Sample: Identifiable {
        let time: Date
        let value: Double
        var id: Date { time }
    }

    struct Series {
        let name: String
        let color: Color
        let samples: [Sample]
    }

    let unit: String
    let series: [Series]
    /// Power is drawn as bars either side of zero, green for regen.
    var bars = false
    var includesZero = false
    var decimals = 0
    let summary: (label: String, value: Double, detail: String?)

    init?(_ kind: RideChartKind, ride: Ride, units: Units) {
        func samples(_ value: (RidePoint) -> Double?) -> [Sample] {
            ride.points.compactMap { p in value(p).map { Sample(time: p.time, value: $0) } }
        }
        func line(_ name: String, _ color: Color, _ value: (RidePoint) -> Double?) -> Series {
            Series(name: name, color: color, samples: samples(value))
        }
        switch kind {
        case .speed:
            unit = units.speedUnit
            series = [line("Speed", .orange) { units.scale($0.speedKPH) }]
            includesZero = true
            summary = ("Top speed", units.scale(ride.topSpeedKPH), "Average \(units.speed(ride.averageMovingKPH))")
        case .power:
            guard ride.hasPower else { return nil }
            unit = "W"
            series = [line("Power", .orange, \.watts)]
            bars = true
            includesZero = true
            summary = ("Peak power", ride.peakWatts ?? 0, String(format: "%.0f Wh out, %.1f Wh back", ride.energyWh, ride.regenWh))
        case .battery:
            guard let used = ride.batteryUsed else { return nil }
            unit = "%"
            series = [line("Battery", .green) { $0.batteryPercent.map(Double.init) }]
            let values = series[0].samples.map(\.value)
            summary = ("Used", Double(used), String(format: "%.0f%% to %.0f%%", values.first ?? 0, values.last ?? 0))
        case .temperature:
            guard let motor = ride.maxMotorTempC else { return nil }
            unit = units.temperatureUnit
            series = [line("Motor", .red) { $0.motorTempC.map { units.temperature(Double($0)) } },
                      line("Controller", .purple) { $0.controllerTempC.map { units.temperature(Double($0)) } }]
            summary = ("Highest motor temp", units.temperature(Double(motor)),
                       ride.maxControllerTempC.map { "Controller \(units.temperatureLabel($0))" })
        case .pitch:
            guard let peak = ride.peakNoseUp else { return nil }
            unit = "°"
            series = [line("Nose", .purple, \.noseUp)]
            decimals = 1
            summary = ("Peak nose up", peak, ride.pushbackKPH.map { "Pushback from \(units.speed($0))" })
        }
    }

    func format(_ value: Double) -> String { String(format: "%.\(decimals)f", value) }
}

/// One chart at a time, picked from what this ride actually recorded.
private struct RideCharts: View {
    @AppStorage("useMetric") private var useMetric = Locale.current.measurementSystem == .metric
    let ride: Ride
    @State private var kind: RideChartKind = .speed

    var body: some View {
        let units = Units(metric: useMetric)
        let specs = RideChartKind.allCases.compactMap { kind in RideChartSpec(kind, ride: ride, units: units).map { (kind, $0) } }
        VStack(alignment: .leading, spacing: 12) {
            if specs.count > 1 {
                Picker("Chart", selection: $kind) {
                    ForEach(specs, id: \.0) { Text($0.0.rawValue).tag($0.0) }
                }
                .pickerStyle(.segmented)
            }
            if let (shown, spec) = specs.first(where: { $0.0 == kind }) ?? specs.first {
                RideChartPlot(spec: spec).id(shown)
            }
        }
        .card()
    }
}

/// The chart and its header; scrubbing redraws only this, not the specs.
private struct RideChartPlot: View {
    let spec: RideChartSpec
    @State private var scrubbed: Date?

    var body: some View {
        let selection = scrubbed.map { time in
            spec.series.map { s in nearest(s.samples, to: time.timeIntervalSinceReferenceDate) { $0.time.timeIntervalSinceReferenceDate } }
        }
        VStack(alignment: .leading, spacing: 12) {
            header(spec, selection: selection)
            chart(spec, selection: selection)
                .chartXSelection(value: $scrubbed)
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                        AxisGridLine()
                        AxisValueLabel(format: .dateTime.hour().minute())
                    }
                }
                .chartYAxisLabel(spec.unit)
                .frame(height: 160)
        }
        .sensoryFeedback(.selection, trigger: selection?.first??.time)
    }

    private func header(_ spec: RideChartSpec, selection: [RideChartSpec.Sample?]?) -> some View {
        guard let selection, let first = selection.first ?? nil else {
            return ChartHeader(label: spec.summary.label, value: spec.format(spec.summary.value), unit: spec.unit, detail: spec.summary.detail)
        }
        let others = zip(spec.series, selection).dropFirst().compactMap { series, sample in
            sample.map { "\(series.name) \(spec.format($0.value))\(spec.unit)" }
        }
        return ChartHeader(label: first.time.formatted(date: .omitted, time: .standard), value: spec.format(first.value), unit: spec.unit,
                           detail: others.isEmpty ? nil : ([spec.series[0].name] + others).joined(separator: ", "))
    }

    private func chart(_ spec: RideChartSpec, selection: [RideChartSpec.Sample?]?) -> some View {
        Chart {
            ForEach(spec.series, id: \.name) { series in
                ForEach(series.samples) { sample in
                    if spec.bars {
                        BarMark(x: .value("Time", sample.time), y: .value(spec.unit, sample.value), width: .fixed(1.5))
                            .foregroundStyle(sample.value < 0 ? Color.green : Color.orange)
                    } else {
                        if spec.series.count == 1 {
                            AreaMark(x: .value("Time", sample.time), y: .value(spec.unit, sample.value))
                                .foregroundStyle(.linearGradient(colors: [series.color.opacity(0.3), series.color.opacity(0.02)], startPoint: .top, endPoint: .bottom))
                                .interpolationMethod(.monotone)
                        }
                        LineMark(x: .value("Time", sample.time), y: .value(spec.unit, sample.value), series: .value("Series", series.name))
                            .foregroundStyle(series.color)
                            .interpolationMethod(.monotone)
                    }
                }
            }
            if let scrubbed, let selection {
                RuleMark(x: .value("Time", scrubbed)).foregroundStyle(Color.gray.opacity(0.6))
                if !spec.bars {
                    ForEach(Array(zip(spec.series, selection).enumerated()), id: \.offset) { _, pair in
                        if let sample = pair.1 {
                            PointMark(x: .value("Time", sample.time), y: .value(spec.unit, sample.value))
                                .foregroundStyle(pair.0.color)
                                .symbolSize(70)
                        }
                    }
                }
            }
        }
        .chartYScale(domain: .automatic(includesZero: spec.includesZero))
    }
}

/// Speed colours for the ride map, slow to fast.
let speedColors: [Color] = [
    Color(red: 0.20, green: 0.78, blue: 0.45),
    Color(red: 0.62, green: 0.85, blue: 0.25),
    Color(red: 0.98, green: 0.80, blue: 0.20),
    Color(red: 0.98, green: 0.52, blue: 0.16),
    Color(red: 0.93, green: 0.23, blue: 0.23),
]

/// The route on a map: a dark outline under a smoothed line coloured from
/// green (slow) to red (near top speed).
private struct RideMap: View {
    let ride: Ride

    var body: some View {
        let smooth = ride.smoothed()
        let segments = smooth.speedSegments(bands: speedColors.count)
        let all = smooth.points.compactMap(\.coordinate)
        Map(initialPosition: .automatic, interactionModes: [.pan, .zoom]) {
            MapPolyline(coordinates: all)
                .stroke(.black.opacity(0.55), style: StrokeStyle(lineWidth: 9, lineCap: .round, lineJoin: .round))
            ForEach(Array(segments.enumerated()), id: \.offset) { _, segment in
                MapPolyline(coordinates: segment.points.compactMap(\.coordinate))
                    .stroke(speedColors[segment.band], style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
            }
            if let start = all.first {
                Annotation("Start", coordinate: start) {
                    Circle().fill(.white).stroke(.black.opacity(0.6), lineWidth: 3).frame(width: 14, height: 14)
                }
            }
            if let end = all.last {
                Annotation("End", coordinate: end) {
                    Image(systemName: "flag.checkered")
                        .font(.caption.weight(.bold))
                        .padding(5)
                        .background(.black.opacity(0.75), in: .circle)
                        .foregroundStyle(.white)
                }
            }
        }
        .mapStyle(.standard(elevation: .realistic, emphasis: .muted, pointsOfInterest: .excludingAll))
        .overlay(alignment: .bottomTrailing) { SpeedLegend().padding(10) }
        .overlay(alignment: .topLeading) {
            if let warning = ride.routeQuality.warning {
                Label(warning, systemImage: "location.slash")
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 8).padding(.vertical, 5)
                    .background(.ultraThinMaterial, in: .capsule)
                    .padding(10)
            }
        }
    }
}

extension RouteQuality {
    var warning: String? {
        switch self {
        case .good: nil
        case .droppedOut: "GPS dropped out"
        case .lowSignal: "Low GPS signal"
        }
    }
}

private struct SpeedLegend: View {
    var body: some View {
        HStack(spacing: 6) {
            Text("slow")
            LinearGradient(colors: speedColors, startPoint: .leading, endPoint: .trailing)
                .frame(width: 60, height: 6)
                .clipShape(.capsule)
            Text("fast")
        }
        .font(.caption2.weight(.semibold))
        .padding(.horizontal, 8).padding(.vertical, 5)
        .background(.ultraThinMaterial, in: .capsule)
    }
}

extension RidePoint {
    var coordinate: CLLocationCoordinate2D? {
        guard let latitude, let longitude else { return nil }
        return CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}
