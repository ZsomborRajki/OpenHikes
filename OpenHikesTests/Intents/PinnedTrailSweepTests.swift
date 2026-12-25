//
//  PinnedTrailSweepTests.swift
//  OpenHikesTests
//
//  What the launch sweep does with each answer about what is pinned, and about
//  whether a pinned hike still exists. The answers and every write are
//  injected, for the reasons `SharedHikeCatalogPublisher.PinnedTrailSweep`
//  gives. `PinnedTrailSweepTests+Store.swift` drives the same sweep through the
//  real read, writer and App Group files.
//

import Foundation
@testable import OpenHikes
import Synchronization
import Testing

@Suite("Pinned trail sweep")
struct PinnedTrailSweepTests {
    /// What the sweep asked of the App Group, one entry per call.
    nonisolated struct Writes: Equatable, Sendable {
        var published: [UUID] = []
        var keptSnapshots: [Set<UUID>] = []
        var keptBasemaps: [Set<UUID>] = []
        var reloads = 0
    }

    nonisolated final class WriteLog: Sendable {
        private let writes = Mutex(Writes())

        var recorded: Writes { writes.withLock { $0 } }

        func record(_ change: @Sendable (inout Writes) -> Void) {
            writes.withLock { change(&$0) }
        }
    }

    /// - Parameters:
    ///   - gone: the pins whose hike the store no longer holds, which
    ///     publication answers by letting their files go.
    ///   - missing: the pins with no snapshot until the sweep publishes one.
    ///   - whenAsked: runs before the sweep hears what is pinned.
    static func sweep(
        answering answer: PinnedTrails,
        selected: Set<UUID>,
        into log: WriteLog,
        gone: Set<UUID> = [],
        missing: Set<UUID> = [],
        whenAsked: @escaping @Sendable () async -> Void = { /* Most sweeps are not held. */ }
    ) -> SharedHikeCatalogPublisher.PinnedTrailSweep {
        SharedHikeCatalogPublisher.PinnedTrailSweep(
            pinnedTrails: {
                await whenAsked()
                return answer
            },
            selectedHikeIDs: { selected },
            hasTrailSnapshot: { !missing.contains($0) || log.recorded.published.contains($0) },
            publishTrail: { hikeID in
                guard !gone.contains(hikeID) else { return .discard }
                log.record { $0.published.append(hikeID) }
                return .keep
            },
            pruneTrailSnapshots: { kept in log.record { $0.keptSnapshots.append(kept) } },
            pruneBasemaps: { kept in log.record { $0.keptBasemaps.append(kept) } },
            reloadWidgets: { log.record { $0.reloads += 1 } }
        )
    }

    @Test("when WidgetKit cannot say what is pinned, nothing is published or pruned")
    func unknownPinsTouchNothing() async {
        let log = WriteLog()

        await SharedHikeCatalogPublisher.publishPinnedTrails(
            Self.sweep(answering: .unknown, selected: [UUID()], into: log)
        )

        #expect(log.recorded == Writes())
    }

    @Test("with nothing pinned, only the selected trail's snapshot and map are kept")
    func noPinsKeepOnlyTheSelection() async {
        let selected = UUID()
        let log = WriteLog()

        await SharedHikeCatalogPublisher.publishPinnedTrails(
            Self.sweep(answering: .known([]), selected: [selected], into: log)
        )

        #expect(log.recorded == Writes(keptSnapshots: [[selected]], keptBasemaps: [[selected]]))
    }

    @Test("a pinned trail is published and kept beside the selected one")
    func pinnedTrailsArePublishedAndKept() async {
        let pinned = UUID()
        let selected = UUID()
        let log = WriteLog()

        await SharedHikeCatalogPublisher.publishPinnedTrails(
            Self.sweep(answering: .known([pinned]), selected: [selected], into: log)
        )

        #expect(
            log.recorded == Writes(
                published: [pinned],
                keptSnapshots: [[pinned, selected]],
                keptBasemaps: [[pinned, selected]]
            )
        )
    }

    @Test("a pinned hike that is gone loses its snapshot and map, and the widgets redraw")
    func goneHikesLoseTheirFiles() async {
        let gone = UUID()
        let pinned = UUID()
        let selected = UUID()
        let log = WriteLog()

        await SharedHikeCatalogPublisher.publishPinnedTrails(
            Self.sweep(answering: .known([gone, pinned]), selected: [selected], into: log, gone: [gone])
        )

        #expect(
            log.recorded == Writes(
                published: [pinned],
                keptSnapshots: [[pinned, selected]],
                keptBasemaps: [[pinned, selected]],
                reloads: 1
            )
        )
    }

    @Test("a pinned hike that is gone goes even when it is also the selection")
    func aGoneSelectionGoesToo() async {
        let gone = UUID()
        let log = WriteLog()

        await SharedHikeCatalogPublisher.publishPinnedTrails(
            Self.sweep(answering: .known([gone]), selected: [gone], into: log, gone: [gone])
        )

        #expect(log.recorded == Writes(keptSnapshots: [[]], keptBasemaps: [[]], reloads: 1))
    }

    /// The widget's own next reload can be six hours away, and a map that asks
    /// for one needs the network.
    @Test("a launch that files a pinned trail for the first time has the widgets redraw")
    func aFirstSnapshotRedraws() async {
        let pinned = UUID()
        let log = WriteLog()

        await SharedHikeCatalogPublisher.publishPinnedTrails(
            Self.sweep(answering: .known([pinned]), selected: [], into: log, missing: [pinned])
        )

        #expect(
            log.recorded == Writes(
                published: [pinned],
                keptSnapshots: [[pinned]],
                keptBasemaps: [[pinned]],
                reloads: 1
            )
        )
    }

    // MARK: Coming to the front

    @Test("coming to the front publishes only the pins that have no snapshot, and prunes nothing")
    func newPinsArePublished() async {
        let filed = UUID()
        let new = UUID()
        let log = WriteLog()

        await SharedHikeCatalogPublisher.publishNewPins(
            Self.sweep(answering: .known([filed, new]), selected: [], into: log, missing: [new])
        )

        #expect(log.recorded == Writes(published: [new], reloads: 1))
    }

    @Test("coming to the front does nothing with every pin filed, with none, or with no answer", arguments: [
        PinnedTrails.known([UUID(), UUID()]), .known([]), .unknown,
    ])
    func nothingNewDoesNothing(answer: PinnedTrails) async {
        let log = WriteLog()

        await SharedHikeCatalogPublisher.publishNewPins(Self.sweep(answering: answer, selected: [], into: log))

        #expect(log.recorded == Writes())
    }

    @Test("coming to the front leaves a pin whose hike is gone to the launch")
    func aGonePinIsLeftToTheLaunch() async {
        let gone = UUID()
        let log = WriteLog()

        await SharedHikeCatalogPublisher.publishNewPins(
            Self.sweep(answering: .known([gone]), selected: [], into: log, gone: [gone], missing: [gone])
        )

        #expect(log.recorded == Writes())
    }
}
