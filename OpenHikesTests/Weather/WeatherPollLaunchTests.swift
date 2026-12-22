//
//  WeatherPollLaunchTests.swift
//  OpenHikesTests
//
//  What a launch does with the weather before anybody has focused anything,
//  driven through the real poll loop (``OpenHikesModel/pollWeather(policy:)``).
//
//  A launch puts the stored reading back on the badge with no subject behind
//  it, and the loop starts with nothing to be about. Its first pass used to
//  treat that as a subject taken away: it cleared the badge and the widget's
//  temperature, and then waited to be told where the hiker had moved to,
//  which a hiker who has not moved may never hear. So a launch
//  drew no weather until a hike was opened.
//
//  What is held here: the stored reading stays where it is, the first fix
//  makes the hiker the subject and asks, whether it is current or a few
//  minutes old, and a recording that began before any fix still takes the old place off the
//  badge.
//
//  The services are the case's own, for the reason the repository's
//  *Deliberate test seams* section gives.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesShared
import SwiftData
import Testing

/// What reached the widget, in order: a temperature, or a `nil` for a clear.
nonisolated private final class LaunchWidgetLog: @unchecked Sendable {
    private let lock = NSLock()
    private var written: [Double?] = []

    var all: [Double?] {
        lock.lock()
        defer { lock.unlock() }
        return written
    }

    private func record(_ write: Double?) {
        lock.lock()
        defer { lock.unlock() }
        written.append(write)
    }

    var seam: WeatherWidgetPublisher.Store {
        WeatherWidgetPublisher.Store(
            load: { nil },
            save: { self.record($0.temperatureCelsius) },
            clear: { self.record(nil) }
        )
    }
}

private extension WeatherPollingPolicy {
    /// The standard policy with a movement floor a case can wait out.
    static let shortFloor = Self(freshnessInterval: 15 * 60, minimumRequestInterval: 1, retryDelays: [5])
}

@MainActor
@Suite("Weather poll launch", .timeLimit(.minutes(1)))
struct WeatherPollLaunchTests {
    private static let lastNightCelsius = 4.0
    /// Three minutes: a move is taken from a position this old, and the
    /// map's own position is not.
    private static let cachedLocationAge: TimeInterval = 180
    /// How many main-actor round trips the loop is given to take its first
    /// passes — see ``letTheLoopStart()``.
    private static let startingRoundTrips = 20

    private let home = CLLocationCoordinate2D(latitude: 47.4979, longitude: 19.0402)
    private let trailhead = CLLocationCoordinate2D(latitude: 47.6300, longitude: 12.8600)
    private let chamonix = WeatherSubject.place(
        CLLocationCoordinate2D(latitude: 45.8326, longitude: 6.8652),
        name: "Chamonix"
    )

    /// What the location manager reads a fix's age by.
    private let clock = TestClock()
    private let forecasts = PromptForecasts()
    private let widget = LaunchWidgetLog()
    private let store: WeatherReadingStore
    private let manager: WeatherManager
    private let model: OpenHikesModel
    private let container: ModelContainer
    private let sandbox: TileSandbox

    init() throws {
        let defaults = try #require(UserDefaults(suiteName: "weather-launch-\(UUID().uuidString)"))
        store = WeatherReadingStore(defaults: defaults)
        manager = WeatherManager(
            store: store,
            widgetPublisher: WeatherWidgetPublisher(reload: { /* no widget to redraw */ }, store: widget.seam),
            readings: forecasts
        )
        container = try Fixture.modelContainer()
        sandbox = TileSandbox()
        model = OpenHikesModel(
            container: container,
            backgroundTracker: BackgroundTrailTracker(
                container: container,
                monitor: StubLocationMonitor(),
                defaults: defaults
            ),
            autoSaveController: AutoSaveController(store: sandbox.store, drainInterval: nil),
            hikeRecorder: HikeRecorder(container: container),
            locationManager: LocationManager(manager: DormantLocationSource(), clock: clock.read),
            weatherManager: manager,
            defaults: defaults
        )
    }

    /// Last night's reading about `subject`, stored as a launch finds it and
    /// put back on the badge as a launch puts it.
    private func restoreLastNight(about subject: WeatherSubject) -> WeatherSnapshot {
        let lastNight = WeatherSnapshot(
            symbolName: "moon.fill",
            temperature: Measurement(value: Self.lastNightCelsius, unit: UnitTemperature.celsius),
            conditionDescription: "Clear",
            capturedAt: Date(timeIntervalSinceNow: -8 * 3600),
            conditions: .preview
        )
        store.save(snapshot: lastNight, subject: subject)
        manager.restoreLastReading()
        return lastNight
    }

    /// A fix at `coordinate`, taken `age` seconds ago, delivered as Core
    /// Location delivers one.
    private func deliverFix(
        at coordinate: CLLocationCoordinate2D,
        accuracy: CLLocationAccuracy = 10,
        age: TimeInterval = 0
    ) {
        let fix = CLLocation(
            coordinate: coordinate,
            altitude: 0,
            horizontalAccuracy: accuracy,
            verticalAccuracy: -1,
            course: -1,
            speed: -1,
            timestamp: clock.now.addingTimeInterval(-age)
        )
        model.locationManager.locationManager(CLLocationManager(), didUpdateLocations: [fix])
    }

