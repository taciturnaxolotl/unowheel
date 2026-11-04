import OnewheelKit
import SwiftUI
import WidgetKit

/// Widget and Live Activity faces. They live in Shared so the app's debug
/// gallery can draw them without a home screen.

func batteryColor(_ percent: Int) -> Color {
    switch percent {
    case ..<20: .red
    case ..<40: .orange
    default: .green
    }
}

/// "now", "5m ago": when the app last heard from the board.
func shortAge(from date: Date, to now: Date) -> String {
    let seconds = max(0, now.timeIntervalSince(date))
    switch seconds {
    case ..<60: return "now"
    case ..<3600: return "\(Int(seconds / 60))m ago"
    case ..<86400: return "\(Int(seconds / 3600))h ago"
    default: return "\(Int(seconds / 86400))d ago"
    }
}

/// A thin battery bar in the system's linear capacity style.
struct BatteryBar: View {
    let percent: Int
    let tint: Color

    var body: some View {
        Gauge(value: Double(max(0, min(percent, 100))), in: 0...100) { EmptyView() }
            .gaugeStyle(.linearCapacity)
            .tint(tint)
    }
}

struct BatteryWidgetContent: View {
    let snapshot: BoardSnapshot
    let family: WidgetFamily
    let date: Date

    private var s: BoardSnapshot { snapshot }
    private var charging: Bool { s.connected && s.charging == true }
    private var percent: Int { s.batteryPercent ?? 0 }
    private var tint: Color { charging ? .green : batteryColor(percent) }
    private var symbol: String { charging ? "bolt.fill" : "circle.circle" }

    /// The one line that matters: time to charge, or range left.
    private var headline: String? {
        charging ? (s.chargePhase?.summary(at: date) ?? s.chargeWatts.map { "\($0) W" } ?? "Charging")
                 : s.range.map { "\($0) left" }
    }

    var body: some View {
        switch family {
        case .accessoryCircular: circular
        case .accessoryRectangular: rectangular
        case .accessoryInline: inline
        case .systemMedium: medium
        default: small
        }
    }

    private var battery: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label {
                Text(s.title).foregroundStyle(.secondary)
            } icon: {
                Image(systemName: symbol).foregroundStyle(tint)
            }
            .font(.caption.weight(.semibold))
            .lineLimit(1)
            Spacer(minLength: 0)
            Text("\(percent)%")
                .font(.system(size: 40, weight: .semibold, design: .rounded).monospacedDigit())
                .contentTransition(.numericText())
            BatteryBar(percent: percent, tint: tint)
            Text(headline ?? shortAge(from: s.updatedAt, to: date))
                .font(.caption.weight(.medium).monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private var small: some View { battery }

    private var medium: some View {
        HStack(spacing: 20) {
            battery
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(readings.enumerated()), id: \.offset) { index, reading in
                    if index > 0 { Spacer(minLength: 4) }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(reading.label).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                        Text(reading.value)
                            .font(.system(.headline, design: .rounded).monospacedDigit())
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
    }

    /// Three readings for the medium widget's right side, filled top to bottom.
    private var readings: [(label: String, value: String)] {
        var rows: [(label: String, value: String)] = []
        if charging {
            if let watts = s.chargeWatts { rows.append(("Charging at", "\(watts) W")) }
            switch s.chargePhase {
            case let .bulk(ninetyAt?, fullAt):
                rows.append(("90% at", Self.clock(ninetyAt)))
                if let fullAt { rows.append(("Full at", Self.clock(fullAt))) }
            case let .toppingOff(fullAt?): rows.append(("Full at", Self.clock(fullAt)))
            case .full: rows.append(("Status", "Fully charged"))
            default: break
            }
            if let range = s.range { rows.append(("Range now", range)) }
        } else {
            if let ride = s.lastRide {
                rows.append(("Last ride", ride.trip.isEmpty ? "\(ride.minutes) min" : "\(ride.trip) · \(ride.minutes) min"))
                rows.append(("Top speed", "\(ride.topSpeed) \(ride.unit)"))
            } else if let mode = s.rideMode {
                rows.append(("Mode", mode))
            }
            if let lifetime = s.lifetime { rows.append(("Lifetime", lifetime)) }
        }
        rows.append((s.connected ? "Connected" : "Last seen", s.connected ? "Now" : shortAge(from: s.updatedAt, to: date)))
        return Array(rows.prefix(3))
    }

    private static func clock(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }

    private var circular: some View {
        Gauge(value: Double(percent), in: 0...100) {
            Image(systemName: symbol)
        } currentValueLabel: {
            Text("\(percent)")
        }
        .gaugeStyle(.accessoryCircular)
        .widgetAccentable()
    }

    private var rectangular: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Label(s.title, systemImage: symbol).font(.headline).widgetAccentable()
                Spacer()
                Text("\(percent)%").font(.headline.monospacedDigit())
            }
            Gauge(value: Double(percent), in: 0...100) { EmptyView() }
                .gaugeStyle(.accessoryLinearCapacity)
            Text(headline ?? shortAge(from: s.updatedAt, to: date)).font(.caption)
        }
    }

    private var inline: some View {
        Label("\(percent)%" + (headline.map { " · \($0)" } ?? ""), systemImage: symbol)
    }
}

/// The Live Activity on the lock screen: one row, speed or charge on the
/// left, battery and the one line that matters on the right.
struct RideLockScreen: View {
    let boardName: String
    let state: RideAttributes.ContentState

    private var charging: Bool { state.state == .charging }
    private var tint: Color { charging ? .green : batteryColor(state.batteryPercent) }

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            if charging {
                Image(systemName: "bolt.fill")
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(.green)
                    .frame(minWidth: 52)
            } else {
                VStack(spacing: -2) {
                    Text("\(state.speed)")
                        .font(.system(size: 38, weight: .semibold, design: .rounded).monospacedDigit())
                        .contentTransition(.numericText())
                    Text(state.unit).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                }
                .frame(minWidth: 52)
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    Text(boardName).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Spacer()
                    Text("\(state.batteryPercent)%").font(.subheadline.weight(.semibold).monospacedDigit())
                }
                BatteryBar(percent: state.batteryPercent, tint: tint)
                Text(detail)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var detail: String {
        if charging {
            return state.chargePhase?.summary(at: .now) ?? (state.chargeWatts > 0 ? "\(state.chargeWatts) W" : "Charging")
        }
        let parts = [state.range.isEmpty ? nil : "\(state.range) left",
                     state.rideDistance.isEmpty ? nil : "\(state.rideDistance) ridden"]
        return parts.compactMap { $0 }.joined(separator: " · ")
    }
}
