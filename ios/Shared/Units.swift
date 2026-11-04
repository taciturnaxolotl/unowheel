import Foundation
import OnewheelKit

/// The one place metric and imperial are converted and formatted.
struct Units {
    let metric: Bool

    static let milesPerKm = 0.621371
    static let feetPerMetre = 3.28084

    init(metric: Bool) { self.metric = metric }

    /// Your setting, for code outside a view.
    static var current: Units {
        Units(metric: UserDefaults.standard.object(forKey: "useMetric") as? Bool ?? (Locale.current.measurementSystem == .metric))
    }

    var speedUnit: String { metric ? "km/h" : "mph" }
    var distanceUnit: String { metric ? "km" : "mi" }
    var rateUnit: String { metric ? "Wh/km" : "Wh/mi" }
    var temperatureUnit: String { metric ? "°C" : "°F" }
    /// One band on the speed charts: 2 km/h, or a whole mph.
    var speedBandKPH: Double { metric ? Bands.speedBandKPH : 1 / Self.milesPerKm }
    /// One band on the temperature chart: 3 °C, or 5 °F.
    var temperatureBandC: Double { metric ? Bands.temperatureBandC : 5.0 * 5 / 9 }

    /// A distance in km, or a speed in km/h, in your units.
    func scale(_ km: Double) -> Double { metric ? km : km * Self.milesPerKm }
    func rate(_ whPerKm: Double) -> Double { metric ? whPerKm : whPerKm / Self.milesPerKm }
    func temperature(_ celsius: Double) -> Double { metric ? celsius : celsius * 9 / 5 + 32 }
    /// A temperature difference, which has no offset.
    func degrees(_ celsius: Double) -> Double { metric ? celsius : celsius * 9 / 5 }

    func distance(_ km: Double) -> String {
        let value = scale(km)
        return String(format: value < 10 ? "%.2f %@" : "%.1f %@", value, distanceUnit)
    }
    /// Shorter, for range and trips: one decimal under ten.
    func shortDistance(_ km: Double) -> String {
        let value = scale(km)
        return String(format: value < 10 ? "%.1f %@" : "%.0f %@", value, distanceUnit)
    }
    func lifetime(miles: Int) -> String { metric ? "\(Int(Double(miles) / Self.milesPerKm)) km" : "\(miles) mi" }
    func speed(_ kph: Double) -> String { String(format: "%.0f %@", scale(kph), speedUnit) }
    func efficiency(_ whPerKm: Double) -> String { String(format: "%.1f %@", rate(whPerKm), rateUnit) }
    func height(_ metres: Double) -> String { metric ? String(format: "%.0f m", metres) : String(format: "%.0f ft", metres * Self.feetPerMetre) }
    func temperatureLabel(_ celsius: Int) -> String { "\(Int(temperature(Double(celsius)).rounded())) \(temperatureUnit)" }
    func speedRange(_ lowKPH: Double, _ highKPH: Double) -> String {
        String(format: "%.0f–%.0f %@", scale(lowKPH), scale(highKPH), speedUnit)
    }

    func weather(_ weather: Weather) -> String {
        let air = String(format: "%.0f%@", temperature(weather.temperatureC), temperatureUnit)
        return weather.precipitationMM > 0.1 ? "\(air), wet" : "\(air), wind \(speed(weather.windKPH))"
    }
}

extension Units {
    /// "17m" or "1h 5m".
    static func duration(_ seconds: TimeInterval, rounding: FloatingPointRoundingRule = .down) -> String {
        let minutes = max(0, Int((seconds / 60).rounded(rounding)))
        return minutes < 60 ? "\(minutes)m" : "\(minutes / 60)h \(minutes % 60)m"
    }

    /// "1 ride" or "3 rides".
    static func rides(_ count: Int) -> String { count == 1 ? "1 ride" : "\(count) rides" }
}
