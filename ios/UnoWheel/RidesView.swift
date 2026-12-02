import Charts
import MapKit
import OnewheelKit
import SwiftUI

struct RidesView: View {
    @Environment(BoardConnection.self) private var connection
    @AppStorage("useMetric") private var useMetric = Locale.current.measurementSystem == .metric
    private var units: Units { Units(metric: useMetric) }

    @State private var confirmingDiscard = false
    /// Set from the `-openRide <id prefix>` launch argument in debug builds, for screenshots.
    @State private var openedRide: UUID?
    /// Set from the `-open-stats` launch argument in debug builds, for screenshots.
    @State private var openedStats = CommandLine.arguments.contains("-open-stats")

    private var rides: [Ride] { connection.rides.rides(for: connection.boardName) }
    /// Room above the empty-state message, so it sits near the middle rather than under the title.
    private static let emptyInset: CGFloat = 60

    var body: some View {
        let sections = RideSection.sections(rides)
        // A recent day's rides show here; a month is too many, so it opens on its own screen like the rest.
        let inline = sections.first.flatMap { $0.period.showsDates ? nil : $0 }
        ScrollView {
            VStack(spacing: 12) {
                if connection.isRecording { recordingCard }
                if rides.contains(where: \.hasRoute) { HeatmapCard(rides: rides) }
                if !rides.isEmpty { WeekCard(rides: rides, units: units) }
                if rides.isEmpty, connection.rides.isLoaded, !connection.isRecording {
                    ContentUnavailableView("No rides yet", systemImage: "map",
                                           description: Text("Rides record on their own once the board moves."))
                        .padding(.top, Self.emptyInset)
                }
                if let inline {
                    VStack(spacing: 0) {
                        RideDayHeader(section: inline, units: units).padding(16)
                        Divider().padding(.leading, 16)
                        RideRows(rides: inline.rides, units: units, showsDates: false)
                    }
                    .card(padding: 0)
                }
                ForEach(sections.dropFirst(inline == nil ? 0 : 1)) { section in
                    NavigationLink {
                        RideDayView(period: section.period, title: section.title)
                    } label: {
                        HStack {
                            RideDayHeader(section: section, units: units)
                            Chevron()
                        }
                        .card()
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding()
        }
        .navigationTitle("Rides")
        #if DEBUG
        .navigationDestination(item: $openedRide) { id in
            if let ride = rides.first(where: { $0.id == id }) { RideDetailView(ride: ride) }
        }
        .navigationDestination(isPresented: $openedStats) { RideStatsView(rides: rides) }
        .task {
            // Launch arguments of the form `-key value` land in UserDefaults.
            guard let prefix = UserDefaults.standard.string(forKey: "openRide") else { return }
            await connection.rides.waitUntilLoaded()
            openedRide = rides.first { $0.id.uuidString.hasPrefix(prefix) }?.id
        }
        #endif
        .confirmationDialog("Discard this ride?", isPresented: $confirmingDiscard, titleVisibility: .visible) {
            Button("Discard", role: .destructive) { connection.endRide(save: false) }
        }
    }

    private var recordingCard: some View {
        HStack {
            Label {
                Text("Recording").font(.headline)
            } icon: {
                Image(systemName: "record.circle").foregroundStyle(.red).symbolEffect(.pulse, options: .repeating)
            }
            Spacer()
            Menu {
                Button("Discard ride", systemImage: "trash", role: .destructive) { confirmingDiscard = true }
            } label: {
                Image(systemName: "ellipsis").frame(width: 32, height: 32)
            }
            Button("End") { connection.endRide(save: true) }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .tint(.red)
        }
        .card()
    }
}

/// The last seven days as bars, with the week's totals; opens Stats.
private struct WeekCard: View {
    let rides: [Ride]
    let units: Units

    static let figureSize: CGFloat = 40
    static let chartHeight: CGFloat = 70

    var body: some View {
        let days = RidePeriod.periods(rides, by: .day, count: 7)
        let week = RideTotals(rides: days.isEmpty ? [] : rides.filter { $0.startedAt >= days[0].start })
        NavigationLink {
            RideStatsView(rides: rides)
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("This week").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Text("Stats").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Chevron()
                }
                HStack(alignment: .bottom, spacing: 16) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(String(format: "%.1f", units.scale(week.km)))
                            .font(.system(size: Self.figureSize, weight: .semibold, design: .rounded).monospacedDigit())
                        Text("\(units.distanceUnit) · \(Units.rides(week.rides))")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    .fixedSize()
                    Chart(days) { day in
                        BarMark(x: .value("Day", day.start, unit: .day), y: .value("Distance", units.scale(day.km)))
                            .foregroundStyle(Calendar.current.isDateInToday(day.start) ? Color.orange : Color.orange.opacity(0.45))
                            .cornerRadius(3)
                    }
                    .chartYAxis(.hidden)
                    .chartXAxis {
                        AxisMarks(values: .stride(by: .day)) { _ in
                            AxisValueLabel(format: .dateTime.weekday(.narrow), centered: true)
                        }
                    }
                    .frame(height: Self.chartHeight)
                }
            }
            .card()
        }
        .buttonStyle(.plain)
    }
}

/// The heatmap of some rides as a card; tap for the full map.
private struct HeatmapCard: View {
    let rides: [Ride]
    var height: CGFloat = 180