    /// What Core Location hands over as it starts: where the system last knew
    /// the hiker to be, minutes ago.
    private func deliverCachedLocation(at coordinate: CLLocationCoordinate2D) {
        deliverFix(at: coordinate, accuracy: 1000, age: Self.cachedLocationAge)
    }

    /// Whether the badge draws a reading about `subject`.
    private func isReading(_ subject: WeatherSubject) -> Bool {
        manager.state.snapshot != nil && manager.state.subject == subject
    }

    /// Hands the loop the main actor until it has taken what each of its
    /// streams says first.
    ///
    /// Barriers rather than a condition, because the pass being waited for
    /// has no effect to name once it is right: leaving the badge alone is the
    /// behaviour. Too few would only cost a case its point, never its result,
    /// and before the fix these were enough to find the badge cleared.
    private func letTheLoopStart() async {
        for _ in 0..<Self.startingRoundTrips { await settleDelegateHop() }
    }

    private func end(_ poll: Task<Void, Never>) async {
        poll.cancel()
        await poll.value
    }

    @Test("a launch nobody has focused keeps the stored reading on the badge and the widget")
    func theStoredReadingStays() async {
        #expect(model.weatherFocus.subject == nil, "precondition: a launch starts with nothing focused")
        let lastNight = restoreLastNight(about: .me(home))
        let poll = Task { await model.pollWeather() }

        await letTheLoopStart()

        await manager.settleWidgetPublishing()
        #expect(manager.state == .reading(lastNight, subject: .me(home)))
        #expect(widget.all == [Self.lastNightCelsius], "put back once, and never cleared")
        await end(poll)
    }

    @Test("the first fix of a launch makes the hiker the subject, and asks about where they are")
    func theFirstFixAsksAboutHere() async {
        _ = restoreLastNight(about: chamonix)
        let poll = Task { await model.pollWeather() }
        await letTheLoopStart()

        deliverFix(at: trailhead)

        await settleDelegateHop(until: "today's reading about the hiker is on the badge") {
            manager.state.subject == .me(trailhead)
                && manager.state.snapshot?.temperature.value == PromptForecasts.celsius
        }
        await manager.settleWidgetPublishing()
        #expect(forecasts.timesAsked(about: trailhead) == 1)
        #expect(!widget.all.contains(nil), "the widget kept a temperature throughout")
        #expect(widget.all.last == PromptForecasts.celsius)
        await end(poll)
    }

    /// The other way to have no subject, which must still clear the badge:
    /// see ``WeatherFocus/pinToHiker(at:)``.
    @Test("a recording that began before any fix takes the old place off the badge")
    func aRecordingWithNoFixClearsTheBadge() async {
        _ = restoreLastNight(about: chamonix)
        model.weatherFocus.pinToHiker(at: nil)
        let poll = Task { await model.pollWeather() }

        await settleDelegateHop(until: "the badge has stopped drawing the searched place") {
            manager.state == .idle
        }

        // And the recording's first fix is the hiker's weather.
        deliverFix(at: trailhead)
        await settleDelegateHop(until: "the recording's reading is on the badge") {
            manager.state.subject == .me(trailhead) && manager.state.snapshot != nil
        }
        await end(poll)
    }

    /// The pin changes what an empty focus means without changing the
    /// subject, so the loop has to hear the pin itself.
    @Test("a recording that begins before any fix, with the poll running, takes the old place off the badge")
    func aRecordingStartedWithNoFixClearsTheBadge() async {
        _ = restoreLastNight(about: chamonix)
        let poll = Task { await model.pollWeather() }
        await letTheLoopStart()
        #expect(manager.state.subject == chamonix, "precondition: the launch kept the stored reading")

        model.weatherFocus.pinToHiker(at: nil)

        await settleDelegateHop(until: "the badge has stopped drawing the searched place") {
            manager.state == .idle
        }
        await end(poll)
    }

    /// Core Location starts with where the system last knew the hiker to be,
    /// and its request is just answered when they are next seen to have moved.
    @Test("a cached position is asked about, and the next move supersedes it once the floor lets it ask")
    func theNextMoveSupersedesACachedLocation() async {
        let poll = Task { await model.pollWeather(policy: .shortFloor) }
        await letTheLoopStart()
        deliverCachedLocation(at: home)
        await settleDelegateHop(until: "the cached location's reading is on the badge") { isReading(.me(home)) }
        #expect(model.locationManager.coordinate == nil, "and the map was not told of a position that old")

        clock.advance(by: LocationManager.moveInterval - Self.cachedLocationAge)
        deliverFix(at: trailhead)

        await settleDelegateHop(until: "the hiker's own position was asked about") {
            forecasts.timesAsked(about: trailhead) == 1
        }
        #expect(manager.state.subject == .me(trailhead))
        await end(poll)
    }

    /// The other order. The older position is not news of where they are.
    @Test("a cached position that arrives after the first fix moves nothing")
    func aCachedLocationAfterTheFirstFixMovesNothing() async {
        let poll = Task { await model.pollWeather(policy: .shortFloor) }
        await letTheLoopStart()
        deliverFix(at: trailhead)
        await settleDelegateHop(until: "the hiker's reading is on the badge") { isReading(.me(trailhead)) }

        deliverCachedLocation(at: home)

        // Barriers, for the reason `letTheLoopStart()` gives: a delivery
        // that moves nothing leaves nothing to wait for.
        await letTheLoopStart()
        #expect(model.weatherFocus.subject == .me(trailhead))
        #expect(forecasts.timesAsked(about: home) == 0)
        await end(poll)
    }
}
