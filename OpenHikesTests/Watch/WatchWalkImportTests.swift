//
//  WatchWalkImportTests.swift
//  OpenHikesTests
//
//  What a walk from the watch becomes, and what a second copy of it does not.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import OpenHikesShared
import RealModule
import SwiftData
import Testing

@Suite("Walks arriving from the watch")
struct WatchWalkImportTests {
    @Test("a walk becomes a hike carrying the watch's own session")
    func aWalkBecomesAHike() async throws {
        let container = try Fixture.modelContainer()
        let walk = Fixture.walk()

        let outcome = await WatchWalkImport.store(walk, in: container)

        let hikeID = try #require(outcome.importedHikeID)
        let context = ModelContext(container)
        let saved = try Fixture.hike(hikeID, in: context)
        let hike = try #require(saved)
        #expect(hike.route.count == walk.fixes.count)
        #expect(hike.watchSessionID == walk.sessionID)
        #expect(hike.date == walk.startedAt)
        // Its clock, first fix to last, on the row (#1025): five fixes eight
        // seconds apart.
        #expect(hike.durationSeconds == 32)
        #expect(outcome.deservesReceipt)

        // Its own recorded walk, in the same save, as a recording on the
        // phone leaves (#1780): the whole line, measured from it.
        let walks = try Fixture.walks(in: container)
        #expect(walks.count == 1)
        let recorded = try #require(walks.first)
        #expect(recorded.hikeID == hikeID)
        #expect(recorded.endReason == .recorded)
        #expect(recorded.hike?.id == hikeID)
        #expect(recorded.routeDistanceMeters.isApproximatelyEqual(to: hike.distanceMeters, absoluteTolerance: 1e-9))
        #expect(recorded.coveredFraction.isApproximatelyEqual(to: 1, absoluteTolerance: 1e-9))
        #expect(recorded.activeSeconds == 32)
        #expect(recorded.startedAt == walk.startedAt)
        #expect(recorded.endedAt == walk.endedAt)
        #expect(recorded.isAlong(revision: TrailWalkRecord.routeRevision(of: hike.route)))
    }

    @Test("the same walk arriving twice is recognised rather than duplicated")
    func arrivingTwiceKeepsOneHike() async throws {
        let container = try Fixture.modelContainer()
        let walk = Fixture.walk()

        let first = await WatchWalkImport.store(walk, in: container)
        let second = await WatchWalkImport.store(walk, in: container)

        let hikeID = try #require(first.importedHikeID)
        #expect(second == .alreadyImported(hikeID))
        // And it still earns a receipt, which is the half that matters: a walk
        // this phone already has is a walk the watch is done with, and
        // withholding the receipt would leave it offering the transfer
        // forever.
        #expect(second.deservesReceipt)
        #expect(try Fixture.hikeCount(in: container) == 1)
        #expect(try Fixture.walks(in: container).count == 1)
    }

    @Test("a walk with one fix is a place rather than a walk, and is refused")
    func oneFixIsRefused() async throws {
        let container = try Fixture.modelContainer()
        let walk = Fixture.walk(fixCount: 1)

        let outcome = await WatchWalkImport.store(walk, in: container)

        #expect(outcome == .refused(.tooShort))
        // A receipt all the same: no arrival of this walk will be longer, and
        // without one the watch would offer it for good.
        #expect(outcome.deservesReceipt)
        #expect(try Fixture.hikeCount(in: container) == 0)
    }

    /// Two fixes, and the one leg between them is a pause: no distance and no
    /// line, which saved was a hike the map drew nothing of. A watch build
    /// from before #1973 queued such a walk, and still offers it after the
    /// update, so it is let go with a receipt rather than kept waiting.
    @Test("a walk whose only leg is a pause is refused, and let go")
    func aPausedLegIsRefused() async throws {
        let container = try Fixture.modelContainer()
        let walk = Fixture.pausedWalk(walkedAfter: 0)

        let outcome = await WatchWalkImport.store(walk, in: container)

        #expect(outcome == .refused(.tooShort))
        #expect(outcome.deservesReceipt)
        #expect(try Fixture.hikeCount(in: container) == 0)
    }

