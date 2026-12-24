//
//  StubTrailStopGround.swift
//  OpenHikesTests
//
//  The app's own map data about a spot, as a suite says it is: the place
//  beside it, the path under it and its height — see ``TrailStopGround``,
//  which reads the real squares and which no suite may reach.
//
//  Behind a lock rather than an actor, so a settle condition, which is
//  synchronous, can read how often each question was asked.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import Synchronization

nonisolated final class StubTrailStopGround: TrailStopGroundReading, Sendable {
    private struct Answers {
        var place: String?
        var trail: TrailStopTrail
        var height: Double?
        var heightsByLatitude: [Double: Double] = [:]
        var trailAsks = 0
        var heightAsks = 0
        var trailGate: TestGate?
    }

    private let answers: Mutex<Answers>

    /// - Parameters:
    ///   - trail: what the graph says of every spot. A graph that was read
    ///     and holds no named way, unless a suite says otherwise.
    ///   - height: every spot's height, where no latitude has one of its own.
    init(place: String? = nil, trail: TrailStopTrail = .unnamed, height: Double? = nil) {
        answers = Mutex(Answers(place: place, trail: trail, height: height))
    }

    @concurrent
    func placeName(near _: CLLocationCoordinate2D) async -> String? {
        answers.withLock(\.place)
    }

    @concurrent
    func trail(at _: CLLocationCoordinate2D) async -> TrailStopTrail {
        let (trail, gate) = answers.withLock { answers in
            answers.trailAsks += 1
            return (answers.trail, answers.trailGate)
        }
        await gate?.wait()
        return trail
    }

    @concurrent
    func height(at coordinate: CLLocationCoordinate2D) async -> Double? {
        answers.withLock { answers in
            answers.heightAsks += 1
            return answers.heightsByLatitude[coordinate.latitude] ?? answers.height
        }
    }

    var trailAsks: Int { answers.withLock(\.trailAsks) }
    var heightAsks: Int { answers.withLock(\.heightAsks) }

    /// The graph under a spot arriving, or turning out to hold a name.
    func setTrail(_ trail: TrailStopTrail) {
        answers.withLock { $0.trail = trail }
    }

    /// Holds the next question about a path until the gate is opened. Its answer
    /// is what the graph said as it was asked.
    func holdTrail(at gate: TestGate) {
        answers.withLock { $0.trailGate = gate }
    }

    /// A height for the spots on one line of latitude, so two stops of one
    /// test can stand at different heights.
    func setHeight(_ height: Double, atLatitude latitude: Double) {
        answers.withLock { $0.heightsByLatitude[latitude] = height }
    }
}
