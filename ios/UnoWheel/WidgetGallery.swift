#if DEBUG
import OnewheelKit
import SwiftUI
import WidgetKit

/// Every widget and Live Activity face on one screen, for screenshots.
/// Launch with `-widget-gallery`.
struct WidgetGallery: View {
    private let riding = RideAttributes.ContentState(
        speed: 14, unit: "mph", batteryPercent: 72, rideMode: "Pacific", trip: "3.2 mi", range: "4.1 mi",
        rangeLearned: true, state: .riding, topSpeed: 17, speedMax: 20, rideDistance: "1.25 mi", rideMinutes: 14)
    private let charging = RideAttributes.ContentState(
        speed: 0, unit: "mph", batteryPercent: 46, rideMode: "Pacific", trip: "", range: "3.3 mi",
        rangeLearned: true, state: .charging, topSpeed: 0, speedMax: 20, chargeWatts: 170,
        chargePhase: .bulk(ninetyAt: .now.addingTimeInterval(1560), fullAt: .now.addingTimeInterval(3060)))

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                HStack(spacing: 18) {
                    tile(.systemSmall, .preview)
                    tile(.systemSmall, .chargingPreview)
                }
                tile(.systemMedium, .preview)
                tile(.systemMedium, .chargingPreview)
                lock(riding)
                lock(charging)
                HStack(spacing: 18) {
                    accessory(.accessoryCircular, width: 72)
                    accessory(.accessoryRectangular, width: 170)
                }
            }
            .padding()
        }
        .background(LinearGradient(colors: [.indigo, .teal], startPoint: .top, endPoint: .bottom))
    }

    private func tile(_ family: WidgetFamily, _ snapshot: BoardSnapshot) -> some View {
        BatteryWidgetContent(snapshot: snapshot, family: family, date: .now)
            .padding(16)
            .frame(width: family == .systemSmall ? 170 : 364, height: 170)
            .background(.regularMaterial, in: .rect(cornerRadius: 22))
    }

    private func lock(_ state: RideAttributes.ContentState) -> some View {
        RideLockScreen(boardName: "Turbo", state: state)
            .frame(width: 364)
            .background(.ultraThinMaterial, in: .rect(cornerRadius: 24))
            .environment(\.colorScheme, .dark)
    }

    private func accessory(_ family: WidgetFamily, width: CGFloat) -> some View {
        BatteryWidgetContent(snapshot: .preview, family: family, date: .now)
            .frame(width: width, height: 72)
            .foregroundStyle(.white)
    }
}
#endif
