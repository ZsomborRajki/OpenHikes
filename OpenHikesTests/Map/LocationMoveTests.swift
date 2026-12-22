//
//  LocationMoveTests.swift
//  OpenHikesTests
//
//  Which fixes ``LocationManager`` counts as the hiker having moved: the
//  coarse value the weather poll wakes on and a followed walk is handed.
//

import CoreLocation
@testable import OpenHikes
import OpenHikesData
import Testing

@Suite("Location moves")
struct LocationMoveTests {
    /// What the manager handed over, in order.
    private final class Moves {
        private(set) var all: [CLLocation] = []

        func record(_ location: CLLocation) { all.append(location) }
    }

    private static let metersPerDegree = 111_320.0

    private let clock = TestClock()
    private let manager: LocationManager
    private let moves = Moves()

    init() {
        manager = LocationManager(manager: DormantLocationSource(), clock: clock.read)
        manager.didMove = moves.record
    }

    /// Delivers a fix `north` metres up from where the suite starts, taken
    /// `age` seconds ago.
    @discardableResult private func deliver(north: Double, age: TimeInterval = 0) -> CLLocation {
        let fix = CLLocation(
            coordinate: CLLocationCoordinate2D(latitude: 47.63 + north / Self.metersPerDegree, longitude: 12.86),
            altitude: 0,
            horizontalAccuracy: 10,
            verticalAccuracy: -1,
            course: -1,
            speed: -1,
            timestamp: clock.now.addingTimeInterval(-age)
        )
        manager.locationManager(CLLocationManager(), didUpdateLocations: [fix])
        return fix
    }

    private func leaveAndReturn() {
        manager.stop()
        manager.resume()
    }

    @Test("the first fix is a move, handed over as it was taken")
    func theFirstFixIsAMove() {
        #expect(manager.lastMove == nil)

        let fix = deliver(north: 0)

        #expect(manager.lastMove === fix)
        #expect(moves.all == [fix])
    }

    @Test("short of the distance, or of the time, is not a move, and past both is")
    func aMoveNeedsBothTheDistanceAndTheTime() {
        let first = deliver(north: 0)

        // A car: far enough, and too soon.
        clock.advance(by: LocationManager.moveInterval - 1)
        deliver(north: 5000)
        #expect(manager.lastMove === first)

        // A rest: long enough, and hardly anywhere.
        clock.advance(by: 600)
        deliver(north: LocationManager.moveMeters - 10)
        #expect(manager.lastMove === first)

        clock.advance(by: 20)
        let moved = deliver(north: LocationManager.moveMeters + 10)
        #expect(moves.all == [first, moved])
    }

    /// Measured from the last move, not from the last fix: 25 m at a time,
    /// no fix is ever far from the one before it.
    @Test("a walk of short steps is a move once they add up, and close enough together for a walk to count")
    func shortStepsAddUp() {
        for step in 0...40 {
            deliver(north: Double(step) * 25)
            clock.advance(by: 20)
        }

        #expect(moves.all.count == 3)
        for (from, to) in zip(moves.all, moves.all.dropFirst()) {
            #expect(to.distance(from: from) < TrailWalkPolicy.gapBoundMeters)
        }
    }

    @Test("the first fix after a return to the app is a move wherever it is, and only the first")
    func theFirstFixAfterAReturnIsAMove() {
        let first = deliver(north: 0)
        clock.advance(by: 30)

        leaveAndReturn()
        let back = deliver(north: 5)
        clock.advance(by: 10)
        deliver(north: 30)

        #expect(moves.all == [first, back])
    }

    @Test("a fix that lands while the app is away is no move")
    func nothingMovesInTheBackground() {
        manager.stop()

        deliver(north: 0)

        #expect(moves.all.isEmpty)
    }

    /// The forecast can use a position from minutes ago. Nothing that reads
    /// where the hiker stands may see it.
    @Test("a move is taken from a position minutes old, which the map is never shown")
    func aCachedPositionIsAMoveAndNothingElse() {
        let cached = deliver(north: 0, age: LocationFixPolicy.backgroundMaximumAge - 1)

        #expect(manager.lastMove === cached)
        #expect(manager.coordinate == nil)
        #expect(!manager.hasFix)
        #expect(manager.routeFix(maximumHorizontalAccuracy: 100) == nil)
    }

    @Test("a position too old even for a move is refused")
    func aStalePositionIsNoMove() {
        deliver(north: 0, age: LocationFixPolicy.backgroundMaximumAge + 1)

        #expect(manager.lastMove == nil)
    }

    /// Core Location starts each time with the last position it had.
    @Test("a position older than one already taken is no move, after a return either")
    func anOlderPositionIsNoMove() {
        let first = deliver(north: 0)
        clock.advance(by: 100)
        deliver(north: 125)
        clock.advance(by: 30)

        leaveAndReturn()
        deliver(north: 60, age: 60)
        #expect(moves.all == [first])

        let back = deliver(north: 150)
        #expect(moves.all == [first, back], "and it did not use up the return")
    }

    @Test("a fix that is no move wakes nothing that observes the moves")
    func ordinaryFixesWakeNothing() async {
        deliver(north: 0)
        let counter = ObservationCounter { _ = manager.lastMove }
        await counter.settle()

        for step in 1...5 {
            clock.advance(by: 20)
            deliver(north: Double(step) * 25)
        }
        await counter.settle()
        #expect(counter.count == 0)

        clock.advance(by: LocationManager.moveInterval)
        deliver(north: 1000)
        await counter.settle()
        #expect(counter.count == 1, "and a move does")
    }
}
