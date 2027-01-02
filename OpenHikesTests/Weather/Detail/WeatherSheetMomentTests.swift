//
//  WeatherSheetMomentTests.swift
//  OpenHikesTests
//
//  The open weather sheet's clock: what it moves, and when it stands still.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import SwiftUI
import Testing
import UIKit

@MainActor
@Suite("Weather sheet moment", .timeLimit(.minutes(1)))
struct WeatherSheetMomentTests {
    private static let opened = Date(timeIntervalSinceReferenceDate: 1_000_000)
    private static let minute: TimeInterval = 60

    /// The time, and a tick that lands when a test says.
    private final class Watch {
        var time = WeatherSheetMomentTests.opened
        /// How often the clock has begun to wait: once a run, and once a tick.
        private(set) var waits = 0
        private var waiting: AsyncStream<Void>.Continuation?

        var isWaiting: Bool { waiting != nil }

        func waitForTick() async {
            let (ticks, continuation) = AsyncStream<Void>.makeStream()
            waiting = continuation
            waits += 1
            let wait = waits
            for await _ in ticks { break }
            // A run that was replaced must not clear the wait of the next.
            if wait == waits { waiting = nil }
        }

        func tick() { waiting?.yield() }
    }

    @Observable
    final class Phone {
        var phase: ScenePhase

        init(_ phase: ScenePhase) { self.phase = phase }
    }

    /// A page under a phase the suite sets, in place of the window's.
    private struct OnPhone<Content: View>: View {
        let phone: Phone
        @ViewBuilder let content: Content

        var body: some View {
            content.environment(\.scenePhase, phone.phase)
        }
    }

    private static func moment(_ watch: Watch) -> WeatherSheetMoment {
        WeatherSheetMoment(clock: { watch.time }, waitForTick: { await watch.waitForTick() })
    }

    private static func page(_ manager: WeatherManager, _ moment: WeatherSheetMoment) -> WeatherDetailPage {
        WeatherDetailPage(
            weather: manager,
            placeName: nil,
            eyebrow: nil,
            clock: WeatherForecastClock(),
            marks: nil,
            moment: moment
        )
    }

    private static func manager() -> WeatherManager {
        let manager = WeatherManager(widgetPublisher: .inert)
        show(.clear(celsius: 12, takenAt: opened), in: manager)
        return manager
    }

    private static func show(_ reading: WeatherSnapshot, in manager: WeatherManager) {
        manager.applyUITestSnapshot(
            reading,
            subject: .me(CLLocationCoordinate2D(latitude: 48.2082, longitude: 16.3738))
        )
    }

    private static func contentHeight(in view: UIView) -> CGFloat {
        if let scroll = view as? UIScrollView { return scroll.contentSize.height }
        return view.subviews.lazy.map { contentHeight(in: $0) }.first { $0 > 0 } ?? 0
    }

    /// The note under a stale reading is the one thing the passing of time
    /// adds to this page, and it makes the page taller.
    @Test("an open sheet follows the clock with no new reading")
    func openSheetFollowsTheClock() async throws {
        let watch = Watch()
        let moment = Self.moment(watch)
        let window = try HostedWindow(OnPhone(phone: Phone(.active)) {
            Self.page(Self.manager(), moment)
        })
        defer { window.dismiss() }
        await window.settle(until: "the page is up and its clock waits") {
            watch.isWaiting && Self.contentHeight(in: window.window) > 0
        }
        let fresh = Self.contentHeight(in: window.window)

        watch.time = Self.opened.addingTimeInterval(WeatherPollingPolicy.standard.stalenessInterval)
        watch.tick()
        await window.settle(until: "the page says that the reading is old") {
            Self.contentHeight(in: window.window) > fresh
        }
    }

    @Test("nothing ticks behind the app, and coming back catches up at once")
    func clockStandsStillBehindTheApp() async throws {
        let watch = Watch()
        let moment = Self.moment(watch)
        let phone = Phone(.active)
        let window = try HostedWindow(OnPhone(phone: phone) { Color.clear.runsWeatherMoment(moment, reading: nil) })
        defer { window.dismiss() }
        await window.settle(until: "the clock waits for its tick") { watch.isWaiting }

        watch.time = Self.opened.addingTimeInterval(Self.minute)
        phone.phase = .background
        await window.settle(until: "the clock has stopped") { !watch.isWaiting }
        #expect(moment.now == Self.opened)

        phone.phase = .active
        await window.settle(until: "the clock has caught up") { moment.now == watch.time && watch.isWaiting }
        #expect(watch.waits == 2, "it ran once before and once after, and never in between")
    }

    @Test("a reading that lands is drawn at the time it lands, not at the last tick's")
    func newReadingMovesTheClock() async throws {
        let watch = Watch()
        let moment = Self.moment(watch)
        let manager = Self.manager()
        let window = try HostedWindow(OnPhone(phone: Phone(.active)) { Self.page(manager, moment) })
        defer { window.dismiss() }
        await window.settle(until: "the clock waits for its tick") { watch.isWaiting }

        watch.time = Self.opened.addingTimeInterval(Self.minute / 2)
        Self.show(.clear(celsius: 14, takenAt: watch.time), in: manager)
        await window.settle(until: "the clock has moved on without a tick") { moment.now == watch.time }
    }

    @Test("a tick does not draw the whole page again")
    func tickLeavesThePageAlone() async {
        let watch = Watch()
        let moment = Self.moment(watch)
        let page = Self.page(Self.manager(), moment)
        let pageCounter = ObservationCounter { _ = page.body }
        let leafCounter = ObservationCounter { _ = WeatherAtMoment(moment: moment) { _ in EmptyView() }.body }

        let clock = Task { await moment.run() }
        defer { clock.cancel() }
        await settleDelegateHop(until: "the clock waits for its tick") { watch.isWaiting }
        watch.time = Self.opened.addingTimeInterval(Self.minute)
        watch.tick()
        await settleDelegateHop(until: "the leaf is drawn again") { leafCounter.count == 1 }
        await pageCounter.settle()

        #expect(pageCounter.count == 0)
    }
}