    /// An earlier build of this app saved such a walk, and the receipt never
    /// reached the watch, which offers it again after the update.
    @Test("a walk whose only leg is a pause, saved by an earlier build, is let go and left alone")
    func aPausedLegSavedEarlierIsLetGo() async throws {
        let container = try Fixture.modelContainer()
        let walk = Fixture.pausedWalk(walkedAfter: 0)
        let context = ModelContext(container)
        let earlier = Hike(
            title: "Watch Hike",
            distanceMeters: 0,
            date: walk.startedAt,
            tintHex: Hike.randomTintHex(),
            route: walk.fixes.map { RouteCoordinate(latitude: $0.latitude, longitude: $0.longitude) }
        )
        context.insert(earlier)
        try HikeLocalState.forHike(earlier.id, in: context).watchSessionID = walk.sessionID
        try context.save()

        let outcome = await WatchWalkImport.store(walk, in: container)

        #expect(outcome.deservesReceipt)
        #expect(try Fixture.hikeCount(in: container) == 1)
        let kept = try Fixture.hike(earlier.id, in: ModelContext(container))
        #expect(kept?.route.count == 2, "the hike it became stays as it is")
    }

    @Test("a store that refuses the save leaves nothing behind and earns no receipt")
    func aRefusedSaveKeepsTheWalkOnTheWatch() async throws {
        let container = try Fixture.modelContainer()
        let walk = Fixture.walk()

        let outcome = await WatchWalkImport.store(walk, in: container) { _ in
            throw Fixture.RefusedSave()
        }

        #expect(outcome == .refused(.notSaved))
        // The whole point of the failure: the watch is never told to let go.
        #expect(!outcome.deservesReceipt)
        #expect(try Fixture.hikeCount(in: container) == 0)
        #expect(try Fixture.walks(in: container).isEmpty)
    }

    @Test(
        "a redelivery whose ledger read fails is refused rather than saved again",
        arguments: Fixture.LedgerRead.allCases
    )
    func aFailedLedgerReadIsNotAMiss(failing read: Fixture.LedgerRead) async throws {
        let container = try Fixture.modelContainer()
        let walk = Fixture.walk()
        let first = await WatchWalkImport.store(walk, in: container)
        let hikeID = try #require(first.importedHikeID)

        let second = await WatchWalkImport.store(
            walk,
            in: container,
            ledger: Fixture.ledger(failing: read)
        )

        // A read that failed is not a read that found nothing: the walk may
        // well be here already, so it is refused, and the save that would
        // otherwise follow is never reached.
        #expect(second == .refused(.notSaved))
        #expect(!second.deservesReceipt)
        #expect(try Fixture.hikeCount(in: container) == 1)

        // The control: once the store reads again, the same walk is
        // recognised, and earns the receipt that lets the watch let go.
        let third = await WatchWalkImport.store(walk, in: container)
        #expect(third == .alreadyImported(hikeID))
        #expect(try Fixture.hikeCount(in: container) == 1)
    }

    @Test("a walk whose session cannot be written down is refused rather than saved without it")
    func aFailedSessionWriteKeepsTheWalkOnTheWatch() async throws {
        let container = try Fixture.modelContainer()
        let walk = Fixture.walk()

        let first = await HikeLocalState.$lookupFault.withValue(.init(Fixture.RefusedSave())) {
            // The ledger's reads fetch for themselves and pass the fault, so
            // it reaches only the write of the session.
            await WatchWalkImport.store(walk, in: container)
        }

        // Saved without its session, the walk would earn a receipt that, if
        // lost, brings it back as a second hike. Refused, it stays queued.
        #expect(first == .refused(.notSaved))
        #expect(!first.deservesReceipt)
        #expect(try Fixture.hikeCount(in: container) == 0)
        // Nor its recorded walk, which goes in the same save or not at all.
        #expect(try Fixture.walks(in: container).isEmpty)

        let second = await WatchWalkImport.store(walk, in: container)
        let hikeID = try #require(second.importedHikeID)
        let third = await WatchWalkImport.store(walk, in: container)
        #expect(third == .alreadyImported(hikeID))
        #expect(try Fixture.hikeCount(in: container) == 1)
        #expect(try Fixture.walks(in: container).map(\.hikeID) == [hikeID])
    }

