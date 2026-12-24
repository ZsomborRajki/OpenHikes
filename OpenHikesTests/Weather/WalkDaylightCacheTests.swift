//
//  WalkDaylightCacheTests.swift
//  OpenHikesTests
//
//  A walk's dusk comes from the cached readings, not from the badge. A
//  cached forecast stays where it was read even when its subject moves: the
//  badge follows the focus immediately, and the walk must measure proximity
//  to the reading's source until a new forecast actually arrives. And the
//  badge moving to a distant trail leaves the walked trail's reading in the
//  cache, still the walk's. Of a reading's week, the light is that of the day
//  the walk is on, never of the day the reading was taken on.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import Testing

@Suite("Walk daylight from cached readings")
struct WalkDaylightCacheTests {
    private static let noon = Date(timeIntervalSince1970: 1_780_000_000)
    private static let walkedID = UUID()
    private static let budapest = CLLocationCoordinate2D(latitude: 47.4979, longitude: 19.0402)
    private static let vienna = CLLocationCoordinate2D(latitude: 48.2082, longitude: 16.3738)
    private static let daylight = WeatherDaylight(civilDusk: noon.addingTimeInterval(8 * 3600))
    private static let snapshot = reading(capturedAt: noon, daylight: daylight)

    /// `daylight` is that of the reading's one day, and `nil` for no day.
    private static func reading(capturedAt: Date, daylight: WeatherDaylight?) -> WeatherSnapshot {
        reading(
            capturedAt: capturedAt,
            days: daylight.map { [day(from: capturedAt.addingTimeInterval(-12 * 3600), dusk: $0.civilDusk)] } ?? []
        )
    }

    private static func reading(capturedAt: Date, days: [WeatherDaySummary]) -> WeatherSnapshot {
        WeatherSnapshot(
            symbolName: "sun.max.fill",
            temperature: Measurement(value: 12, unit: UnitTemperature.celsius),
            conditionDescription: "Clear",
            capturedAt: capturedAt,
            conditions: .preview,
            days: days
        )
    }

    private static func day(from start: Date, dusk: Date?) -> WeatherDaySummary {
        WeatherDaySummary(
            date: start,
            symbolName: "sun.max.fill",
            highTemperature: Measurement(value: 16, unit: UnitTemperature.celsius),
            lowTemperature: Measurement(value: 4, unit: UnitTemperature.celsius),
            precipitationChance: 0,
            civilDusk: dusk
        )
    }

    @Test("moving focus does not move a cached or restored reading", arguments: [false, true], [false, true])
    func movingFocusKeepsTheReadingsLocation(isTrail: Bool, restored: Bool) {
        let subject: WeatherSubject = isTrail
            ? .trail(Self.vienna, hikeID: UUID(), name: "Elsewhere")
            : .me(Self.vienna)
        let manager: WeatherManager
        if restored {
            let defaults = Scratch.defaults()
            let store = WeatherReadingStore(defaults: defaults)
            store.save(snapshot: Self.snapshot, subject: subject)
            manager = WeatherManager(store: store, widgetPublisher: .inert)
            manager.restoreLastReading()
        } else {
            manager = WeatherManager(widgetPublisher: .inert)
            manager.applyUITestSnapshot(Self.snapshot, subject: subject)
        }

        // A pending request, or another focus while offline, keeps the old
        // forecast on the badge. Neither is a reading at the new coordinate.
        for willRequest in [true, false] {
            manager.focus(on: subject.moved(to: Self.budapest), willRequest: willRequest)
            #expect(manager.current == Self.snapshot)
            #expect(manager.daylight(forWalkOn: Self.walkedID, at: Self.budapest, asOf: Self.noon) == nil)
            #expect(manager.daylight(forWalkOn: Self.walkedID, at: Self.vienna, asOf: Self.noon) == Self.daylight)
        }

        // Only an arriving reading supplies daylight at the new position.
        manager.applyUITestSnapshot(Self.snapshot, subject: subject.moved(to: Self.budapest))
        #expect(manager.daylight(forWalkOn: Self.walkedID, at: Self.budapest, asOf: Self.noon) == Self.daylight)
    }

