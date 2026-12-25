//
//  HikeMapCardTests.swift
//  OpenHikesTests
//
//  When the *Offline tiles* row measures a hike's saved tiles, and which bodies
//  that runs. A size that is up is told by the next one waiting out the quiet
//  period: with none up, tiles are measured at once.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import SwiftUI
import Testing

@MainActor
@Suite("Hike map card", .timeLimit(.minutes(1)))
struct HikeMapCardTests {
    private let container: ModelContainer
    private let hike: Hike
    private let screen: Screen
    private let clock = CommunitySearchClock()
    private let measurements = Measurements()
    private let sandbox = TileSandbox()

    init() throws {
        container = try Fixture.modelContainer()
        hike = Fixture.hike(in: container.mainContext) { $0.autoSavedTileKeys = ["first"] }
        screen = Screen(hike: hike)
    }

    private func host() throws -> HostedWindow {
        try HostedWindow(
            ScreenProbe(
                screen: screen,
                autoSave: AutoSaveController(store: sandbox.store, drainInterval: nil),
                settings: StoredSettings(defaults: Scratch.defaults()),
                clock: clock,
                measurements: measurements
            )
            .modelContainer(container)
        )
    }

    /// The card with the size of the hike's first tile up.
    private func hostMeasured() async throws -> HostedWindow {
        let window = try host()
        await window.settle(until: "the first tile is measured") { measurements.answered == 1 }
        window.render()
        return window
    }

    private func settleWait(in window: HostedWindow) async {
        await window.settle(until: "a change waits out the quiet period") { clock.pendingWaits == 1 }
    }

    @Test("a measured size runs nothing of the screen the card is on")
    func aSizeLeavesTheScreenAlone() async throws {
        measurements.gate.close()
        let window = try host()
        defer { window.dismiss() }
        await window.settle(until: "the first tile is being measured") { measurements.gate.isHolding }
        let before = screen.passes.count
        #expect(before > 0, "precondition: the probe rendered at all")

        measurements.gate.open()
        await window.settle(until: "the first tile is measured") { measurements.answered == 1 }
        hike.autoSavedTileKeys.append("second")
        await settleWait(in: window)

        #expect(measurements.asked.count == 1, "the size is up")
        #expect(screen.passes.count == before)
    }

    @Test("a run of saved tiles is measured once, when it has been quiet")
    func aRunIsOneMeasurement() async throws {
        let window = try await hostMeasured()
        defer { window.dismiss() }

        hike.autoSavedTileKeys.append("second")
        await settleWait(in: window)
        clock.advance(by: .seconds(3))
        hike.autoSavedTileKeys.append("third")
        await settleWait(in: window)
        clock.advance(by: .seconds(3))
        await settleWait(in: window)
        #expect(measurements.asked.count == 1, "the third tile began the quiet period again")

        clock.advance(by: .seconds(2))
        await window.settle(until: "the run is measured") { measurements.answered == 2 }
        #expect(measurements.asked.last == ["first", "second", "third"])
    }

    @Test("tiles saved before a push over the screen and after Back are measured")
    func aPushAndBackStillMeasures() async throws {
        let window = try await hostMeasured()
        defer { window.dismiss() }
        hike.autoSavedTileKeys.append("second")
        await settleWait(in: window)

        screen.path = ["pushed"]
        await window.settle(until: "the push has ended the wait") { clock.pendingWaits == 0 }
        screen.path = []
        await settleWait(in: window)
        clock.advance(by: .seconds(5))
        await window.settle(until: "both tiles are measured") { measurements.answered == 2 }
        #expect(measurements.asked.last == ["first", "second"])

        hike.autoSavedTileKeys.append("third")
        await settleWait(in: window)
        clock.advance(by: .seconds(5))
        await window.settle(until: "a tile saved since is measured too") { measurements.answered == 3 }
        #expect(measurements.asked.last == ["first", "second", "third"])
    }

    @Test("the size of deleted tiles is not kept for the next one saved, however late it comes")
    func aDeletionForgetsTheSize() async throws {
        measurements.gate.close()
        let window = try host()
        defer { window.dismiss() }
        await window.settle(until: "the first tile is being measured") { measurements.gate.isHolding }

        hike.autoSavedTileKeys.removeAll()
        window.render()
        measurements.gate.open()
        await window.settle(until: "the measurement of the deleted tile ends") { measurements.answered == 1 }

        hike.autoSavedTileKeys.append("second")
        await window.settle(until: "the next tile is measured at once") { measurements.answered == 2 }
        #expect(measurements.asked.last == ["second"])
    }

    /// As a widget's tap on another hike does it: see `MapSheet`'s
    /// `communityHikeDestination(_:)`.
    @Test("another hike shown in this one's place is measured at once, with as many tiles too")
    func anotherHikeIsMeasured() async throws {
        let window = try await hostMeasured()
        defer { window.dismiss() }

        screen.hike = Fixture.hike(in: container.mainContext) { $0.autoSavedTileKeys = ["other"] }
        await window.settle(until: "the other hike's tile is measured") { measurements.answered == 2 }
        #expect(measurements.asked.last == ["other"])
    }

    @Test("a hike deleted while a change waits is measured no more")
    func aDeletedHikeIsLeftAlone() async throws {
        let window = try await hostMeasured()
        defer { window.dismiss() }
        hike.autoSavedTileKeys.append("second")
        await settleWait(in: window)

        hike.deleteLocalState()
        container.mainContext.delete(hike)
        try container.mainContext.save()
        // As the pop draws the screen once more.
        screen.map = .browsedOnly
        await window.settle(until: "the wait has ended with the row") { clock.pendingWaits == 0 }
        #expect(measurements.asked.count == 1)
    }
}

/// What was asked to be measured. Each answer is the row's before anything
/// else runs on the main actor.
@MainActor
private final class Measurements {
    let gate = TestGate(isOpen: true)
    private(set) var asked: [[String]] = []
    private(set) var answered = 0

    func measure(_ keys: [String]) async -> Int64 {
        asked.append(keys)
        await gate.wait()
        answered += 1
        return Int64(keys.count)
    }
}

@Observable
private final class Screen {
    var hike: Hike
    var map = HikeMapCard.MapKind.downloadable
    var path: [String] = []
    @ObservationIgnored let passes = BodyCounter()

    init(hike: Hike) { self.hike = hike }
}

/// The card on a screen in a navigation stack, as `HikeDetailView` has it.
private struct ScreenProbe: View {
    @Bindable var screen: Screen
    let autoSave: AutoSaveController
    let settings: StoredSettings
    let clock: CommunitySearchClock
    let measurements: Measurements

    var body: some View {
        screen.passes.record()
        return NavigationStack(path: $screen.path) {
            HikeMapCard(
                hike: screen.hike,
                autoSave: autoSave,
                settings: settings,
                map: screen.map,
                deleteStoredTiles: { /* never tapped */ },
                clock: clock,
                measure: measurements.measure
            )
            .navigationDestination(for: String.self) { Text(verbatim: $0) }
        }
    }
}
