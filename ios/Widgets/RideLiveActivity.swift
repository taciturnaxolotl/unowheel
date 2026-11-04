import ActivityKit
import OnewheelKit
import AppIntents
import SwiftUI
import WidgetKit

struct RideLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RideAttributes.self) { context in
            ActivityContent(context: context)
                .activityBackgroundTint(.black.opacity(0.65))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            let state = context.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    if state.state == .charging {
                        Label("\(state.chargeWatts) W", systemImage: "bolt.fill")
                            .font(.headline.monospacedDigit())
                            .foregroundStyle(.green)
                            .padding(.leading, 4)
                    } else {
                        SpeedReadout(state: state, size: 40)
                            .padding(.leading, 4)
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    VStack(alignment: .trailing, spacing: 4) {
                        BatteryPill(percent: state.batteryPercent)
                        if !state.range.isEmpty {
                            Text("\(state.range) left")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.center) {
                    StateBadge(state: state.state)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    if state.state == .charging {
                        ChargeCountdown(phase: state.chargePhase)
                            .font(.callout.monospacedDigit())
                    } else {
                        HStack(spacing: 12) {
                            if !state.rideDistance.isEmpty {
                                Label(state.rideDistance, systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                                Label("\(state.rideMinutes)m", systemImage: "timer")
                                Label("\(state.topSpeed) top", systemImage: "gauge.with.needle")
                            }
                            Spacer()
                            LightsButton(on: state.lightsOn)
                        }
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .padding(.horizontal, 4)
                    }
                }
            } compactLeading: {
                HStack(spacing: 3) {
                    Image(systemName: state.state.symbol)
                        .foregroundStyle(stateColor(state.state))
                    if state.state != .charging {
                        Text("\(state.speed)")
                            .font(.body.weight(.semibold).monospacedDigit())
                            .contentTransition(.numericText())
                    }
                }
            } compactTrailing: {
                Text("\(state.batteryPercent)%")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(batteryColor(state.batteryPercent))
            } minimal: {
                Gauge(value: Double(state.batteryPercent), in: 0...100) {
                    EmptyView()
                }
                .gaugeStyle(.accessoryCircularCapacity)
                .tint(batteryColor(state.batteryPercent))
            }
        }
        .supplementalActivityFamilies([.small])
    }
}

func stateColor(_ state: RideState) -> Color {
    switch state {
    case .riding: .orange
    case .braking: .green
    case .stopped: .secondary
    case .charging: .green
    }
}

/// Picks the layout: the full card on the phone, a compact one on the watch.
private struct ActivityContent: View {
    @Environment(\.activityFamily) private var family
    let context: ActivityViewContext<RideAttributes>

    var body: some View {
        switch family {
        case .small:
            WatchRide(state: context.state)
        default:
            LockScreenRide(context: context).padding(16)
        }
    }
}

/// Apple Watch Smart Stack: speed and battery, big enough to read mid-ride.
private struct WatchRide: View {
    let state: RideAttributes.ContentState

    var body: some View {
        HStack(spacing: 8) {
            LeadingBadge(state: state)
                .frame(width: 54, height: 54)
            VStack(alignment: .leading, spacing: 4) {
                SideBattery(percent: state.batteryPercent,
                            tint: state.state == .charging ? .green : batteryColor(state.batteryPercent),
                            showsPercent: true)
                    .frame(height: 24)
                if !state.range.isEmpty, state.state != .charging {
                    Text("\(state.range) left")
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .lineLimit(1)
                }
            }
        }
        .padding(6)
        .foregroundStyle(.white)
    }
}

/// Lights toggle that works from the lock screen without opening the app.
/// A real Toggle, so iOS flips it instantly on tap.
private struct LightsButton: View {
    let on: Bool

    var body: some View {
        Toggle(isOn: on, intent: ToggleLightsIntent()) {
            Image(systemName: on ? "lightbulb.max.fill" : "lightbulb.fill")
                .font(.system(size: 17, weight: .semibold))
                .frame(width: 26, height: 26)
        }
        .toggleStyle(.button)
        .buttonBorderShape(.circle)
        .tint(.yellow)
        .accessibilityLabel("Lights")
    }
}

/// Left of the battery: a speed gauge, always shown so the bar keeps its
/// size, or a bolt while charging.
private struct LeadingBadge: View {
    let state: RideAttributes.ContentState