    @Test("a deferred restore keeps the source of a reading that arrived first")
    func restoreKeepsAnArrivedReading() {
        let defaults = Scratch.defaults()
        let store = WeatherReadingStore(defaults: defaults)
        store.save(snapshot: Self.snapshot, subject: .me(Self.vienna))
        let manager = WeatherManager(store: store, widgetPublisher: .inert)
        manager.applyUITestSnapshot(Self.snapshot, subject: .me(Self.budapest))

        manager.restoreLastReading()

        #expect(manager.daylight(forWalkOn: Self.walkedID, at: Self.budapest, asOf: Self.noon) == Self.daylight)
        #expect(manager.daylight(forWalkOn: Self.walkedID, at: Self.vienna, asOf: Self.noon) == nil)
        manager.focus(on: .me(Self.budapest), willRequest: false)
        #expect(manager.daylight(forWalkOn: Self.walkedID, at: Self.budapest, asOf: Self.noon) == Self.daylight)
    }

    /// The badge follows browsing; the walk does not. A trail opened in
    /// another country takes the badge, and the walked trail's reading is
    /// still the walk's.
    @Test("the walked trail's cached reading counts while the badge shows a distant trail")
    func theWalkedTrailCountsWhileBrowsing() {
        let manager = WeatherManager(widgetPublisher: .inert)
        let walked = WeatherSubject.trail(Self.budapest, hikeID: Self.walkedID, name: "Ridge Loop")
        let browsed = WeatherSubject.trail(Self.vienna, hikeID: UUID(), name: "Wienerwald")
        let browsedLight = WeatherDaylight(civilDusk: Self.noon.addingTimeInterval(9 * 3600))
        manager.applyUITestSnapshot(Self.snapshot, subject: walked)
        manager.applyUITestSnapshot(Self.reading(capturedAt: Self.noon, daylight: browsedLight), subject: browsed)

        #expect(manager.state.subject == browsed)
        #expect(manager.daylight(forWalkOn: Self.walkedID, at: Self.budapest, asOf: Self.noon) == Self.daylight)
    }

    /// The cache is ordered by use, not by age: going back to a trail last
    /// read yesterday puts yesterday's reading — and its dusk — on the badge
    /// until the fetch lands, and the hiker's reading from this morning is
    /// the better answer meanwhile.
    @Test("the newest reading about the walk wins over the most recently used")
    func theNewestReadingWins() {
        let manager = WeatherManager(widgetPublisher: .inert)
        let walked = WeatherSubject.trail(Self.budapest, hikeID: Self.walkedID, name: "Ridge Loop")
        let yesterday = Self.noon.addingTimeInterval(-24 * 3600)
        // It has a day for this morning too, with a dusk of its own.
        let dusks = [-16, 9].map { Self.noon.addingTimeInterval($0 * 3600) }
        let week = dusks.map { Self.day(from: $0.addingTimeInterval(-20 * 3600), dusk: $0) }
        manager.applyUITestSnapshot(Self.reading(capturedAt: yesterday, days: week), subject: walked)
        manager.applyUITestSnapshot(Self.snapshot, subject: .me(Self.budapest))
        manager.focus(on: walked, willRequest: true)

        #expect(manager.state.subject == walked)
        #expect(manager.daylight(forWalkOn: Self.walkedID, at: Self.budapest, asOf: Self.noon) == Self.daylight)
    }