    /// The first copy was missing when the walk came again, as while signed out
    /// of iCloud, so there are two rows for the one session.
    @Test("a walk saved twice is known by the copy that is here")
    func theCopyThatIsHereAnswersForTheWalk() async throws {
        let container = try Fixture.modelContainer()
        let walk = Fixture.walk()
        let context = ModelContext(container)
        let missing = UUID()
        let kept = Hike(title: "Watch Hike", distanceMeters: 44, route: [])
        for id in [missing, kept.id] {
            try HikeLocalState.forHike(id, in: context).watchSessionID = walk.sessionID
            try context.save()
        }
        context.insert(kept)
        try context.save()
        var ledger = WatchWalkImport.Ledger.store
        #expect(try Set(ledger.recordedHikeIDs(walk.sessionID, context)) == [missing, kept.id])
        // A fetch gives them in no order. This is the one that misleads.
        ledger.recordedHikeIDs = { [keptID = kept.id] _, _ in [missing, keptID] }

        let again = await WatchWalkImport.store(walk, in: container, ledger: ledger)

        #expect(again == .alreadyImported(kept.id))
        #expect(try Fixture.hikeCount(in: container) == 1)
    }

    @Test("the ground a pause covered is marked, and is not counted as walked")
    func aPauseIsNotWalked() async throws {
        let container = try Fixture.modelContainer()
        // Two fixes a kilometre apart, the second marked as ending a pause,
        // and a step of about 11 m walked on from it.
        let walk = Fixture.pausedWalk()

        let outcome = await WatchWalkImport.store(walk, in: container)

        let hikeID = try #require(outcome.importedHikeID)
        let context = ModelContext(container)
        let saved = try Fixture.hike(hikeID, in: context)
        let hike = try #require(saved)
        #expect(hike.route.map(\.boundary) == [nil, .paused, nil])
        // The straight line across the pause is roughly 1.1 km, and none of it
        // is the hiker's: only the step walked after it is.
        #expect(hike.distanceMeters > 10)
        #expect(hike.distanceMeters < 12)
    }

    @Test("the saved length is measured from the track, not taken from the watch")
    func theTrackIsWhatIsMeasured() async throws {
        let container = try Fixture.modelContainer()
        // A walk whose reported figure is nonsense, which is the only way to
        // tell the two apart: the fixes are the same either way.
        let walk = Fixture.walk(reportedDistanceMeters: 999_999)

        let outcome = await WatchWalkImport.store(walk, in: container)

        let hikeID = try #require(outcome.importedHikeID)
        let context = ModelContext(container)
        let saved = try Fixture.hike(hikeID, in: context)
        let hike = try #require(saved)
        #expect(hike.distanceMeters < 1000)
    }

