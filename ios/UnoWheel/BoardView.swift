import OnewheelKit
import Charts
import SwiftUI

struct BoardView: View {
    @Environment(BoardConnection.self) private var connection
    @AppStorage("useMetric") private var useMetric = Locale.current.measurementSystem == .metric
    @State private var showingLog = false
    @State private var renaming = false
    @State private var draftName = ""
    @State private var addingBoard = false
    @State private var showingCurfew = false
    @State private var showingRides = CommandLine.arguments.contains("-open-rides")
    /// A tapped ride mode, shown at once while the board catches up.
    @State private var pendingMode: UInt16?
    @State private var modeRefused = 0
    /// The lights as just tapped, shown at once while the board catches up.
    @State private var pendingLights: Bool?
    @State private var lightsRefused = 0

    private var t: Telemetry { connection.shown }

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                if !connection.hasData {
                    ContentUnavailableView("Turn on your board", systemImage: "dot.radiowaves.left.and.right",
                                           description: Text("UnoWheel connects on its own when it's nearby."))
                        .symbolEffect(.variableColor.iterative, options: .repeating)
                        .padding(.top, 60)
                }
                if connection.hasData {
                    if connection.isLive, let error = t.status?.error { errorBanner(error) }
                    if connection.isLive, let faults = t.status?.faults, !faults.isEmpty { faultBanner(faults) }
                    if let curfew = connection.curfew.status { curfewBanner(curfew) }
                    if connection.isLive, t.isCharging { chargingCard } else { speedAndBattery }
                    if connection.isLive {
                        controls
                        statsGrid
                    } else {
                        restingGrid
                    }
                    if t.reportsCellVoltages { cells }
                    if !t.battery.isEmpty { batteryCard }
                }
            }
            .padding()
        }
        .navigationTitle(connection.displayName ?? "Board")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) { boardPicker }
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    showingRides = true
                } label: {
                    Image(systemName: connection.isRecording ? "record.circle" : "map")
                        .foregroundStyle(connection.isRecording ? .red : .primary)
                        .symbolEffect(.pulse, options: .repeating, isActive: connection.isRecording)
                }
                .accessibilityLabel("Rides")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Rename board", systemImage: "pencil") {
                        draftName = connection.nickname ?? ""
                        renaming = true
                    }
                    Section {
                        Picker(selection: $useMetric) {
                            Label("Miles", systemImage: "road.lanes").tag(false)
                            Label("Kilometres", systemImage: "ruler").tag(true)
                        } label: {
                            Label("Units", systemImage: "ruler")
                        }
                        .pickerStyle(.menu)
                    }
                    Button("Connection log", systemImage: "text.alignleft") { showingLog = true }
                    Button("Curfew", systemImage: "moon.zzz") { showingCurfew = true }
                    Button("Forget unlock code", systemImage: "key.slash", role: .destructive) {
                        connection.forgetResponse()
                    }
                    if let name = connection.boardName {
                        Button("Forget board", systemImage: "trash", role: .destructive) {
                            connection.forget(name)
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .sheet(isPresented: .constant(connection.phase == .needsResponse)) {
            UnlockView()
                .interactiveDismissDisabled()
        }
        .sheet(isPresented: $showingLog) {
            LogView()
        }
        .sheet(isPresented: $showingCurfew) {
            CurfewView()
        }
        .navigationDestination(isPresented: $showingRides) { RidesView() }
        .sheet(isPresented: $addingBoard) {
            NavigationStack {
                ScannerView(onPick: { addingBoard = false })
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { addingBoard = false } }
                    }
            }
        }
        .alert("Rename board", isPresented: $renaming) {
            TextField(connection.boardName ?? "Name", text: $draftName)
            Button("Save") { connection.rename(to: draftName) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Leave blank for the serial number.")
        }
    }

    /// The title doubles as a board switcher.
    private var boardPicker: some View {
        Menu {
            ForEach(connection.knownBoards, id: \.self) { name in
                Button {
                    connection.switchTo(name)
                } label: {
                    if name == connection.boardName?.lowercased() {
                        Label(KnownBoards.displayName(for: name), systemImage: "checkmark")
                    } else {
                        Text(KnownBoards.displayName(for: name))
                    }
                }
            }
            Divider()
            Button("Add board", systemImage: "plus") { addingBoard = true }
        } label: {
            VStack(spacing: 0) {
                HStack(spacing: 4) {
                    Text(connection.displayName ?? "Board").font(.headline)
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.secondary)
                }
                .foregroundStyle(.primary)
                TimelineView(.everyMinute) { _ in
                    Text(connectionSubtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .contentTransition(.opacity)
                }
            }
        }
    }

    /// Under the board's name, the way Messages shows whether someone is active.
    private var connectionSubtitle: String {
        switch connection.phase {
        case .unlocked: "\(t.model.displayName) · Connected"
        case .bluetoothOff: "Bluetooth is off"
        case .connecting: "Connecting…"
        case .handshaking: "Unlocking…"
        case .fetchingCode: "Getting the unlock code…"
        case .needsResponse: "Locked"
        default:
            connection.lastSeenAt.map { "Last seen \($0.formatted(.relative(presentation: .named, unitsStyle: .abbreviated)))" }
                ?? "Not connected"
        }
    }

    private var speedAndBattery: some View {
        VStack(spacing: 16) {
            HStack(alignment: .center) {
                if connection.isLive {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(speedText)
                            .font(.system(size: 72, weight: .semibold, design: .rounded).monospacedDigit())
                            .contentTransition(.numericText())
                        Text(useMetric ? "km/h" : "mph")
                            .font(.headline)
                            .foregroundStyle(.secondary)
                    }
                } else if let km = connection.rangeKm {
                    // Offline there's no speed; range is what you want to know.
                    VStack(alignment: .leading, spacing: 0) {
                        Text(units.shortDistance(km).split(separator: " ").first.map(String.init) ?? "–")
                            .font(.system(size: 64, weight: .semibold, design: .rounded).monospacedDigit())
                        Text("\(units.distanceUnit) left")
                            .font(.headline)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                BatteryRing(percent: t.batteryPercent ?? 0, tint: batteryTint)
                    .frame(width: 112, height: 112)
            }
            if connection.isLive, let km = connection.rangeKm {
                Divider()
                HStack(alignment: .firstTextBaseline) {
                    Label {
                        Text("\(units.shortDistance(km)) left")
                            .font(.headline.monospacedDigit())
                            .contentTransition(.numericText())
                    } icon: {
                        Image(systemName: "point.topleft.down.to.point.bottomright.curvepath")
                            .foregroundStyle(.tint)
                    }
                    Spacer()
                }
            }
        }
        .padding(20)
        .background(.fill.tertiary, in: .rect(cornerRadius: 24))
    }

    private var chargingCard: some View {
        let session = connection.chargeSession
        return VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 4) {
                    Label("Charging", systemImage: "bolt.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.green)
                        .symbolEffect(.pulse, options: .repeating)
                    chargeEstimate(connection.chargePhase)
                }
                Spacer()
                BatteryRing(percent: t.batteryPercent ?? 0, tint: .green)
                    .frame(width: 112, height: 112)
            }
            if let session, session.samples.count > 1 {
                ChargeChart(session: session)
                    .frame(height: 110)
            }
            HStack {
                if let watts = t.chargingWatts {
                    Label(String(format: "%.0f W", watts), systemImage: "bolt.horizontal")
                }
            }
            .font(.caption.monospacedDigit())
        }
        .padding(20)
        .background(.fill.tertiary, in: .rect(cornerRadius: 24))
    }

    @ViewBuilder private func chargeEstimate(_ phase: ChargePhase) -> some View {
        switch phase {
        case .full:
            countdown("Full", detail: "The charger has finished topping off.")
        case let .toppingOff(fullAt?):
            countdown(Units.duration(fullAt.timeIntervalSinceNow, rounding: .up), detail: "topping off, full about \(Self.clock(fullAt))")
        case .toppingOff:
            countdown("Topping off", detail: nil)
        case let .bulk(ninetyAt?, fullAt):
            countdown(Units.duration(ninetyAt.timeIntervalSinceNow, rounding: .up),
                      detail: "to 90% at \(Self.clock(ninetyAt))" + (fullAt.map { ", full about \(Self.clock($0))" } ?? ""))
        case .bulk:
            Text("Charging").font(.title2.weight(.semibold)).foregroundStyle(.secondary)
        }
    }

    private func countdown(_ value: String, detail: String?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value)
                .font(.system(size: 44, weight: .semibold, design: .rounded).monospacedDigit())
                .contentTransition(.numericText())
            if let detail {
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }

    private static func clock(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }

    private func errorBanner(_ error: BoardErrorCode) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.title3)
            VStack(alignment: .leading, spacing: 2) {
                Text(error.title).font(.headline)
                Text(error.advice).font(.subheadline)
                Text("Error \(error.code)").font(.caption).opacity(0.7)
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(.orange)
        .padding(16)
        .background(.orange.opacity(0.15), in: .rect(cornerRadius: 20))
        .transition(.move(edge: .top).combined(with: .opacity))
        .sensoryFeedback(.warning, trigger: error.code)
    }

    private func curfewBanner(_ curfew: Curfew.Status) -> some View {
        let urgent = curfew.warning != nil
        return HStack(spacing: 12) {
            Image(systemName: urgent ? "exclamationmark.triangle.fill" : "moon.zzz")
                .font(.title3)
            VStack(alignment: .leading, spacing: 2) {
                Text(curfew.headline).font(.subheadline.weight(.semibold))
                Text(curfew.detail).font(.caption).opacity(0.8)
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(urgent ? .orange : .secondary)
        .padding(14)
        .background(urgent ? AnyShapeStyle(.orange.opacity(0.15)) : AnyShapeStyle(.fill.quaternary), in: .rect(cornerRadius: 18))
        .sensoryFeedback(.warning, trigger: urgent)
    }

    private func faultBanner(_ faults: [String]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label("Fault", systemImage: "exclamationmark.triangle.fill")
                .font(.headline)
            ForEach(faults, id: \.self) { Text($0).font(.subheadline) }
        }
        .foregroundStyle(.orange)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(.orange.opacity(0.15), in: .rect(cornerRadius: 20))
    }

    private var batteryCard: some View {
        let b = t.battery
        return VStack(alignment: .leading, spacing: 12) {
            Text("Battery").font(.caption).foregroundStyle(.secondary)
            HStack(alignment: .top, spacing: 24) {
                if let health = b.healthPercent {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(health)%").font(.title2.weight(.semibold).monospacedDigit())
                        Text("Health").font(.caption2).foregroundStyle(.secondary)
                        Gauge(value: Double(health), in: 0...100) { EmptyView() }
                            .gaugeStyle(.linearCapacity)
                            .tint(health > 80 ? .green : health > 60 ? .orange : .red)
                            .padding(.top, 2)
                    }
                }
                if let cycles = b.cycles {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(cycles)").font(.title2.weight(.semibold).monospacedDigit())
                        Text(cycles == 1 ? "Charge cycle" : "Charge cycles").font(.caption2).foregroundStyle(.secondary)
                    }
                    .fixedSize()
                }
            }
            Divider()
            VStack(spacing: 6) {
                if let cells = b.cellType { LabeledContent("Cells", value: cells) }
                if let id = b.batteryID {
                    LabeledContent("Battery ID") {
                        Text(verbatim: "\(id) · \(String(id, radix: 16, uppercase: true))").textSelection(.enabled)
                    }
                }
                if let fw = t.firmwareRevision, let hw = t.hardwareRevision {
                    LabeledContent("Firmware", value: "\(fw) · hardware \(hw)" + (b.bootloaderVersion.map { " · boot \($0)" } ?? ""))
                }
            }
            .font(.footnote)
            .monospacedDigit()
        }
        .padding(16)
        .background(.fill.tertiary, in: .rect(cornerRadius: 24))
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !t.model.rideModes.isEmpty {
                Text("Ride mode")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                HStack(spacing: 6) {
                    ForEach(t.model.rideModes) { mode in
                        let selected = (pendingMode ?? t.rideMode) == mode.value
                        Button {
                            if !selected { choose(mode) }
                        } label: {
                            Text(mode.name)
                                .font(.subheadline.weight(selected ? .semibold : .medium))
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .foregroundStyle(selected ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                                .background(selected ? AnyShapeStyle(.tint) : AnyShapeStyle(.fill.secondary),
                                            in: .rect(cornerRadius: 12))
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
                // Switching mode while moving faults the board.
                .disabled((t.speedKPH ?? 0) >= 1)
                .sensoryFeedback(.selection, trigger: pendingMode ?? t.rideMode)
                .sensoryFeedback(.error, trigger: modeRefused)
                if let mode = pendingMode ?? t.rideMode {
                    if let current = t.model.rideModes.first(where: { $0.value == mode }) {
                        Text(current.summary)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .animation(.default, value: mode)
                    } else {
                        Text("Unknown mode \(mode)")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                }
                Divider()
            } else if let mode = t.rideMode {
                LabeledContent("Ride mode", value: t.model.rideModeName(mode))
                Divider()
            }
            Toggle(isOn: Binding(get: { lightsShown }, set: setLights)) {
                Label {
                    Text("Lights")
                } icon: {
                    // Both bulbs are always laid out, so the row never moves; bottom-aligned
                    // because the rays sit above the bulb, so centring would lift the plain one.
                    let on = lightsShown
                    ZStack(alignment: .bottom) {
                        Image(systemName: "lightbulb.max.fill").opacity(on ? 1 : 0)
                        // The plain bulb draws a little larger than the rayed one's bulb.
                        Image(systemName: "lightbulb").scaleEffect(0.94, anchor: .bottom).opacity(on ? 0 : 1)
                    }
                    .animation(.easeOut(duration: 0.15), value: on)
                }
            }
            .sensoryFeedback(.error, trigger: lightsRefused)
        }
        .padding(20)
        .background(.fill.tertiary, in: .rect(cornerRadius: 24))
    }

    /// Shows the new mode straight away and gives the board a moment to get
    /// there; only if it hasn't by then does the selection go back.
    private func choose(_ mode: RideMode) {
        pendingMode = mode.value
        connection.setRideMode(mode)
        Task {
            let reached = await settle { t.rideMode == mode.value }
            guard pendingMode == mode.value else { return }
            pendingMode = nil
            if !reached { modeRefused += 1 }
        }
    }

    private var lightsShown: Bool { pendingLights ?? t.lightsOn ?? false }

    private func setLights(_ on: Bool) {
        pendingLights = on
        connection.setLights(on)
        Task {
            let reached = await settle { t.lightsOn == on }
            guard pendingLights == on else { return }
            pendingLights = nil
            if !reached { lightsRefused += 1 }
        }
    }

    /// Waits up to `settleTime` for the board to report what was asked for.
    private func settle(_ done: () -> Bool) async -> Bool {
        let deadline = Date.now + Self.settleTime
        while Date.now < deadline, !done() {
            try? await Task.sleep(for: .milliseconds(50))
        }
        return done()
    }

    static let settleTime: TimeInterval = 0.6

    /// Parked: what still holds while the board is off, instead of frozen live readings.
    private var restingGrid: some View {
        let rides = connection.rides.rides(for: connection.boardName)
        return LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
            if let last = rides.first {
                Stat("Last ride", units.distance(last.distanceKm), icon: "flag.checkered")
                Stat("Length", Units.duration(last.movingTime), icon: "timer")
                Stat("Battery used", last.batteryUsed.map { "\($0)%" }, icon: "battery.50")
                Stat("Top speed", units.speed(last.topSpeedKPH), icon: "gauge.with.needle")
                if last.hasPower {
                    Stat("Energy", String(format: "%.0f Wh", last.energyWh), icon: "bolt")
                    Stat("Regen", String(format: "%.1f Wh", last.regenWh), icon: "arrow.uturn.backward")
                }
            }
            Stat("Lifetime", t.lifetimeMiles.map(units.lifetime), icon: "road.lanes")
            Stat("Average efficiency", averageEfficiency.map(units.efficiency), icon: "leaf")
        }
    }

    /// The learned rate, or the average over recorded rides until there is one.
    private var averageEfficiency: Double? {
        connection.range.whPerKm ?? RideTotals(rides: connection.rides.rides(for: connection.boardName)).packWhPerKm
    }

    private var statsGrid: some View {
        let columns = [GridItem(.flexible()), GridItem(.flexible())]
        return VStack(spacing: 12) {
            LazyVGrid(columns: columns, spacing: 12) {
                // Every slot always shows, a dash until its reading arrives, so the grid has no holes.
                Stat("Voltage", connection.packVolts.map { String(format: "%.1f V", $0) }, icon: "bolt")
                if t.isCharging {
                    Stat("Charging", t.chargingWatts.map { String(format: "%.0f W", $0) }, icon: "powerplug")
                } else if t.usesModernTelemetry {
                    Stat(t.isRegenerating ? "Regen" : "Power", t.powerWatts.map { abs($0) < 10 ? "Idle" : String(format: "%.0f W", abs($0)) },
                         icon: t.isRegenerating ? "arrow.uturn.backward" : "bolt.horizontal")
                } else {
                    Stat(t.isRegenerating ? "Regen" : "Current", t.currentAmps.map { String(format: "%.1f A", abs($0)) },
                         icon: t.isRegenerating ? "arrow.uturn.backward" : "arrow.forward")
                }
                TiltCard(noseUp: t.pitch.map { -$0 }, lightsOn: lightsShown)
                Stat("Trip", t.tripKilometres.map(units.distance), icon: "point.topleft.down.to.point.bottomright.curvepath")
            }
            TemperatureCard(readings: [("Motor", t.motorTemperatureC), ("Controller", t.controllerTemperatureC),
                                       ("Battery", t.batteryTemperatureC)], units: units)
            LazyVGrid(columns: columns, spacing: 12) {
                Stat("Trip used", t.tripAmpHours.map { String(format: "%.2f Ah", $0) }, icon: "minus.circle")
                Stat("Trip regen", t.tripRegenAmpHours.map { String(format: "%.2f Ah", $0) }, icon: "plus.circle")
            }
        }
    }

    private var cells: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Cells").font(.headline)
                Spacer()
                if !t.batteryCellsComplete {
                    Text("\(t.batteryCells.count) of \(t.model.cellCount)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            let values = t.batteryCells.values
            let low = values.min() ?? 0
            let high = values.max() ?? 0
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 5), spacing: 6) {
                ForEach(0..<t.model.cellCount, id: \.self) { index in
                    let volts = t.batteryCells[index]
                    Text(volts.map { String(format: "%.2f", $0) } ?? "–")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(volts == nil ? .secondary : .primary)
                        .frame(maxWidth: .infinity)
                        .padding(6)
                        .background(volts == low && high - low > 0.05 && t.batteryCellsComplete
                                    ? AnyShapeStyle(.orange.opacity(0.3)) : AnyShapeStyle(.fill.tertiary),
                                    in: .rect(cornerRadius: 8))
                }
            }
            if t.batteryCellsComplete {
                Text(String(format: "Spread %.2f V", high - low))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding()
        .background(.fill.quaternary, in: .rect(cornerRadius: 20))
    }

    private var speedText: String {
        guard connection.isLive else { return "–" }
        let speed = (useMetric ? t.speedKPH : t.speedMPH) ?? 0
        return String(format: "%.0f", speed)
    }

    private var batteryTint: Color {
        switch t.batteryPercent ?? 0 {
        case ..<20: .red
        case ..<40: .orange
        default: .green
        }
    }

    private var units: Units { Units(metric: useMetric) }


}

/// Battery percentage over the charging session.
private struct ChargeChart: View {
    let session: ChargeSession

    var body: some View {
        let low = max(0, ((session.samples.map(\.percent).min() ?? 0) - 5) / 10 * 10)
        Chart(session.samples) { sample in
            AreaMark(x: .value("Time", sample.date), yStart: .value("Base", low), yEnd: .value("Battery", sample.percent))
                .foregroundStyle(.linearGradient(colors: [.green.opacity(0.35), .green.opacity(0.02)],
                                                 startPoint: .top, endPoint: .bottom))
                .interpolationMethod(.monotone)
            LineMark(x: .value("Time", sample.date), y: .value("Battery", sample.percent))
                .foregroundStyle(.green)
                .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .interpolationMethod(.monotone)
        }
        .chartYScale(domain: low...100)
        .chartYAxis {
            AxisMarks(position: .trailing, values: Array(Set([low, 50, 100])).filter { $0 >= low }.sorted()) { value in
                AxisGridLine().foregroundStyle(.white.opacity(0.08))
                AxisValueLabel { if let v = value.as(Int.self) { Text("\(v)%") } }
            }
        }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 3)) { _ in
                AxisValueLabel(format: .dateTime.hour().minute())
            }
        }
    }
}

