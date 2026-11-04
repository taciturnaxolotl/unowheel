import ActivityKit
import OnewheelKit
import AppIntents
import SwiftUI
import WidgetKit

struct RideLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RideAttributes.self) { context in
            ActivityContent(context: context)
        } dynamicIsland: { context in
            let state = context.state
            let charging = state.state == .charging
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    if charging {
                        Label("\(state.batteryPercent)%", systemImage: "bolt.fill")
                            .font(.title2.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.green)
                            .padding(.leading, 4)
                    } else {
                        SpeedReadout(state: state, size: 40).padding(.leading, 4)
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if !charging {
                        Text("\(state.batteryPercent)%")
                            .font(.title2.weight(.semibold).monospacedDigit())
                            .foregroundStyle(batteryColor(state.batteryPercent))
                            .padding(.trailing, 4)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack(alignment: .center, spacing: 12) {
                        VStack(alignment: .leading, spacing: 6) {
                            BatteryBar(percent: state.batteryPercent, tint: charging ? .green : batteryColor(state.batteryPercent))
                            Group {
                                if charging {
                                    ChargeCountdown(phase: state.chargePhase)
                                } else if !state.range.isEmpty {
                                    Text("\(state.range) left")
                                }
                            }
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                        }
                        if !charging { LightsButton(on: state.lightsOn) }
                    }
                    .padding(.horizontal, 4)
                }
            } compactLeading: {
                if charging {
                    Image(systemName: "bolt.fill").foregroundStyle(.green)
                } else {
                    Text("\(state.speed)")
                        .font(.body.weight(.semibold).monospacedDigit())
                        .contentTransition(.numericText())
                }
            } compactTrailing: {
                Text("\(state.batteryPercent)%")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(charging ? .green : batteryColor(state.batteryPercent))
            } minimal: {
                Gauge(value: Double(state.batteryPercent), in: 0...100) { EmptyView() }
                    .gaugeStyle(.accessoryCircularCapacity)
                    .tint(charging ? .green : batteryColor(state.batteryPercent))
            }
        }
        .supplementalActivityFamilies([.small])
    }
}

/// The phone gets the full row; the watch's Smart Stack gets speed and battery.
private struct ActivityContent: View {
    @Environment(\.activityFamily) private var family
    let context: ActivityViewContext<RideAttributes>

    var body: some View {
        switch family {
        case .small: WatchRide(state: context.state)
        default: RideLockScreen(boardName: context.attributes.boardName, state: context.state)
        }
    }
}

private struct WatchRide: View {
    let state: RideAttributes.ContentState

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                if state.state == .charging {
                    Image(systemName: "bolt.fill").foregroundStyle(.green)
                } else {
                    Text("\(state.speed)").font(.system(.title, design: .rounded).weight(.semibold).monospacedDigit())
                    Text(state.unit).font(.caption2).foregroundStyle(.secondary)
                }
                Spacer()
                Text("\(state.batteryPercent)%").font(.headline.monospacedDigit())
            }
            BatteryBar(percent: state.batteryPercent, tint: state.state == .charging ? .green : batteryColor(state.batteryPercent))
        }
        .padding(8)
    }
}

/// Lights button that works from the lock screen without opening the app.
private struct LightsButton: View {
    let on: Bool

    var body: some View {
        Button(intent: ToggleLightsIntent(on: !on)) {
            Image(systemName: on ? "lightbulb.max.fill" : "lightbulb.fill")
                .font(.system(size: 17, weight: .semibold))
                .frame(width: 26, height: 26)
                .foregroundStyle(on ? .black : .yellow)
        }
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.circle)
        .tint(on ? .yellow : .white.opacity(0.18))
        .accessibilityLabel(on ? "Turn lights off" : "Turn lights on")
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
