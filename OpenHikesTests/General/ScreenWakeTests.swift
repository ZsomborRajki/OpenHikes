//
//  ScreenWakeTests.swift
//  OpenHikesTests
//
//  When the display is kept on, and that it is given back. Either going wrong
//  is silent in the field: a screen that locks over the map, or one that never
//  does.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import SwiftUI
import Testing

@MainActor
@Suite("Screen wake")
struct ScreenWakeTests {
    private final class IdleTimer: IdleTimerSetting {
        private(set) var writes: [Bool] = []
        var isIdleTimerDisabled = false {
            didSet { writes.append(isIdleTimerDisabled) }
        }
    }

    @Observable
    final class SceneState {
        var phase: ScenePhase = .active
    }

    /// The view under a phase the suite sets, in place of the window's.
    private struct Root: View {
        let scene: SceneState
        let wake: ScreenWake

        var body: some View {
            wake.environment(\.scenePhase, scene.phase)
        }
    }

    private let container: ModelContainer
    private let defaults = Scratch.defaults()
    private let clock = TestClock()
    private let source = StubRecordingLocationSource()
    private let recorder: HikeRecorder
    private let walk: TrailWalkSession
    private let scene = SceneState()
    private let idleTimer = IdleTimer()

    init() throws {
        container = try Fixture.modelContainer()
        recorder = Fixture.recorder(in: container, source: source, clock: clock)
        walk = TrailWalkSession(context: ModelContext(container), clock: clock.read)
    }

    private var isUnderWay: Bool { ScreenWake.isUnderWay(recorder: recorder, walk: walk) }

    private func host() throws -> HostedWindow {
        let wake = ScreenWake(
            recorder: recorder,
            walk: walk,
            settings: StoredSettings(defaults: defaults),
            idleTimer: idleTimer
        )
        return try HostedWindow(Root(scene: scene, wake: wake))
    }

    private func turnSwitch(on isOn: Bool) {
        defaults.set(isOn, forKey: SettingsSwitch.keepScreenAwake.key)
    }

    /// Written out rather than parameterized, because no combination may keep
    /// the display on for a hiker who did not ask for it.
    @Test("All three answers have to agree")
    func policyTruthTable() {
        #expect(holds(enabled: true, underWay: true, foreground: true))
        #expect(!holds(enabled: false, underWay: true, foreground: true))
        #expect(!holds(enabled: true, underWay: false, foreground: true))
        #expect(!holds(enabled: true, underWay: true, foreground: false))
        #expect(!holds(enabled: false, underWay: false, foreground: true))
        #expect(!holds(enabled: false, underWay: true, foreground: false))
        #expect(!holds(enabled: true, underWay: false, foreground: false))
        #expect(!holds(enabled: false, underWay: false, foreground: false))
    }

    private func holds(enabled: Bool, underWay: Bool, foreground: Bool) -> Bool {
        ScreenWakePolicy.holdsDisplay(enabled: enabled, isUnderWay: underWay, isForeground: foreground)
    }

    @Test("The switch is off until it is asked for, and answers during a recording")
    func switchDecides() async throws {
        await recorder.start()
        let window = try host()
        defer { window.dismiss() }
        await window.settle(until: "the view has answered") { !idleTimer.writes.isEmpty }
        #expect(idleTimer.writes == [false], "nobody has turned the switch on")

        turnSwitch(on: true)
        await window.settle(until: "the display is kept on") { idleTimer.isIdleTimerDisabled }

        turnSwitch(on: false)
        await window.settle(until: "the display is given back") { !idleTimer.isIdleTimerDisabled }
    }

    @Test("A recording keeps the display on through a pause, and gives it back when it ends")
    func recordingHoldsUntilItEnds() async throws {
        turnSwitch(on: true)
        let window = try host()
        defer { window.dismiss() }
        await window.settle(until: "the view has answered") { !idleTimer.writes.isEmpty }
        #expect(idleTimer.writes == [false], "nothing is under way")

        await recorder.start()
        await window.settle(until: "the display is kept on") { idleTimer.isIdleTimerDisabled }

        recorder.pause()
        #expect(recorder.phase == .paused)
        #expect(isUnderWay)
        window.render()
        #expect(idleTimer.isIdleTimerDisabled)
        #expect(idleTimer.writes.filter(\.self).count == 1)

        await recorder.discard()
        await window.settle(until: "the display is given back") { !idleTimer.isIdleTimerDisabled }
    }