    @Test("a walk along a trail is named after it; a free one is named after its day")
    func namingFollowsTheTrail() {
        #expect(
            HikeTitle.watchRecording(trailName: "Rinnkendlsteig", recordedAt: Fixture.start)
                == "Rinnkendlsteig"
        )
        #expect(
            HikeTitle.watchRecording(trailName: nil, recordedAt: Fixture.start)
                .hasPrefix("Watch Hike, ")
        )
        // A name that is only whitespace is no name, which is what
        // `HikeTitle.bounded` already decides for every other name in the app.
        #expect(
            HikeTitle.watchRecording(trailName: "   ", recordedAt: Fixture.start)
                .hasPrefix("Watch Hike, ")
        )
    }

    enum Fixture {
        static let start = Date(timeIntervalSince1970: 1_700_000_000)
        static let latitude = 47.55
        static let longitude = 12.90

        struct RefusedSave: Error {}
        struct RefusedFetch: Error {}

        /// Which of the ledger's two reads a test makes fail.
        enum LedgerRead: CaseIterable, Sendable {
            case sessionLookup
            case hikeLookup
        }

        /// The store's own ledger, with one of its reads refused.
        static func ledger(failing read: LedgerRead) -> WatchWalkImport.Ledger {
            var ledger = WatchWalkImport.Ledger.store
            switch read {
            case .sessionLookup:
                ledger.recordedHikeIDs = { _, _ in throw RefusedFetch() }
            case .hikeLookup:
                ledger.hikeExists = { _, _ in throw RefusedFetch() }
            }
            return ledger
        }

        /// Steps of about 11 m due north, which is a walk rather than wander.
        static func walk(
            fixCount: Int = 5,
            reportedDistanceMeters: Double = 44
        ) -> WatchRecordedWalk {
            let fixes = (0..<fixCount).map { step in
                WatchRecordedFix(
                    latitude: latitude + Double(step) * 0.0001,
                    longitude: longitude,
                    timestamp: start.addingTimeInterval(Double(step) * 8),
                    horizontalAccuracy: 5,
                    elevationMeters: 600 + Double(step)
                )
            }
            return WatchRecordedWalk(
                sessionID: UUID(),
                startedAt: start,
                endedAt: start.addingTimeInterval(Double(max(0, fixCount - 1)) * 8),
                distanceMeters: reportedDistanceMeters,
                activeSeconds: Double(max(0, fixCount - 1)) * 8,
                fixes: fixes
            )
        }

        /// A fix, then one a kilometre north marked as ending a pause, then
        /// `walkedAfter` steps of about 11 m walked on from it.
        static func pausedWalk(walkedAfter: Int = 1, pausedSeconds: TimeInterval = 3600) -> WatchRecordedWalk {
            let walked = (0..<walkedAfter).map { index in
                let step = Double(index + 1)
                return WatchRecordedFix(
                    latitude: latitude + 0.01 + step * 0.0001,
                    longitude: longitude,
                    timestamp: start.addingTimeInterval(pausedSeconds + step * 8),
                    horizontalAccuracy: 5
                )
            }
            return WatchRecordedWalk(
                sessionID: UUID(),
                startedAt: start,
                endedAt: start.addingTimeInterval(pausedSeconds + Double(walkedAfter) * 8),
                distanceMeters: 0,
                activeSeconds: Double(walkedAfter) * 8,
                fixes: [
                    WatchRecordedFix(
                        latitude: latitude,
                        longitude: longitude,
                        timestamp: start,
                        horizontalAccuracy: 5
                    ),
                    WatchRecordedFix(
                        latitude: latitude + 0.01,
                        longitude: longitude,
                        timestamp: start.addingTimeInterval(pausedSeconds),
                        horizontalAccuracy: 5,
                        resumesAfterPause: true
                    ),
                ] + walked
            )
        }

        static func modelContainer() throws -> ModelContainer {
            try ModelContainer.openHikes(isStoredInMemoryOnly: true)
        }

        static func hike(_ id: UUID, in context: ModelContext) throws -> Hike? {
            var descriptor = FetchDescriptor<Hike>(predicate: #Predicate { $0.id == id })
            descriptor.fetchLimit = 1
            return try context.fetch(descriptor).first
        }

        static func hikeCount(in container: ModelContainer) throws -> Int {
            try ModelContext(container).fetchCount(FetchDescriptor<Hike>())
        }

        static func walks(in container: ModelContainer) throws -> [HikeWalk] {
            try ModelContext(container).fetch(FetchDescriptor<HikeWalk>())
        }
    }
}

private extension WatchWalkImportOutcome {
    /// The hike this arrival is about, whichever of the two ways it got there.
    var importedHikeID: UUID? {
        switch self {
        case .imported(let saved): saved.hikeID
        case .alreadyImported(let id): id
        case .deleted, .refused: nil
        }
    }
}
