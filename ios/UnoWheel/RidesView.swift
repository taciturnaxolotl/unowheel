import Charts
import MapKit
import OnewheelKit
import SwiftUI

struct RidesView: View {
    @Environment(BoardConnection.self) private var connection
    @AppStorage("useMetric") private var useMetric = Locale.current.measurementSystem == .metric

    @State private var confirmingDiscard = false
    /// Set from the `-openRide <id prefix>` launch argument in debug builds, for screenshots.
    @State private var openedRide: UUID?
    /// Set from the `-open-stats` launch argument in debug builds, for screenshots.
    @State private var openedStats = CommandLine.arguments.contains("-open-stats")

    private var rides: [Ride] { connection.rides.rides(for: connection.boardName) }

    var body: some View {
        List {
            if connection.isRecording {
                Section {
                    Label("Recording", systemImage: "record.circle")
                        .foregroundStyle(.red)
                        .symbolEffect(.pulse, options: .repeating)
                    Button("End ride", systemImage: "stop.circle") { connection.endRide(save: true) }
                    Button("Discard ride", systemImage: "trash", role: .destructive) { confirmingDiscard = true }
                }
            }
            if rides.contains(where: \.hasRoute) {
                Section {
                    NavigationLink {
                        HeatmapView(rides: rides)
                    } label: {
                        HeatmapMap(rides: rides, interactive: false)
                            .frame(height: 150)
                            .clipShape(.rect(cornerRadius: 14))
                            .overlay(alignment: .bottomLeading) {
                                HStack(spacing: 4) {
                                    Image(systemName: "flame.fill").foregroundStyle(.orange)
                                    Text("Heatmap").foregroundStyle(.white)
                                }
                                    .font(.subheadline.weight(.semibold))
                                    .padding(.horizontal, 10).padding(.vertical, 5)
                                    .background(.ultraThinMaterial, in: .capsule)
                                    .padding(8)
                            }
                    }
                }
                .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
            }
            if !rides.isEmpty {
                Section {
                    NavigationLink {
                        RideStatsView(rides: rides)
                    } label: {
                        LabeledContent {
                            Text("\(formatDistance(rides.reduce(0) { $0 + $1.distanceKm }, metric: useMetric)) · \(rides.count) rides")
                                .monospacedDigit()
                        } label: {
                            Label("Stats", systemImage: "chart.bar.xaxis")
                        }
                    }
                }
            }
            if rides.isEmpty, !connection.isRecording {
                ContentUnavailableView("No rides yet", systemImage: "map",
                                       description: Text("Rides record on their own once the board moves."))
            }
            ForEach(RideSection.sections(rides)) { section in
                Section {
                    ForEach(section.rides) { ride in
                        NavigationLink {
                            RideDetailView(ride: ride)
                        } label: {
                            RideRow(ride: ride, useMetric: useMetric, showsDate: section.showsDates)
                        }
                    }
                    .onDelete { offsets in
                        for index in offsets { connection.rides.delete(section.rides[index]) }
                    }
                } header: {
                    HStack {
                        Text(section.title)
                        Spacer()
                        Text("\(section.rides.count) \(section.rides.count == 1 ? "ride" : "rides") · \(formatDistance(section.km, metric: useMetric))")
                            .monospacedDigit()
                    }
                }
            }
        }
        .navigationTitle("Rides")
        #if DEBUG
        .navigationDestination(item: $openedRide) { id in
            if let ride = rides.first(where: { $0.id == id }) { RideDetailView(ride: ride) }
        }
        .navigationDestination(isPresented: $openedStats) { RideStatsView(rides: rides) }
        .onAppear {
            // Launch arguments of the form `-key value` land in UserDefaults.
            guard let prefix = UserDefaults.standard.string(forKey: "openRide") else { return }
            openedRide = rides.first { $0.id.uuidString.hasPrefix(prefix) }?.id
        }
        #endif
        .confirmationDialog("Discard this ride?", isPresented: $confirmingDiscard, titleVisibility: .visible) {
            Button("Discard", role: .destructive) { connection.endRide(save: false) }
        }
    }
}