    @Test("A walk keeps the display on through a pause, and gives it back when it ends")
    func walkHoldsUntilItEnds() async throws {
        turnSwitch(on: true)
        let window = try host()
        defer { window.dismiss() }

        let hike = Fixture.hike(in: walk.context)
        #expect(walk.start(hike: hike, profile: RouteProfile(route: hike.route)))
        await window.settle(until: "the display is kept on") { idleTimer.isIdleTimerDisabled }

        #expect(walk.pause())
        #expect(isUnderWay)
        window.render()
        #expect(idleTimer.isIdleTimerDisabled)
        #expect(idleTimer.writes.filter(\.self).count == 1)

        walk.end()
        await window.settle(until: "the display is given back") { !idleTimer.isIdleTimerDisabled }
    }

    @Test("The display is given back as the app leaves the front, and kept on again as it returns", arguments: [
        ScenePhase.inactive,
        .background,
    ])
    func followsTheApp(away: ScenePhase) async throws {
        turnSwitch(on: true)
        await recorder.start()
        let window = try host()
        defer { window.dismiss() }
        await window.settle(until: "the display is kept on") { idleTimer.isIdleTimerDisabled }

        scene.phase = away
        await window.settle(until: "the display is given back") { !idleTimer.isIdleTimerDisabled }

        scene.phase = .active
        await window.settle(until: "the display is kept on again") { idleTimer.isIdleTimerDisabled }
    }

    @Test("A recording that failed is under way until the hiker has dealt with it")
    func failedRecording() async {
        await recorder.start()
        recorder.fail(.storage)
        #expect(isUnderWay)

        await recorder.discard()
        recorder.fail(.locationDenied)
        #expect(!isUnderWay, "a Start that was refused has no recording")
    }

    @Test("Looking for a journal at launch does not hold the display")
    func recovery() async throws {
        turnSwitch(on: true)
        recorder.phase = .recovering
        let window = try host()
        defer { window.dismiss() }
        await window.settle(until: "the view has answered") { !idleTimer.writes.isEmpty }
        #expect(idleTimer.writes == [false])
        recorder.sessionStartedAt = clock.now
        await window.settle(until: "a recovered journal holds the display") { idleTimer.isIdleTimerDisabled }
    }

    @Test("A journal that could not be read is no recording under way")
    func unreadableJournal() {
        recorder.phase = .unreadableJournal()
        #expect(recorder.isActive, "precondition: the recorder counts it")
        #expect(!isUnderWay)
    }

    @Test("A fix on a recording wakes nothing")
    func recordingFixesWakeNothing() async throws {
        turnSwitch(on: true)
        await recorder.start()
        source.walk(clock)
        let window = try host()
        defer { window.dismiss() }
        await window.settle(until: "the display is kept on") { idleTimer.isIdleTimerDisabled }
        let writes = idleTimer.writes
        let reads = ObservationCounter { _ = isUnderWay }
        let points = ObservationCounter { _ = recorder.stats.pointCount }
        await reads.settle()

        clock.advance(by: 60)
        source.walk(clock)
        await reads.settle()

        #expect(points.count >= 1, "precondition: the walk went on")
        #expect(reads.count == 0)
        window.render()
        #expect(idleTimer.writes == writes)
    }

    @Test("A fix on a walk wakes nothing")
    func walkFixesWakeNothing() async throws {
        turnSwitch(on: true)
        let hike = Fixture.hike(in: walk.context)
        let profile = RouteProfile(route: hike.route)
        walk.start(hike: hike, profile: profile)
        let window = try host()
        defer { window.dismiss() }
        await window.settle(until: "the display is kept on") { idleTimer.isIdleTimerDisabled }
        let writes = idleTimer.writes
        let reads = ObservationCounter { _ = isUnderWay }
        await reads.settle()
        let covered = walk.coveredFraction

        for index in 0...3 {
            clock.advance(by: 1)
            walk.recordForegroundMatch(hike: hike, profile: profile, distance: profile.distances[index])
        }
        await reads.settle()

        #expect(walk.coveredFraction > covered, "precondition: the walk went on")
        #expect(reads.count == 0)
        window.render()
        #expect(idleTimer.writes == writes)
    }

    /// Two writers would take the display from each other.
    @Test("Nothing else in the app names the idle timer")
    func oneWriter() throws {
        var files: [String] = []
        for folder in ["OpenHikes", "OpenHikesShared/Sources", "OpenHikesData/Sources"] {
            let sources = try #require(FileManager.default.enumerator(
                at: StringCatalogTests.sourceRoot.appending(path: folder),
                includingPropertiesForKeys: nil
            ))
            for case let file as URL in sources where file.pathExtension == "swift" {
                guard try String(contentsOf: file, encoding: .utf8).contains("isIdleTimerDisabled") else { continue }
                files.append(file.lastPathComponent)
            }
        }
        #expect(files == ["ScreenWake.swift"])
        let root = StringCatalogTests.sourceRoot.appending(path: "OpenHikes/App/Navigation/OpenHikesView.swift")
        #expect(try String(contentsOf: root, encoding: .utf8).contains("ScreenWake("))
    }
}
