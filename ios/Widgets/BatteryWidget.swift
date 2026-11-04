import OnewheelKit
import SwiftUI
import WidgetKit

struct BatteryEntry: TimelineEntry {
    let date: Date
    let snapshot: BoardSnapshot?
}

struct BatteryProvider: TimelineProvider {
    func placeholder(in context: Context) -> BatteryEntry {
        BatteryEntry(date: .now, snapshot: .preview)
    }

    func getSnapshot(in context: Context, completion: @escaping (BatteryEntry) -> Void) {
        completion(BatteryEntry(date: .now, snapshot: context.isPreview ? .preview : BoardSnapshot.load() ?? .preview))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<BatteryEntry>) -> Void) {
        let snapshot = BoardSnapshot.load()
        // One entry per minute for the first hour, then hourly, so the coarse
        // "5m" / "2h" label stays right without the app having to wake.
        let now = Date.now
        var dates = (0..<60).map { now.addingTimeInterval(Double($0) * 60) }
        dates += (1...12).map { now.addingTimeInterval(Double($0) * 3600) }
        completion(Timeline(entries: dates.map { BatteryEntry(date: $0, snapshot: snapshot) }, policy: .atEnd))
    }
}

struct BatteryWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "BoardBattery", provider: BatteryProvider()) { entry in
            BatteryWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Board battery")
        .description("Battery, range and your last ride.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

struct BatteryWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: BatteryEntry

    var body: some View {
        if let snapshot = entry.snapshot {
            BatteryWidgetContent(snapshot: snapshot, family: family, date: entry.date)
        } else {
            ContentUnavailableView("No board yet", systemImage: "circle.circle")
        }
    }
}

#Preview(as: .systemSmall) {
    BatteryWidget()
} timeline: {
    BatteryEntry(date: .now, snapshot: .preview)
    BatteryEntry(date: .now, snapshot: .chargingPreview)
}

#Preview(as: .systemMedium) {
    BatteryWidget()
} timeline: {
    BatteryEntry(date: .now, snapshot: .preview)
    BatteryEntry(date: .now, snapshot: .chargingPreview)
}