    /// A reading taken after the last day of its forecast keeps no day, so it
    /// has no dusk to give, and must not hide the dusk another one has.
    @Test("a reading with no day has no dusk, and an older one still answers")
    func aReadingWithNoDayIsPassedOver() {
        let manager = WeatherManager(widgetPublisher: .inert)
        let walked = WeatherSubject.trail(Self.budapest, hikeID: Self.walkedID, name: "Ridge Loop")
        let later = Self.noon.addingTimeInterval(3600)
        manager.applyUITestSnapshot(Self.reading(capturedAt: later, daylight: nil), subject: walked)
        #expect(manager.daylight(forWalkOn: Self.walkedID, at: Self.budapest, asOf: Self.noon) == nil)

        manager.applyUITestSnapshot(Self.snapshot, subject: .me(Self.budapest))
        #expect(manager.daylight(forWalkOn: Self.walkedID, at: Self.budapest, asOf: Self.noon) == Self.daylight)
    }

    @Test("with nothing cached there is no daylight")
    func nothingCachedNoDaylight() {
        let manager = WeatherManager(widgetPublisher: .inert)
        manager.focus(on: .trail(Self.budapest, hikeID: Self.walkedID, name: "Ridge Loop"), willRequest: true)

        #expect(manager.daylight(forWalkOn: Self.walkedID, at: Self.budapest, asOf: Self.noon) == nil)
    }
}

// MARK: - The day the walk is on

extension WalkDaylightCacheTests {
    /// A week of days, each from midnight in `zone`, whose dusk comes at 20:00
    /// there and a minute earlier each day, so that a dusk names its day.
    private struct Week {
        let calendar: Calendar
        let first: Date

        init(in zone: String) throws {
            calendar = WeatherForecastDay.calendar(in: try #require(TimeZone(identifier: zone)))
            first = calendar.startOfDay(for: WalkDaylightCacheTests.noon)
        }

        func time(day: Int, hour: Int, minute: Int = 0) throws -> Date {
            try #require(calendar.date(byAdding: DateComponents(day: day, hour: hour, minute: minute), to: first))
        }

        func dusk(on day: Int) throws -> Date {
            try time(day: day, hour: 20, minute: -day)
        }

        /// The days from `day` on, `count` of them, the ones in `polar` with
        /// no dusk.
        func days(from day: Int = 0, count: Int = WeatherDailyPolicy.horizon, polar: Set<Int> = []) throws
            -> [WeatherDaySummary] {
            try (day..<(day + count)).map { day in
                WalkDaylightCacheTests.day(
                    from: try time(day: day, hour: 0),
                    dusk: polar.contains(day) ? nil : try dusk(on: day)
                )
            }
        }
    }

    /// A trailhead with no signal, and a reading from 21:30 the evening before
    /// or from days ago. The day is the trailhead's, whatever zone the phone
    /// is in.
    @Test("an old reading gives the dusk of the day the walk is on", arguments: [
        (day: 0, hour: 21, minute: 40),
        (day: 0, hour: 23, minute: 59),
        (day: 1, hour: 0, minute: 0),
        (day: 1, hour: 10, minute: 0),
        (day: 2, hour: 10, minute: 0),
        (day: 6, hour: 23, minute: 59),
    ], ["Europe/Budapest", "Asia/Tokyo", "America/Los_Angeles"])
    func theDayInProgressCounts(asked: (day: Int, hour: Int, minute: Int), zone: String) throws {
        let week = try Week(in: zone)
        let manager = WeatherManager(widgetPublisher: .inert)
        manager.applyUITestSnapshot(
            Self.reading(capturedAt: try week.time(day: 0, hour: 21, minute: 30), days: try week.days()),
            subject: .me(Self.budapest)
        )

        let light = manager.daylight(
            forWalkOn: Self.walkedID,
            at: Self.budapest,
            asOf: try week.time(day: asked.day, hour: asked.hour, minute: asked.minute)
        )
        #expect(light?.civilDusk == (try week.dusk(on: asked.day)))
    }

