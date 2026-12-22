//
//  WatchStoppedWalkTests.swift
//  OpenHikesSharedTests
//

import Foundation
@testable import OpenHikesShared
import Testing

@Suite("Watch stopped walk")
struct WatchStoppedWalkTests {
    @Test("A refused write keeps the walk, and a retry queues that same walk exactly once")
    func refusedWriteIsRetried() async {
        let queue = Queue(refusing: 1)
        let walk = Fixture.walk()

        let stopped = await WatchStoppedWalk.settle(walk, writing: queue.enqueue)
        #expect(stopped == .unsaved(walk))
        #expect(queue.walks.isEmpty)

        // Storage recovers, and the hiker presses Retry.
        let retried = await WatchStoppedWalk.settle(walk, writing: queue.enqueue)

        #expect(retried == .saved(walk))
        #expect(queue.walks.map(\.sessionID) == [Fixture.sessionID])
        #expect(queue.walks.first?.fixes == walk.fixes)
        #expect(queue.attempts == 2)
    }

    @Test("A retry that is refused again still holds the walk")
    func refusedRetryStillHolds() async {
        let queue = Queue(refusing: 2)
        _ = await WatchStoppedWalk.settle(Fixture.walk(), writing: queue.enqueue)
        let retried = await WatchStoppedWalk.settle(Fixture.walk(), writing: queue.enqueue)

        #expect(retried == .unsaved(Fixture.walk()))
        #expect(queue.attempts == 2)
        #expect(queue.walks.isEmpty)
    }

    @Test("A written walk is saved, and a recording with no walk writes nothing")
    func onlyAWalkIsWritten() async {
        let queue = Queue(refusing: 0)
        let saved = await WatchStoppedWalk.settle(Fixture.walk(), writing: queue.enqueue)
        let tooShort = await WatchStoppedWalk.settle(nil, writing: queue.enqueue)

        #expect(saved == .saved(Fixture.walk()))
        #expect(tooShort == .tooShort)
        // Nothing to write is not a write.
        #expect(queue.attempts == 1)
    }

    /// A disk queue that refuses its first `refusing` writes, keyed by session
    /// the way `WatchStore` names its files.
    private final class Queue {
        private var refusalsLeft: Int
        private(set) var attempts = 0
        private var stored: [UUID: WatchRecordedWalk] = [:]

        init(refusing refusals: Int) { refusalsLeft = refusals }

        var walks: [WatchRecordedWalk] { Array(stored.values) }

        func enqueue(_ walk: WatchRecordedWalk) -> Bool {
            attempts += 1
            guard refusalsLeft == 0 else {
                refusalsLeft -= 1
                return false
            }
            stored[walk.sessionID] = walk
            return true
        }
    }

    private enum Fixture {
        static let start = Date(timeIntervalSince1970: 1_700_000_000)
        static let sessionID = UUID(uuidString: "44444444-4444-4444-4444-444444444444") ?? UUID()

        static func walk() -> WatchRecordedWalk {
            let fixes = (0..<3).map { step in
                WatchFixFixture.walkingNorth(step: step, at: start.addingTimeInterval(Double(step) * 8))
            }
            return WatchRecordedWalk(
                sessionID: sessionID,
                startedAt: start,
                endedAt: start.addingTimeInterval(16),
                distanceMeters: 22,
                activeSeconds: 16,
                fixes: fixes
            )
        }
    }
}