private struct RideRow: View {
    let ride: Ride
    let useMetric: Bool
    var showsDate = false

    private var when: String {
        showsDate
            ? ride.startedAt.formatted(.dateTime.month(.abbreviated).day().hour().minute())
            : ride.startedAt.formatted(date: .omitted, time: .shortened)
    }
    var body: some View {
        HStack(spacing: 12) {
            RouteThumbnail(ride: ride)
                .frame(width: 56, height: 56)
                .clipShape(.rect(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 3) {
                Text(ride.title())
                    .font(.headline)
                    .lineLimit(1)
                Text("\(when) · \(formatDistance(ride.distanceKm, metric: useMetric)) · \(formatDuration(ride.duration))")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            Text(formatSpeed(ride.topSpeedKPH, metric: useMetric))
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundStyle(.orange)
        }
        .padding(.vertical, 2)
    }
}

/// The route as a bare line, scaled to fit, in the map's projection so
/// it matches the ride's map.
private struct RouteThumbnail: View {
    let ride: Ride
    private let inset: CGFloat = 8
    private let minSpanMetres = 5.0

    var body: some View {
        Canvas { context, size in
            guard let track = HeatRaster.Track(ride: ride) else { return }
            let rect = track.rect
            let minSpan = minSpanMetres * MKMapPointsPerMeterAtLatitude(track.points[0].coordinate.latitude)
            let scale = (min(size.width, size.height) - inset * 2) / max(rect.width, rect.height, minSpan)
            let offsetX = (size.width - rect.width * scale) / 2
            let offsetY = (size.height - rect.height * scale) / 2
            var path = Path()
            path.addLines(track.points.map { CGPoint(x: offsetX + ($0.x - rect.minX) * scale, y: offsetY + ($0.y - rect.minY) * scale) })
            context.stroke(path, with: .color(.orange), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
        }
        .background(.fill.tertiary)
        .overlay {
            if !ride.hasRoute {
                Image(systemName: "figure.skateboarding").foregroundStyle(.secondary)
            }
        }
    }
}

struct RideDetailView: View {
    @Environment(BoardConnection.self) private var connection
    @Environment(\.dismiss) private var dismiss
    @AppStorage("useMetric") private var useMetric = Locale.current.measurementSystem == .metric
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
            VStack(spacing: 16) {
                if ride.hasRoute {
                    RideMap(ride: ride)
                        .frame(height: 320)
                        .clipShape(.rect(cornerRadius: 24))
                } else {
                    Label("No map. The phone recorded no location for this ride; check location access.", systemImage: "location.slash")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                        .background(.fill.tertiary, in: .rect(cornerRadius: 16))
                }
                stats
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

    private var stats: some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
            RideStat(title: "Distance", value: formatDistance(ride.distanceKm, metric: useMetric))
            RideStat(title: "Time", value: formatDuration(ride.duration))
            RideStat(title: "Top speed", value: formatSpeed(ride.topSpeedKPH, metric: useMetric))
            RideStat(title: "Average", value: formatSpeed(ride.averageMovingKPH, metric: useMetric))
            if let used = ride.batteryUsed {
                RideStat(title: "Battery used", value: "\(used)%")
            }
            RideStat(title: "Moving", value: formatDuration(ride.movingTime))
            if ride.hasPower {
                RideStat(title: "Energy", value: String(format: "%.0f Wh", ride.energyWh))
                RideStat(title: "Regen", value: String(format: "%.1f Wh", ride.regenWh))
                if let rate = ride.whPerKm {
                    RideStat(title: "Efficiency", value: formatEfficiency(rate, metric: useMetric))
                }
                if let peak = ride.peakWatts {
                    RideStat(title: "Peak power", value: String(format: "%.0f W", peak))
                }
            }
            if let pushback = ride.pushbackKPH {
                RideStat(title: "Pushback from", value: formatSpeed(pushback, metric: useMetric))
            }
            if let weather = ride.weather {
                RideStat(title: "Weather", value: formatWeather(weather, metric: useMetric))
            }
            if let gain = ride.elevationGainM {
                RideStat(title: "Climbed", value: useMetric ? String(format: "%.0f m", gain) : String(format: "%.0f ft", gain * 3.28084))
            }
            if let motor = ride.maxMotorTempC {
                RideStat(title: "Hottest motor", value: useMetric ? "\(motor) °C" : "\(Int((Double(motor) * 9 / 5 + 32).rounded())) °F")
            }
        }
    }
}

enum RideChartKind: String, CaseIterable, Identifiable {
    case speed = "Speed", power = "Power", battery = "Battery", temperature = "Heat", pitch = "Nose"
    var id: String { rawValue }
}

/// One chart at a time, picked from what this ride actually recorded.
private struct RideCharts: View {
    @AppStorage("useMetric") private var useMetric = Locale.current.measurementSystem == .metric
    let ride: Ride
    @State private var kind: RideChartKind = .speed
    @State private var scrubbed: Date?

    private struct Sample: Identifiable {
        let time: Date
        let value: Double
        var id: Date { time }
    }

    private struct Series {
        let name: String
        let color: Color
        let samples: [Sample]

        func nearest(to time: Date) -> Sample? {
            samples.min { abs($0.time.timeIntervalSince(time)) < abs($1.time.timeIntervalSince(time)) }
        }
    }

    private var available: [RideChartKind] {
        RideChartKind.allCases.filter { kind in
            switch kind {
            case .speed: true
            case .power: ride.hasPower
            case .battery: ride.points.contains { $0.batteryPercent != nil }
            case .temperature: ride.maxMotorTempC != nil
            case .pitch: ride.peakNoseUp != nil
            }
        }
    }

    private var unit: String {
        switch kind {
        case .speed: useMetric ? "km/h" : "mph"
        case .power: "W"
        case .battery: "%"
        case .temperature: useMetric ? "°C" : "°F"
        case .pitch: "°"
        }
    }

    private var series: [Series] {
        let points = ride.points
        func samples(_ value: (RidePoint) -> Double?) -> [Sample] {
            points.compactMap { p in value(p).map { Sample(time: p.time, value: $0) } }
        }
        let temperature: (Int) -> Double = { useMetric ? Double($0) : Double($0) * 9 / 5 + 32 }
        switch kind {
        case .speed: return [Series(name: "Speed", color: .orange, samples: samples { $0.speedKPH * (useMetric ? 1 : 0.621371) })]
        case .power: return [Series(name: "Power", color: .orange, samples: samples(\.watts))]
        case .battery: return [Series(name: "Battery", color: .green, samples: samples { $0.batteryPercent.map(Double.init) })]
        case .pitch: return [Series(name: "Nose", color: .purple, samples: samples(\.noseUp))]
        case .temperature:
            return [Series(name: "Motor", color: .red, samples: samples { $0.motorTempC.map(temperature) }),
                    Series(name: "Controller", color: .purple, samples: samples { $0.controllerTempC.map(temperature) })]
        }
    }

    var body: some View {
        let series = series
        let selection = scrubbed.map { time in series.map { $0.nearest(to: time) } }
        VStack(alignment: .leading, spacing: 12) {
            if available.count > 1 {
                Picker("Chart", selection: $kind) {
                    ForEach(available) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
            }
            header(series: series, selection: selection)
            chart(series: series, selection: selection)
                .chartXSelection(value: $scrubbed)
                .chartXAxis { timeAxis }
                .chartYAxisLabel(unit)
                .frame(height: 160)
        }
        .padding(16)
        .background(.fill.tertiary, in: .rect(cornerRadius: 20))
        .sensoryFeedback(.selection, trigger: selection?.first??.time)
        .onChange(of: kind) { scrubbed = nil }
    }

    @ViewBuilder private func header(series: [Series], selection: [Sample?]?) -> some View {
        if let selection, let first = selection.first ?? nil {
            let others = zip(series, selection).dropFirst().compactMap { s, sample in
                sample.map { String(format: "%@ %.0f%@", s.name, $0.value, unit) }
            }
            ChartHeader(label: first.time.formatted(date: .omitted, time: .standard),
                        value: String(format: kind == .pitch ? "%.1f" : "%.0f", first.value), unit: unit,
                        detail: others.isEmpty ? nil : "\(series[0].name), \(others.joined(separator: ", "))")
        } else {
            let values = series.first?.samples.map(\.value) ?? []
            switch kind {
            case .speed:
                ChartHeader(label: "Top speed", value: String(format: "%.0f", values.max() ?? 0), unit: unit,
                            detail: "Average \(formatSpeed(ride.averageMovingKPH, metric: useMetric))")
            case .power:
                ChartHeader(label: "Peak power", value: String(format: "%.0f", ride.peakWatts ?? 0), unit: unit,
                            detail: String(format: "%.0f Wh out, %.1f Wh back", ride.energyWh, ride.regenWh))
            case .battery:
                ChartHeader(label: "Used", value: "\(ride.batteryUsed ?? 0)", unit: unit,
                            detail: String(format: "%.0f%% to %.0f%%", values.first ?? 0, values.last ?? 0))
            case .temperature:
                ChartHeader(label: "Hottest motor", value: String(format: "%.0f", values.max() ?? 0), unit: unit,
                            detail: (series.last?.samples.map(\.value).max()).map { String(format: "Controller %.0f%@", $0, unit) })
            case .pitch:
                ChartHeader(label: "Peak nose up", value: String(format: "%.1f", values.max() ?? 0), unit: unit,
                            detail: ride.pushbackKPH.map { "Pushback from \(formatSpeed($0, metric: useMetric))" })
            }
        }
    }

    private func chart(series: [Series], selection: [Sample?]?) -> some View {
        Chart {
            ForEach(series, id: \.name) { s in
                ForEach(s.samples) { sample in
                    if kind == .power {
                        // Above zero is drawing power, below is regen.
                        BarMark(x: .value("Time", sample.time), y: .value(unit, sample.value), width: .fixed(1.5))
                            .foregroundStyle(sample.value < 0 ? Color.green : Color.orange)
                    } else {
                        if series.count == 1 {
                            AreaMark(x: .value("Time", sample.time), y: .value(unit, sample.value))
                                .foregroundStyle(.linearGradient(colors: [s.color.opacity(0.3), s.color.opacity(0.02)], startPoint: .top, endPoint: .bottom))
                                .interpolationMethod(.monotone)
                        }
                        LineMark(x: .value("Time", sample.time), y: .value(unit, sample.value), series: .value("Series", s.name))
                            .foregroundStyle(s.color)
                            .interpolationMethod(.monotone)
                    }
                }
            }
            if let scrubbed, let selection {
                RuleMark(x: .value("Time", scrubbed))
                    .foregroundStyle(Color.gray.opacity(0.6))
                ForEach(Array(zip(series, selection).enumerated()), id: \.offset) { _, pair in
                    if let sample = pair.1, kind != .power {
                        PointMark(x: .value("Time", sample.time), y: .value(unit, sample.value))
                            .foregroundStyle(pair.0.color)
                            .symbolSize(70)
                    }
                }
            }
        }
        .chartYScale(domain: .automatic(includesZero: kind == .speed || kind == .power))
    }

    private var timeAxis: some AxisContent {
        AxisMarks(values: .automatic(desiredCount: 4)) { _ in
            AxisGridLine()
            AxisValueLabel(format: .dateTime.hour().minute())
        }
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

/// Every ride on one map. The more rides along a path, the hotter it glows.
struct HeatmapMap: View {
    let rides: [Ride]
    var interactive = true

    @State private var overlay: HeatmapOverlay?

    var body: some View {
        HeatmapMapView(overlay: overlay, interactive: interactive)
            .allowsHitTesting(interactive)
            .task(id: rides.map(\.id)) {
                let rides = rides
                overlay = await Task.detached(priority: .userInitiated) { HeatmapOverlay(rides: rides) }.value
            }
    }
}

struct HeatmapView: View {
    @AppStorage("useMetric") private var useMetric = Locale.current.measurementSystem == .metric
    let rides: [Ride]

    var body: some View {
        HeatmapMap(rides: rides)
            .ignoresSafeArea(edges: .bottom)
            .overlay(alignment: .bottom) {
                VStack(spacing: 10) {
                    FrequencyLegend()
                    HStack(spacing: 16) {
                        Label("\(rides.count) rides", systemImage: "figure.skateboarding")
                        Label(formatDistance(rides.reduce(0) { $0 + $1.distanceKm }, metric: useMetric),
                              systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                    }
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(.ultraThinMaterial, in: .capsule)
                }
                .padding(.bottom, 24)
            }
            .navigationTitle("Heatmap")
            .navigationBarTitleDisplayMode(.inline)
    }
}

private struct FrequencyLegend: View {
    var body: some View {
        HStack(spacing: 6) {
            Text("1 ride")
            LinearGradient(stops: HeatRaster.ramp.dropFirst().map {
                Gradient.Stop(color: Color(red: $0.red, green: $0.green, blue: $0.blue), location: $0.t)
            }, startPoint: .leading, endPoint: .trailing)
                .frame(width: 60, height: 6)
                .clipShape(.capsule)
            Text("most")
        }
        .font(.caption2.weight(.semibold))
        .padding(.horizontal, 8).padding(.vertical, 5)
        .background(.ultraThinMaterial, in: .capsule)
    }
}

struct RideStat: View {
    let title: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value).font(.title3.weight(.semibold).monospacedDigit())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(.fill.tertiary, in: .rect(cornerRadius: 16))
    }
}

extension RideSection {
    var title: String {
        switch period {
        case .today: "Today"
        case .yesterday: "Yesterday"
        case .day(let day): day.formatted(.dateTime.weekday(.wide))
        case .month(let month):
            Calendar.current.isDate(month, equalTo: .now, toGranularity: .year)
                ? month.formatted(.dateTime.month(.wide))
                : month.formatted(.dateTime.month(.wide).year())
        }
    }

    /// Month sections span many days, so their rows need the date too.
    var showsDates: Bool {
        if case .month = period { true } else { false }
    }
}

extension RidePoint {
    var coordinate: CLLocationCoordinate2D? {
        guard let latitude, let longitude else { return nil }
        return CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

func formatDistance(_ km: Double, metric: Bool) -> String {
    let value = metric ? km : km * 0.621371
    return String(format: value < 10 ? "%.2f %@" : "%.1f %@", value, metric ? "km" : "mi")
}

func formatSpeed(_ kph: Double, metric: Bool) -> String {
    String(format: "%.0f %@", metric ? kph : kph * 0.621371, metric ? "km/h" : "mph")
}

func formatWeather(_ weather: Weather, metric: Bool) -> String {
    let temperature = metric ? String(format: "%.0f°C", weather.temperatureC) : String(format: "%.0f°F", weather.temperatureC * 9 / 5 + 32)
    let wind = metric ? String(format: "%.0f km/h", weather.windKPH) : String(format: "%.0f mph", weather.windKPH * 0.621371)
    return weather.precipitationMM > 0.1 ? "\(temperature), wet" : "\(temperature), wind \(wind)"
}

func formatDuration(_ seconds: TimeInterval) -> String {
    let minutes = Int(seconds / 60)
    return minutes < 60 ? "\(minutes)m" : "\(minutes / 60)h \(minutes % 60)m"
}