private struct BatteryRing: View {
    let percent: Int
    let tint: Color

    var body: some View {
        ZStack {
            Circle().stroke(.fill.secondary, lineWidth: 11)
            Circle()
                .trim(from: 0, to: Double(max(0, min(percent, 100))) / 100)
                .stroke(tint.gradient, style: StrokeStyle(lineWidth: 11, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.easeOut, value: percent)
            VStack(spacing: 0) {
                Text("\(percent)")
                    .font(.system(size: 34, weight: .semibold, design: .rounded).monospacedDigit())
                    .contentTransition(.numericText())
                Text("% battery")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(6)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Battery \(percent) percent")
    }
}

/// Motor, controller and pack side by side in one card.
private struct TemperatureCard: View {
    let readings: [(name: String, celsius: Int?)]
    let units: Units

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Temperature").font(.caption).foregroundStyle(.secondary)
            // Outer columns sit just inside the edges, the middle centred between.
            HStack(alignment: .firstTextBaseline) {
                ForEach(Array(readings.enumerated()), id: \.offset) { index, reading in
                    if index > 0 { Spacer(minLength: 8) }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(reading.celsius.map(units.temperatureLabel) ?? "–")
                            .font(.title3.monospacedDigit().weight(.medium))
                            .contentTransition(.numericText())
                        Text(reading.name).font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.horizontal, 14)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.fill.quaternary, in: .rect(cornerRadius: 14))
    }
}

/// The board in profile, tipped to its real pitch; the nose is on the right.
private struct TiltCard: View {
    let reading: Double?
    let lightsOn: Bool
    private var noseUp: Double { reading ?? 0 }

    /// Past this the drawing stops tipping; carried or dropped boards read wildly.
    static let maxTilt = 45.0

    init(noseUp: Double?, lightsOn: Bool) {
        reading = noseUp
        self.lightsOn = lightsOn
    }

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Nose").font(.caption).foregroundStyle(.secondary)
                Text(reading.map { String(format: "%.1f°", $0) } ?? "–")
                    .font(.title3.monospacedDigit().weight(.medium))
                    .contentTransition(.numericText())
            }
            .fixedSize()
            Spacer(minLength: 0)
            OnewheelProfile(lightsOn: lightsOn)
                .frame(width: 60, height: 28)
                .rotationEffect(.degrees(-min(max(noseUp, -Self.maxTilt), Self.maxTilt)))
                .animation(.spring(duration: 0.4), value: noseUp)
                // Room for the headlight when it's on; a little nearer the edge when it's off.
                .padding(.trailing, lightsOn ? 20 : 10)
        }
        .animation(.easeOut(duration: 0.35), value: lightsOn)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.fill.quaternary, in: .rect(cornerRadius: 14))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(format: "Nose %.1f degrees %@", abs(noseUp), noseUp >= 0 ? "up" : "down"))
    }
}

