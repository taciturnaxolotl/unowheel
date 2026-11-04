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

    @Test func speedBandsSeparateSpeedsWithinARide() {
        // 300 W at 10 km/h is 30 Wh/km; 300 W at 20 km/h is 15 Wh/km.
        var mixed = Self.ride(at: Self.date(11, 1, 12), kph: 10, watts: 300, seconds: 600)
        mixed.points += Self.ride(at: Self.date(11, 1, 12, 11), kph: 20, watts: 300, seconds: 600).points
        let bands = Bands.bySpeed([mixed])
        #expect(bands.rated.count == 2)
        #expect(abs((bands.rated[0].whPerKm ?? 0) - 30) < 0.5)
        #expect(abs((bands.rated[1].whPerKm ?? 0) - 15) < 0.5)
        #expect(bands.cheapest?.low == 20)
        // The empty bands between are filled, so time at each speed has no gaps.
        #expect(bands.all.map(\.low) == [10, 12, 14, 16, 18, 20])
        #expect(abs(bands.totalSeconds - 1200) < 2)
    }

    @Test func speedBandsCreditRegenLikeTheRangeEstimate() {
        var ride = Self.ride(at: Self.date(11, 1, 12), kph: 15, watts: 300, seconds: 600)
        for i in ride.points.indices where i.isMultiple(of: 2) { ride.points[i].watts = -200 }
        // Half the time drawing 300 W, half putting back 200 W at a quarter credit.
        #expect(abs((Bands.bySpeed([ride]).rated.first?.whPerKm ?? 0) - (150 - 25) / 15) < 0.3)
    }

    @Test func creepingCountsAsTimeButNotEfficiency() {
        let slow = Self.ride(at: Self.date(11, 1, 12), kph: 3, watts: 200, seconds: 600)
        let brief = Self.ride(at: Self.date(11, 1, 13), kph: 18, watts: 200, seconds: 30)
        let bands = Bands.bySpeed([slow, brief])
        #expect(bands.rated.isEmpty)
        #expect(abs(bands.all[0].seconds - 600) < 1)
    }

    @Test func temperatureBandsUseTheAir() {
        let rides = [4.0, 5.0, 20.0].enumerated().map { i, air -> Ride in
            var r = Self.ride(at: Self.date(11, 1, 9 + i), kph: 15, watts: air < 10 ? 240 : 180, seconds: air < 10 ? 240 : 60)
            r.weather = Weather(temperatureC: air, windKPH: 0, precipitationMM: 0)
            return r
        }
        let bands = Bands.byTemperature(rides)
        #expect(bands.all.map(\.low) == [3, 18])
        #expect(bands.all[0].rides == 2)
        #expect(abs((bands.all[0].whPerKm ?? 0) - 16) < 0.3)
        // The warm ride alone is too little riding to rate.
        #expect(bands.rated.map(\.low) == [3])
    }

    @Test func segmentsSkipPausesInTheRecording() {
        let start = Self.date(11, 1, 12)
        let points = [0.0, 1, 2, 30, 31, 31].map { RidePoint(time: start.addingTimeInterval($0), speedKPH: 10) }
        // The 28 s pause and the duplicate timestamp are left out.
        #expect(points.segments.map(\.seconds) == [1, 1, 1])
        #expect(abs(points.wheelKm - 10 * 3 / 3600) < 1e-9)
    }

    @Test func periodsCountBackFromToday() {
        let rides = [Self.ride(at: Self.date(11, 1, 12), kph: 12), Self.ride(at: Self.date(11, 3, 12), kph: 12)]
        let days = RidePeriod.periods(rides, by: .day, count: 7, through: Self.date(11, 3, 22), calendar: Self.eastern)
        #expect(days.count == 7)
        #expect(days.suffix(3).map(\.rides) == [1, 0, 1])
        #expect(abs(days[4].km - 0.2) < 0.01)
    }

    @Test func clockBucketsByWeekdayAndBlock() {
        // Tuesday Nov 3 at 21:30 and 23:00 share the 21:00 block; Monday 9:00 is its own.
        let rides = [Self.ride(at: Self.date(11, 3, 21, 30), kph: 12), Self.ride(at: Self.date(11, 3, 23), kph: 12),
                     Self.ride(at: Self.date(11, 2, 9), kph: 12)]
        let clock = RideClock(rides: rides, calendar: Self.eastern)
        #expect(clock.cells.count == 56)
        #expect(clock.busiest?.weekday == 3)
        #expect(clock.busiest?.hour == 21)
        #expect(clock.busiest?.rides == 2)
        #expect(clock.cells.first { $0.weekday == 2 && $0.hour == 9 }?.rides == 1)
        #expect(clock.busiestOn(hour: 10)?.weekday == 2)
        #expect(clock.busiestOn(hour: 14) == nil)
    }

    @Test func emptyClockHasNoBusiest() {
        #expect(RideClock(rides: []).busiest == nil)
    }

    @Test func periodsCarryEfficiency() {
        let rides = [Self.ride(at: Self.date(11, 2, 12), kph: 10, watts: 300, seconds: 600)]
        let days = RidePeriod.periods(rides, by: .day, count: 2, through: Self.date(11, 3, 12), calendar: Self.eastern)
        #expect(days[1].whPerKm == nil)
        #expect(abs((days[0].whPerKm ?? 0) - 30) < 0.5)
    }

    @Test func totalsWeightEfficiencyByDistance() {
        let short = Self.ride(at: Self.date(11, 1, 12), kph: 10, watts: 300, seconds: 120)
        let long = Self.ride(at: Self.date(11, 2, 12), kph: 20, watts: 300, seconds: 1200)
        let totals = RideTotals(rides: [short, long])
        #expect(totals.longest?.id == long.id)
        #expect(totals.fastest?.id == long.id)
        let expected = (30 * short.distanceKm + 15 * long.distanceKm) / (short.distanceKm + long.distanceKm)
        #expect(abs((totals.packWhPerKm ?? 0) - expected) < 0.3)
    }
}