    var body: some View {
        if state.state == .charging {
            ZStack {
                Circle().fill(Color.green.opacity(0.15))
                Image(systemName: "bolt.fill")
                    .font(.system(size: 40, weight: .semibold))
                    .foregroundStyle(.green)
            }
        } else {
            // Full scale is the current mode's speed limit; red near pushback.
            let fraction = Double(state.speed) / Double(max(state.speedMax, 1))
            ArcGauge(fraction: fraction, tint: fraction > 0.85 ? .red : .orange, lineWidth: 8) {
                VStack(spacing: -4) {
                    Text("\(state.speed)")
                        .font(.system(size: 36, weight: .semibold, design: .rounded).monospacedDigit())
                        .contentTransition(.numericText())
                    Text(state.unit)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
            }
            .overlay(alignment: .bottom) {
                Text("\(state.speedMax)")
                    .font(.system(size: 9, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .offset(x: 30, y: -2)
            }
        }
    }
}

/// Lock screen: speed gauge on the left; name, mode, battery and range
/// stacked against it on the right.
private struct LockScreenRide: View {
    let context: ActivityViewContext<RideAttributes>

    var body: some View {
        let state = context.state
        let charging = state.state == .charging
        HStack(spacing: 16) {
            LeadingBadge(state: state)
                .frame(width: 96, height: 96)
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(context.attributes.boardName)
                        .font(.headline)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if !state.rideMode.isEmpty {
                        Text(state.rideMode)
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(.white.opacity(0.12), in: .capsule)
                    }
                    if !charging { LightsButton(on: state.lightsOn) }
                }
                SideBattery(percent: state.batteryPercent,
                            tint: charging ? .green : batteryColor(state.batteryPercent),
                            showsPercent: true)
                    .frame(height: 40)
                HStack {
                    Label(mainLine(state), systemImage: charging ? "clock.fill" : "point.topleft.down.to.point.bottomright.curvepath")
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                        .contentTransition(.numericText())
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if !state.rideDistance.isEmpty {
                        Text("\(state.rideDistance) · \(state.rideMinutes)m")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }
        }
        .foregroundStyle(.white)
    }

    private func mainLine(_ state: RideAttributes.ContentState) -> String {
        if state.state == .charging {
            return state.chargePhase?.summary(at: .now) ?? (state.chargeWatts > 0 ? "\(state.chargeWatts) W" : "Charging")
        }
        return state.range.isEmpty ? "" : "\(state.range) left"
    }
}

/// Counts down on its own between updates from the app.
private struct ChargeCountdown: View {
    let phase: ChargePhase?

    var body: some View {
        switch phase {
        case let .bulk(ninetyAt?, _) where ninetyAt > .now:
            Text("90% in \(Text(timerInterval: Date.now...ninetyAt, countsDown: true))")
        case let .toppingOff(fullAt?) where fullAt > .now:
            Text("Full in \(Text(timerInterval: Date.now...fullAt, countsDown: true))")
        default:
            if let summary = phase?.summary(at: .now) { Text(summary) }
        }
    }
}

private struct SpeedReadout: View {
    let state: RideAttributes.ContentState
    let size: CGFloat

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text("\(state.speed)")
                .font(.system(size: size, weight: .semibold, design: .rounded).monospacedDigit())
                .contentTransition(.numericText())
            Text(state.unit)
                .font(.headline)
                .foregroundStyle(.secondary)
        }
    }
}

private struct StateBadge: View {
    let state: RideState

    var body: some View {
        Label(state.label, systemImage: state.symbol)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(stateColor(state).opacity(0.25), in: .capsule)
            .foregroundStyle(stateColor(state))
    }
}

private struct BatteryPill: View {
    let percent: Int

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: percent < 20 ? "battery.25" : percent < 60 ? "battery.50" : "battery.100")
            Text("\(percent)%").monospacedDigit()
        }
        .font(.callout.weight(.semibold))
        .foregroundStyle(batteryColor(percent))
    }
}

#Preview("Lock screen", as: .content, using: RideAttributes(boardName: "Pinty", startedAt: .now.addingTimeInterval(-754))) {
    RideLiveActivity()
} contentStates: {
    RideAttributes.ContentState(speed: 14, unit: "mph", batteryPercent: 72, rideMode: "Pacific", trip: "3.2 mi",
                                range: "4.1 mi", rangeLearned: true, state: .riding, topSpeed: 17, speedMax: 20)
    RideAttributes.ContentState(speed: 0, unit: "mph", batteryPercent: 18, rideMode: "Redwood", trip: "6.0 mi",
                                range: "0.9 mi", rangeLearned: false, state: .stopped, topSpeed: 17, speedMax: 20)
    RideAttributes.ContentState(speed: 0, unit: "mph", batteryPercent: 46, rideMode: "Pacific", trip: "",
                                range: "", rangeLearned: false, state: .charging, topSpeed: 0, speedMax: 20,
                                chargeWatts: 170, chargePhase: .bulk(ninetyAt: .now.addingTimeInterval(1860), fullAt: nil))
}