/// A Onewheel side-on: a long deck with the tyre bulging through the middle.
/// With the lights on, a white glow spills down from the nose and a small
/// red one from the tail.
private struct OnewheelProfile: View {
    let lightsOn: Bool

    /// How far below level the lights point, in degrees.
    static let headlightTilt = 10.0
    static let tailTilt = 10.0

    var body: some View {
        GeometryReader { proxy in
            let w = proxy.size.width, h = proxy.size.height
            let wheel = h * 0.9
            ZStack {
                // The headlight sits a little back in the front footpad, not at the very tip.
                glow(.white.opacity(0.85), length: h * 1.1, spread: h * 1.1, tilt: Self.headlightTilt, blur: 1.5, from: w - h * 0.15)
                    .shadow(color: .black.opacity(0.3), radius: 2)
                glow(.red.opacity(0.75), length: h * 0.35, spread: h * 0.25, tilt: 180 - Self.tailTilt, blur: 1, from: 0)
                Circle().fill(.secondary).frame(width: wheel, height: wheel).position(x: w / 2, y: h / 2)
                Circle().fill(.background).frame(width: wheel * 0.42, height: wheel * 0.42).position(x: w / 2, y: h / 2)
                Capsule().fill(.primary).frame(width: w, height: h * 0.16).position(x: w / 2, y: h / 2)
            }
            .frame(width: w, height: h)
            .animation(.easeOut(duration: 0.35), value: lightsOn)
        }
    }

