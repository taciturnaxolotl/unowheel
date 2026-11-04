import Foundation
import Testing
@testable import OnewheelKit

@Suite struct RideHistoryTests {
    static let eastern: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        return calendar
    }()

    static func date(_ m: Int, _ d: Int, _ h: Int, _ min: Int = 0) -> Date {
        eastern.date(from: DateComponents(year: 2026, month: m, day: d, hour: h, minute: min))!
    }

    /// A ride holding one speed and power for `seconds`, one sample a second.
    static func ride(at start: Date, kph: Double, watts: Double? = nil, seconds: Int = 60) -> Ride {
        Ride(board: "test", points: (0...seconds).map {
            RidePoint(time: start.addingTimeInterval(Double($0)), speedKPH: kph, watts: watts)
        })
    }

    @Test func sectionsAreDailyForAWeekThenMonthly() {
        let now = Self.date(11, 3, 22)
        let rides = [
            Self.ride(at: Self.date(11, 3, 9), kph: 10),
            Self.ride(at: Self.date(11, 3, 21), kph: 10),
            Self.ride(at: Self.date(11, 2, 23, 50), kph: 10),
            Self.ride(at: Self.date(10, 29, 12), kph: 10),
            Self.ride(at: Self.date(10, 20, 12), kph: 10),
            Self.ride(at: Self.date(10, 1, 12), kph: 10),
            Self.ride(at: Self.date(9, 30, 12), kph: 10),
        ]
        let sections = RideSection.sections(rides, now: now, calendar: Self.eastern)
        #expect(sections.map(\.period) == [
            .today, .yesterday,
            .day(Self.eastern.startOfDay(for: Self.date(10, 29, 0))),
            .month(Self.date(10, 1, 0)),
            .month(Self.date(9, 1, 0)),
        ])
        #expect(sections[0].rides.count == 2)
        #expect(sections[0].rides[0].startedAt > sections[0].rides[1].startedAt)
        #expect(sections[3].rides.count == 2)
    }

    @Test func curveSeparatesSpeedsWithinARide() {
        // 300 W at 10 km/h is 30 Wh/km; 300 W at 20 km/h is 15 Wh/km.
        var mixed = Self.ride(at: Self.date(11, 1, 12), kph: 10, watts: 300, seconds: 600)
        let fast = Self.ride(at: Self.date(11, 1, 12, 11), kph: 20, watts: 300, seconds: 600)
        mixed.points += fast.points
        let curve = EfficiencyCurve(rides: [mixed])
        #expect(curve.bands.count == 2)
        #expect(abs(curve.bands[0].whPerKm - 30) < 0.5)
        #expect(abs(curve.bands[1].whPerKm - 15) < 0.5)
        #expect(curve.sweetSpot?.lowKPH == 20)
    }

    @Test func curveCreditsRegenLikeTheRangeEstimate() {
        var ride = Self.ride(at: Self.date(11, 1, 12), kph: 15, watts: 300, seconds: 600)
        for i in ride.points.indices where i.isMultiple(of: 2) { ride.points[i].watts = -200 }
        let band = EfficiencyCurve(rides: [ride]).bands.first
        // Half the time drawing 300 W, half putting back 200 W at a quarter credit.
        #expect(abs((band?.whPerKm ?? 0) - (150 - 25) / 15) < 0.3)
    }

    @Test func curveSkipsCreepingAndThinBands() {
        let slow = Self.ride(at: Self.date(11, 1, 12), kph: 2, watts: 200, seconds: 600)
        let brief = Self.ride(at: Self.date(11, 1, 13), kph: 18, watts: 200, seconds: 30)
        #expect(EfficiencyCurve(rides: [slow, brief]).bands.isEmpty)
    }

    @Test func periodsFillEmptyDays() {
        let rides = [Self.ride(at: Self.date(11, 1, 12), kph: 12), Self.ride(at: Self.date(11, 3, 12), kph: 12)]
        let days = RidePeriod.periods(rides, by: .day, calendar: Self.eastern, through: Self.date(11, 3, 22))
        #expect(days.map(\.rides) == [1, 0, 1])
        #expect(abs(days[0].km - 0.2) < 0.01)
    }

    @Test func totalsWeightEfficiencyByDistance() {
        let short = Self.ride(at: Self.date(11, 1, 12), kph: 10, watts: 300, seconds: 120)
        let long = Self.ride(at: Self.date(11, 2, 12), kph: 20, watts: 300, seconds: 1200)
        let totals = RideTotals(rides: [short, long])
        #expect(totals.rides == 2)
        #expect(totals.longest?.id == long.id)
        #expect(totals.fastest?.id == long.id)
        let expected = (30 * short.distanceKm + 15 * long.distanceKm) / (short.distanceKm + long.distanceKm)
        #expect(abs((totals.packWhPerKm ?? 0) - expected) < 0.3)
    }
}
