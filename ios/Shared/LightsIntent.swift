import ActivityKit
import AppIntents
import Foundation

/// Sets the board's lights from the Live Activity. The button passes the
/// state it wants explicitly; leaving it to a toggle's value always came
/// through as off.
struct ToggleLightsIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Lights"
    static let isDiscoverable = false

    @Parameter(title: "On") var on: Bool

    init() {}
    init(on: Bool) { self.on = on }

    func perform() async throws -> some IntentResult {
        await Self.showOptimistically(on)
        await LightsBridge.set(on)
        return .result()
    }

    /// Puts the new state on the lock screen straight away, before the
    /// board has answered; the app corrects it if the write fails.
    private static func showOptimistically(_ on: Bool) async {
        for activity in Activity<RideAttributes>.activities {
            var state = activity.content.state
            guard state.lightsOn != on else { continue }
            state.lightsOn = on
            await activity.update(ActivityContent(state: state, staleDate: activity.content.staleDate))
        }
    }
}

/// Gets a lights request to the app, which owns the Bluetooth connection.
/// The intent can run in the widget extension instead of the app, where
/// there's no board to talk to, so it also leaves the request in the App
/// Group and rings the app with a Darwin notification.
@MainActor
enum LightsBridge {
    static var handler: ((Bool) async -> Void)?

    static let requestKey = "lightsRequest"
    static let notification = "sh.dunkirk.unowheel.lights" as CFString

    static func set(_ on: Bool) async {
        AppGroup.defaults.set(["on": on, "at": Date.now.timeIntervalSince1970,
                               "from": Bundle.main.bundleIdentifier ?? "?"], forKey: requestKey)
        if let handler {
            await handler(on)
        } else {
            CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                                 CFNotificationName(notification), nil, nil, true)
        }
    }

    /// Called by the app at launch; runs `handler` for requests from the extension.
    static func listen() {
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), nil, { _, _, _, _, _ in
            Task { @MainActor in
                guard let request = AppGroup.defaults.dictionary(forKey: LightsBridge.requestKey),
                      let on = request["on"] as? Bool else { return }
                await LightsBridge.handler?(on)
            }
        }, notification, nil, .deliverImmediately)
    }
}
