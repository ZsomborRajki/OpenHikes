//
//  HikeRecorderTests+LiveTrail.swift
//  OpenHikesTests
//
//  How a finished live match is allowed to change what the screen says about
//  the trail underfoot.
//
//  These drive ``HikeRecorder/applyCurrentTrail(_:isCurrent:)`` directly
//  rather than through a recording, and deliberately. The rule is about a
//  *race* — whether fixes arrived while the matcher was working — and
//  provoking that race through delivered fixes would assert a timing rather
//  than the decision the timing feeds. `slowLiveMatchDoesNotStarve` already
//  covers the plumbing that produces the race; this covers what is done with
//  it.
//

import Foundation
@testable import OpenHikes
import RealModule
import Testing

extension HikeRecorderTests {
    private static func trail(_ name: String) -> RecordingTrailContext {
        RecordingTrailContext(name: name, surface: .gravel, difficulty: .hiking)
    }

    @Test("a current match publishes what it found")
    func currentMatchPublishesItsTrail() {
        let recorder = makeRecorder()

        recorder.applyCurrentTrail(Self.trail("Ridge Path"), isCurrent: true)

        #expect(recorder.stats.currentTrail?.name == "Ridge Path")
        #expect(!recorder.stats.isCurrentTrailStale)
    }

    /// The flicker. A live match runs against a snapshot of the window and
    /// fixes keep arriving while it runs, so on any densely-sampled walk the
    /// "is this still current" answer is routinely no — and blanking the
    /// trail on it made the name switch off and on for the length of the
    /// hike. The verdict is kept and marked instead.
    @Test("a match overtaken by newer fixes keeps the trail and marks it")
    func overtakenMatchKeepsTheTrail() {
        let recorder = makeRecorder()
        recorder.applyCurrentTrail(Self.trail("Ridge Path"), isCurrent: true)

        recorder.applyCurrentTrail(nil, isCurrent: false)

        #expect(recorder.stats.currentTrail?.name == "Ridge Path")
        #expect(recorder.stats.isCurrentTrailStale)
    }

    /// Stepping off the path still has to be sayable, which is the reason the
    /// rule is about currency rather than about the verdict being non-nil: a
    /// match that *is* current may clear the trail.
    @Test("a current match that found nothing clears the trail")
    func currentMatchWithNoTrailClearsIt() {
        let recorder = makeRecorder()
        recorder.applyCurrentTrail(Self.trail("Ridge Path"), isCurrent: true)

        recorder.applyCurrentTrail(nil, isCurrent: true)

        #expect(recorder.stats.currentTrail == nil)
        #expect(!recorder.stats.isCurrentTrailStale)
    }

    /// A stale answer beats an older one, and beats none at all — which is
    /// what the first match of a walk that started with fixes already
    /// arriving would otherwise get.
    @Test("a stale match still adopts a trail it found")
    func staleMatchAdoptsWhatItFound() {
        let recorder = makeRecorder()

        recorder.applyCurrentTrail(Self.trail("Ridge Path"), isCurrent: false)

        #expect(recorder.stats.currentTrail?.name == "Ridge Path")
        #expect(recorder.stats.isCurrentTrailStale)
    }

    /// Staleness is a property of the trail on screen, so it cannot outlive
    /// it: a `nil` trail marked stale would dim a line that is not drawn, and
    /// then survive into the next match.
    @Test("an overtaken match with nothing to keep is not marked stale")
    func overtakenMatchWithNothingToKeepIsNotStale() {
        let recorder = makeRecorder()

        recorder.applyCurrentTrail(nil, isCurrent: false)

        #expect(recorder.stats.currentTrail == nil)
        #expect(!recorder.stats.isCurrentTrailStale)
    }

    /// A cancelled match still runs to its end, and the resumed walk can have
    /// begun one of its own by then.
    @Test("a match a pause cancelled changes nothing when it comes back after the resume")
    func aCancelledMatchChangesNothing() async throws {
        let provider = ScriptedTrailGraph(liveMatchingGraph())
        provider.readGate.close()
        defer { provider.readGate.open() }
        let recorder = makeRecorder(trailGraphProvider: provider)
        let cancelled = try await firstMatch(of: recorder, heldAt: provider.readGate)

        recorder.pause()
        clock.advance(by: 60)
        await recorder.resume()
        source.deliver(fix(latitude: 47.6304))

        try await expectNothing(of: cancelled, in: recorder, heldAt: provider.readGate)
        await recorder.discard()
    }

    /// What merging the widget's fixes does. The points are the same, so the
    /// old match would still fit the window.
    @Test("a match out while the line is rebuilt changes nothing when it comes back")
    func aMatchOutAcrossARebuildChangesNothing() async throws {
        let provider = ScriptedTrailGraph(liveMatchingGraph())
        provider.readGate.close()
        defer { provider.readGate.open() }
        let recorder = makeRecorder(trailGraphProvider: provider)
        let cancelled = try await firstMatch(of: recorder, heldAt: provider.readGate)

        recorder.rebuildLiveState(from: recorder.recentFixes.points)

        try await expectNothing(of: cancelled, in: recorder, heldAt: provider.readGate)
        await recorder.discard()
    }

    private func firstMatch(of recorder: HikeRecorder, heldAt gate: TestGate) async throws -> Task<Void, Never> {
        let start = 47.63
        let next = 47.6302
        await recorder.start()
        source.deliver(fix(latitude: start))
        clock.advance(by: 10)
        source.deliver(fix(latitude: next))
        let match = try #require(recorder.liveMatchingTask)
        await settleDelegateHop(until: "the first match to read its graph") { gate.isHolding }
        try #require(gate.isHolding)
        return match
    }

    /// Lets `cancelled` run to its end while the match after it is still out.
    private func expectNothing(
        of cancelled: Task<Void, Never>,
        in recorder: HikeRecorder,
        heldAt gate: TestGate
    ) async throws {
        let current = try #require(recorder.liveMatchingTask)
        try #require(current != cancelled)
        let revision = recorder.trace.revision
        gate.releaseOne()
        await cancelled.value

        #expect(recorder.liveMatchingTask == current, "the match under way can still be cancelled")
        #expect(recorder.trace.revision == revision)
        #expect(recorder.stats.currentTrail == nil)
    }

    /// The seam between the accumulator and the screen. Both figures are
    /// measured and tested one layer down; what this pins is that a running
    /// recording actually publishes them, since ``RecordingStats/update(from:)``
    /// is the only thing carrying either one out of the accumulator.
    @Test("a running recording publishes its moving time and live speed")
    func liveRecordingPublishesSpeedAndMovingTime() async {
        let recorder = makeRecorder()
        await recorder.start()

        // Six minutes north at a walking pace, which is past both the
        // stationary window and the minimum span a live speed needs.
        for step in 0...36 {
            source.deliver(
                fix(latitude: 47.63 + Double(step) * 14 / 111_000)
            )
            clock.advance(by: 10)
        }

        #expect(recorder.stats.movingSeconds > 300)
        #expect(!recorder.stats.isStationary)
        let speed = recorder.stats.recentSpeedMetersPerSecond
        #expect(speed != nil)
        #expect((speed ?? 0).isApproximatelyEqual(to: 1.4, absoluteTolerance: 0.1))
        await recorder.discard()
    }
}