    /// A cone from the deck's end, swung down by `tilt` degrees, fading as it goes.
    /// Starts at `x` on the deck's centre line.
    private func glow(_ color: Color, length: CGFloat, spread: CGFloat, tilt: Double, blur: CGFloat, from x: CGFloat) -> some View {
        GeometryReader { proxy in
            Beam()
                .fill(LinearGradient(colors: [color, color.opacity(0)], startPoint: .leading, endPoint: .trailing))
                .frame(width: length, height: spread)
                .blur(radius: blur)
                .scaleEffect(x: lightsOn ? 1 : 0.1, anchor: .leading)
                .rotationEffect(.degrees(tilt), anchor: .leading)
                .position(x: x + length / 2, y: proxy.size.height / 2)
                .opacity(lightsOn ? 1 : 0)
        }
    }

    /// A cone that widens away from where it starts.
    struct Beam: Shape {
        func path(in rect: CGRect) -> Path {
            Path { path in
                path.move(to: CGPoint(x: rect.minX, y: rect.midY - rect.height * 0.1))
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
                path.addLine(to: CGPoint(x: rect.minX, y: rect.midY + rect.height * 0.1))
                path.closeSubpath()
            }
        }
    }
}

private struct Stat: View {
    let title: String
    let value: String?
    let icon: String

    init(_ title: String, _ value: String?, icon: String) {
        self.title = title
        self.value = value
        self.icon = icon
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value ?? "–")
                .font(.title3.monospacedDigit().weight(.medium))
                .contentTransition(.numericText())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.fill.quaternary, in: .rect(cornerRadius: 14))
    }
}

struct LogView: View {
    @Environment(BoardConnection.self) private var connection
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(connection.log.reversed(), id: \.self) { line in
                Text(line).font(.caption.monospaced())
            }
            .navigationTitle("Connection log")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .topBarLeading) {
                    ShareLink(item: connection.log.joined(separator: "\n"))
                }
            }
        }
    }
}