    var body: some View {
        NavigationLink {
            HeatmapView(rides: rides)
        } label: {
            HeatmapMap(rides: rides, interactive: false)
                .frame(height: height)
                .clipShape(.rect(cornerRadius: Card.radius))
                .overlay(alignment: .bottomLeading) {
                    Label("Heatmap", systemImage: "flame.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(.ultraThinMaterial, in: .capsule)
                        .padding(10)
                }
                // The preview map ignores touches, so the card itself has to catch them.
                .contentShape(.rect(cornerRadius: Card.radius))
        }
        .buttonStyle(.plain)
    }
}

/// A day or month's title with its ride count and distance.
private struct RideDayHeader: View {
    let section: RideSection
    let units: Units

    var body: some View {
        HStack {
            Text(section.title).font(.headline)
            Spacer()
            Text("\(Units.rides(section.rides.count)) · \(units.distance(section.totals.km))")
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .contentShape(.rect)
    }
}

/// Rides one under another, each opening its ride. Long-press to delete.
private struct RideRows: View {
    @Environment(BoardConnection.self) private var connection
    let rides: [Ride]
    let units: Units
    let showsDates: Bool
    @State private var deleting: Ride?

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(rides.enumerated()), id: \.element.id) { index, ride in
                if index > 0 { Divider().padding(.leading, 16) }
                NavigationLink {
                    RideDetailView(ride: ride)
                } label: {
                    HStack(spacing: 12) {
                        RideRow(ride: ride, units: units, showsDate: showsDates)
                        Chevron()
                    }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button("Delete ride", systemImage: "trash", role: .destructive) { deleting = ride }
                }
            }
        }
        .confirmationDialog("Delete this ride?", isPresented: Binding { deleting != nil } set: { if !$0 { deleting = nil } },
                            titleVisibility: .visible, presenting: deleting) { ride in
            Button("Delete", role: .destructive) { connection.rides.delete(ride) }
        }
    }
}

/// An older day or month on its own screen.
private struct RideDayView: View {
    @Environment(BoardConnection.self) private var connection
    @Environment(\.dismiss) private var dismiss
    @AppStorage("useMetric") private var useMetric = Locale.current.measurementSystem == .metric
    let period: RideSection.Period
    let title: String

    /// Worked out from the saved rides each time, so a rename or delete shows straight away.
    private var rides: [Ride] {
        RideSection.sections(connection.rides.rides(for: connection.boardName)).first { $0.period == period }?.rides ?? []
    }

    var body: some View {
        let units = Units(metric: useMetric)
        let rides = rides
        let totals = RideTotals(rides: rides)
        // A List, not cards: a month can hold dozens of rides, and rows here swipe to delete.
        List {
            Section {
                ForEach(rides) { ride in
                    NavigationLink {
                        RideDetailView(ride: ride)
                    } label: {
                        RideRow(ride: ride, units: units, showsDate: period.showsDates)
                    }
                }
                .onDelete { offsets in offsets.map { rides[$0] }.forEach(connection.rides.delete) }
            } header: {
                // In the header rather than a row, so the heatmap's link doesn't get a row's disclosure arrow.
                VStack(spacing: 12) {
                    if rides.contains(where: \.hasRoute) { HeatmapCard(rides: rides, height: 220) }
                    StatGrid(stats: [
                        ("Distance", units.distance(totals.km)),
                        ("Rides", "\(totals.rides)"),
                        ("Moving time", Units.duration(totals.movingTime)),
                        ("Top speed", totals.fastest.map { units.speed($0.topSpeedKPH) }),
                    ])
                }
                .textCase(nil)
                .foregroundStyle(.primary)
                .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 12, trailing: 0))
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: rides.isEmpty) { _, empty in if empty { dismiss() } }
    }
}

private struct RideRow: View {
    let ride: Ride
    let units: Units
    var showsDate = false

    private var when: String {
        showsDate
            ? ride.startedAt.formatted(.dateTime.month(.abbreviated).day().hour().minute())
            : ride.startedAt.formatted(date: .omitted, time: .shortened)
    }
    var body: some View {
        HStack(spacing: 12) {
            RouteThumbnail(ride: ride)
                .frame(width: 52, height: 52)
                .clipShape(.rect(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 3) {
                Text(ride.title())
                    .font(.headline)
                    .lineLimit(1)
                Text("\(when) · \(units.distance(ride.distanceKm)) · \(Units.duration(ride.duration))")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            Text(units.speed(ride.topSpeedKPH))
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundStyle(.orange)
        }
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
        .background(.fill.secondary)
        .overlay {
            if !ride.hasRoute {
                Image(systemName: "figure.skateboarding").foregroundStyle(.secondary)
            }
        }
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
    private var units: Units { Units(metric: useMetric) }
    let rides: [Ride]

    var body: some View {
        HeatmapMap(rides: rides)
            .ignoresSafeArea(edges: .bottom)
            .overlay(alignment: .bottom) {
                VStack(spacing: 10) {
                    FrequencyLegend()
                    HStack(spacing: 16) {
                        Label(Units.rides(rides.count), systemImage: "figure.skateboarding")
                        Label(units.distance(rides.reduce(0) { $0 + $1.distanceKm }),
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
}

extension RideSection.Period {
    /// Month sections span many days, so their rows need the date too.
    var showsDates: Bool {
        if case .month = self { true } else { false }
    }
}