    @Test("a reading whose days are all over has no dusk, and an older one with days left still answers")
    func aReadingWithNoDayLeftIsPassedOver() throws {
        let week = try Week(in: "Europe/Budapest")
        let manager = WeatherManager(widgetPublisher: .inert)
        let morning = try week.time(day: 2, hour: 10)
        let ended = Self.reading(capturedAt: try week.time(day: 1, hour: 21), days: try week.days(from: 1, count: 1))
        manager.applyUITestSnapshot(
            ended,
            subject: .trail(Self.budapest, hikeID: Self.walkedID, name: "Ridge Loop")
        )
        #expect(manager.daylight(forWalkOn: Self.walkedID, at: Self.budapest, asOf: morning) == nil)

        let older = Self.reading(capturedAt: try week.time(day: 0, hour: 21), days: try week.days())
        manager.applyUITestSnapshot(older, subject: .me(Self.budapest))
        let light = manager.daylight(forWalkOn: Self.walkedID, at: Self.budapest, asOf: morning)
        #expect(light?.civilDusk == (try week.dusk(on: 2)))
    }

    /// A fix is matched a moment after it was taken, and a refresh can land
    /// between the two.
    @Test("a reading that begins after the fix does not hide the one that covers it")
    func aReadingFromAfterTheFixIsPassedOver() throws {
        let week = try Week(in: "Europe/Budapest")
        let manager = WeatherManager(widgetPublisher: .inert)
        let evening = Self.reading(capturedAt: try week.time(day: 0, hour: 21), days: try week.days())
        manager.applyUITestSnapshot(evening, subject: .me(Self.budapest))
        let midnight = try week.time(day: 1, hour: 0)
        manager.applyUITestSnapshot(
            Self.reading(capturedAt: midnight, days: try week.days(from: 1)),
            subject: .trail(Self.budapest, hikeID: Self.walkedID, name: "Ridge Loop")
        )

        let fix = try week.time(day: 0, hour: 23, minute: 59)
        let light = manager.daylight(forWalkOn: Self.walkedID, at: Self.budapest, asOf: fix)
        #expect(light?.civilDusk == (try week.dusk(on: 0)))
    }

    /// Round midsummer in southern Finland the light goes at half past
    /// midnight. The new day has begun, and its own dusk is a day away.
    @Test("a dusk after midnight counts until it has passed", arguments: [
        (minute: 10, day: 0),
        (minute: 30, day: 1),
    ])
    func aDuskAfterMidnightCounts(asked: (minute: Int, day: Int)) throws {
        let week = try Week(in: "Europe/Helsinki")
        let dusks = try (0...1).map { try week.time(day: $0 + 1, hour: 0, minute: 25) }
        let days = try dusks.indices.map { Self.day(from: try week.time(day: $0, hour: 0), dusk: dusks[$0]) }
        let manager = WeatherManager(widgetPublisher: .inert)
        manager.applyUITestSnapshot(
            Self.reading(capturedAt: try week.time(day: 0, hour: 21), days: days),
            subject: .me(Self.budapest)
        )

        let now = try week.time(day: 1, hour: 0, minute: asked.minute)
        let light = manager.daylight(forWalkOn: Self.walkedID, at: Self.budapest, asOf: now)
        #expect(light?.civilDusk == dusks[asked.day])
    }

    /// Under the midnight sun or in the polar night a day has no dusk. That is
    /// its answer, and neither the next day nor an older reading gives another.
    @Test("a day with no dusk has none to give")
    func aPolarDayHasNoDusk() throws {
        let week = try Week(in: "Europe/Oslo")
        let manager = WeatherManager(widgetPublisher: .inert)
        let older = Self.reading(capturedAt: try week.time(day: 0, hour: 9), days: try week.days())
        manager.applyUITestSnapshot(older, subject: .me(Self.budapest))
        let polar = Self.reading(capturedAt: try week.time(day: 0, hour: 21), days: try week.days(polar: [1]))
        manager.applyUITestSnapshot(
            polar,
            subject: .trail(Self.budapest, hikeID: Self.walkedID, name: "Ridge Loop")
        )

        let morning = try week.time(day: 1, hour: 10)
        let light = try #require(manager.daylight(forWalkOn: Self.walkedID, at: Self.budapest, asOf: morning))
        #expect(light.civilDusk == nil)
    }
}
