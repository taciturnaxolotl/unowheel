import SwiftUI

extension View {
    /// The big rounded tile every chart and summary sits in.
    func card(padding: CGFloat = 16) -> some View {
        self.padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.fill.tertiary, in: .rect(cornerRadius: Card.radius))
            .contentShape(.rect(cornerRadius: Card.radius))
    }
}

enum Card {
    static let radius: CGFloat = 24
}

/// The small grey arrow at the end of anything that opens another screen.
struct Chevron: View {
    var body: some View {
        Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
    }
}

/// A notice above the board readings: orange when it needs you, grey when it's just news.
struct Banner<Accessory: View>: View {
    let icon: String
    let title: String
    var lines: [String] = []
    var urgent = true
    @ViewBuilder var accessory: Accessory

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.title3)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold))
                ForEach(lines, id: \.self) { Text($0).font(.caption).opacity(0.8) }
            }
            Spacer(minLength: 0)
            accessory
        }
        .foregroundStyle(urgent ? .orange : .secondary)
        .padding(14)
        .background(urgent ? AnyShapeStyle(.orange.opacity(0.15)) : AnyShapeStyle(.fill.quaternary), in: .rect(cornerRadius: 18))
    }
}

extension Banner where Accessory == EmptyView {
    init(icon: String, title: String, lines: [String] = [], urgent: Bool = true) {
        self.init(icon: icon, title: title, lines: lines, urgent: urgent) { EmptyView() }
    }
}

/// The small grey tile: a caption over one reading, a dash until it arrives.
struct Stat: View {
    let title: String
    let value: String?

    init(_ title: String, _ value: String?, icon: String = "") {
        self.title = title
        self.value = value
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value ?? "–")
                .font(.title3.monospacedDigit().weight(.medium))
                .contentTransition(.numericText())
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.fill.quaternary, in: .rect(cornerRadius: 14))
    }
}

/// Tiles two to a row; an odd one out takes the full width, so there are no holes.
struct StatGrid: View {
    let stats: [(title: String, value: String?)]

    var body: some View {
        let rows = stride(from: 0, to: stats.count, by: 2).map { Array(stats[$0..<min($0 + 2, stats.count)]) }
        VStack(spacing: 12) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(spacing: 12) {
                    ForEach(row, id: \.title) { Stat($0.title, $0.value) }
                }
            }
        }
    }
}

/// Several related readings side by side in one tile, like Motor, Controller, Battery.
struct ReadingsCard: View {
    let title: String
    let readings: [(name: String, value: String?)]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            // Outer columns sit just inside the edges, the middle centred between.
            HStack(alignment: .firstTextBaseline) {
                ForEach(Array(readings.enumerated()), id: \.offset) { index, reading in
                    if index > 0 { Spacer(minLength: 8) }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(reading.value ?? "–")
                            .font(.title3.monospacedDigit().weight(.medium))
                            .contentTransition(.numericText())
                            .lineLimit(1)
                        Text(reading.name).font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.horizontal, readings.count > 2 ? 14 : 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.fill.quaternary, in: .rect(cornerRadius: 14))
    }
}

struct BatteryRing: View {
    let percent: Int
    let tint: Color
    var caption = "% battery"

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
                Text(caption)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(6)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(percent) \(caption)")
    }
}
