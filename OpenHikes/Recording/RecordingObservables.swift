//
//  RecordingObservables.swift
//  OpenHikes
//

import Algorithms
import CoreLocation
import DequeModule
import Foundation
import Observation
import OpenHikesData
import OpenHikesShared

@Observable
final class RecordingStats {
    nonisolated deinit { /* intentionally ignored */ }

    var distanceMeters = 0.0
    var pointCount = 0
    var horizontalAccuracy: Double?
    /// The trail under the hiker now, as the live matcher last saw it.
    var currentTrail: RecordingTrailContext?
    /// Whether newer fixes have overtaken the match behind ``currentTrail``.
    /// The trail is kept meanwhile, because fixes routinely arrive while a
    /// match runs, and clearing it would make the name flicker for the whole
    /// hike.
    var isCurrentTrailStale = false
    /// The trail the finished walk mostly followed, written once when the
    /// recording is persisted. `nil` for a walk still in progress.
    var dominantTrailName: String?
    var averageSpeedMetersPerSecond: Double?
    /// Speed over the last few minutes.
    var recentSpeedMetersPerSecond: Double?
    /// Seconds spent walking, by the rule a saved hike's moving time is
    /// measured with.
    var movingSeconds: TimeInterval = 0
    /// Whether the hiker is being treated as stationary, which also stops
    /// distance accumulating.
    var isStationary = false
    /// Metres climbed so far, `nil` until the recording has two trusted
    /// altitudes to subtract.
    var elevationGainMeters: Double?
    /// The segments the walk's pauses have cut it into, the one in progress
    /// last, and none until a pause has. Changes with every fix once there are
    /// any, so it is read only by ``RecordingSegmentSection``.
    var segments: [RouteSegment] = []

    /// Takes every figure the accumulator owns in one call, because the live
    /// fix path and the replay from the journal have to publish the same set.
    func update(from accumulator: RecordingDistanceAccumulator) {
        distanceMeters = accumulator.distanceMeters
        averageSpeedMetersPerSecond = accumulator.averageSpeedMetersPerSecond
        recentSpeedMetersPerSecond = accumulator.recentSpeedMetersPerSecond
        movingSeconds = accumulator.movingSeconds
        isStationary = accumulator.isStationary
        elevationGainMeters = accumulator.elevationGainMeters
        segments = accumulator.segments.shown
    }

    /// Forgets the live trail, leaving ``dominantTrailName`` alone: this runs
    /// when live matching stops, the stop that writes that name included.
    func clearCurrentTrail() {
        currentTrail = nil
        isCurrentTrailStale = false
    }

    func reset() {
        distanceMeters = 0
        pointCount = 0
        horizontalAccuracy = nil
        clearCurrentTrail()
        dominantTrailName = nil
        averageSpeedMetersPerSecond = nil
        recentSpeedMetersPerSecond = nil
        movingSeconds = 0
        isStationary = false
        elevationGainMeters = nil
        segments = []
    }
}

@Observable
final class RecordingTrace {
    nonisolated deinit { /* intentionally ignored */ }

    static let chunkSize = 256

    /// The sealed line: each chunk full, or cut short where the recording was
    /// paused, and one point long where a pause left a fix alone.
    ///
    /// What comes after a chunk, the next one or ``tail``, begins on its last
    /// point, unless ``pausedLeg(afterChunk:)`` has a leg between the two.
    @ObservationIgnored private(set) var committedChunks: [[CLLocationCoordinate2D]] = []
    /// The chunks a pause sealed.
    @ObservationIgnored private var pausedSeams: Set<Int> = []
    @ObservationIgnored private(set) var tail: [CLLocationCoordinate2D] = []
    /// The indices into ``tail`` of the points a pause arrives at, in order,
    /// as ``TrailRuns`` reads them. Only live matching leaves any, while a
    /// pause is inside its window; one that is settled seals a chunk.
    @ObservationIgnored private(set) var tailPauseIndices: [Int] = []
    @ObservationIgnored private(set) var generation = 0
    /// The change token for the tail alone, so that `MapCoordinator` rebuilds
    /// its one `MKPolyline` only when the tail really changed.
    @ObservationIgnored private(set) var tailRevision = 0
    /// Always one walked run: a pause seals it. Drained from the front on the
    /// main actor every time a chunk is sealed, so a `Deque`.
    @ObservationIgnored private var stableTail: Deque<CLLocationCoordinate2D> = []
    @ObservationIgnored private var provisionalTail: [ProvisionalPoint] = []
    /// Bumped whenever `stableTail` or `committedChunks` moves, so that
    /// `rebuildTail()` knows whether the stable prefix of `tail` is still
    /// valid.
    @ObservationIgnored private var stableRevision = 0
    @ObservationIgnored private var tailStableRevision = -1
    /// How many leading elements of `tail` came from `stableTail`.
    @ObservationIgnored private var tailStableCount = 0
    /// Scratch for comparing the provisional remainder, held because the
    /// comparison runs once per fix.
    @ObservationIgnored private var previousProvisional: [CLLocationCoordinate2D] = []
    private(set) var revision = 0

    private struct ProvisionalPoint {
        let coordinate: CLLocationCoordinate2D
        let arrivesAcrossPause: Bool
    }

    /// The whole line so far, as one array, for a reader that wants its extent
    /// or its shape once. Joined across every pause, so never to be drawn, and
    /// it copies every coordinate, so never per fix.
    var recordedCoordinates: [CLLocationCoordinate2D] {
        committedChunks.flatMap(\.self) + tail
    }

    /// The leg the recording was paused across after chunk `index`, from its
    /// last point to the first of what comes after it, or nothing where the
    /// line walks on.
    func pausedLeg(afterChunk index: Int) -> [CLLocationCoordinate2D] {
        guard pausedSeams.contains(index),
              let start = committedChunks[index].last,
              let end = index + 1 < committedChunks.count ? committedChunks[index + 1].first : tail.first
        else { return [] }
        return [start, end]
    }

    func append(_ point: RecordingPoint, provisional: Bool = false) {
        if provisional {
            appendProvisional(point.coordinate, arrivesAcrossPause: point.flags.contains(.resumed))
        } else {
            appendStable([point])
            provisionalTail = []
        }
        if rebuildTail() {
            revision &+= 1
        }
    }

    func replace(with points: [RecordingPoint]) {
        replace(stable: points, provisional: [])
    }

    /// - Parameters:
    ///   - stablePoints: the settled line, from the recording's first point.
    ///   - provisionalPoints: the live matcher's window, which begins on the
    ///     last settled point.
    func replace(
        stable stablePoints: [RecordingPoint],
        provisional provisionalPoints: [RecordingPoint]
    ) {
        generation &+= 1
        clearChunks()
        clearTails()
        guard !stablePoints.isEmpty
            || !provisionalPoints.isEmpty else {
            revision &+= 1
            return
        }

        appendStable(stablePoints)
        replaceProvisional(with: provisionalPoints)
        _ = rebuildTail()
        revision &+= 1
    }

    /// Takes a finished match of the live window.
    ///
    /// Each half begins on a point the line already has, so a pause named on
    /// either half's first point is one the line is already broken at. Read
    /// again it would leave that fix, moved a little by the match, standing
    /// alone between two.
    @discardableResult func applyLiveMatch(
        committing stablePoints: [RecordingPoint],
        provisional provisionalPoints: [RecordingPoint],
        expectedGeneration: Int
    ) -> Bool {
        guard generation == expectedGeneration else { return false }
        appendStable(stablePoints, continuingFromFirst: true)
        replaceProvisional(with: provisionalPoints)
        // A stationary recorder produces a match that changes nothing
        // repeatedly, and each revision costs an overlay rebuild.
        if rebuildTail() {
            revision &+= 1
        }
        return true
    }

    func reset() {
        generation &+= 1
        clearChunks()
        clearTails()
        revision &+= 1
    }

    private func clearChunks() {
        committedChunks = []
        pausedSeams = []
    }

    /// Empties both halves of the tail and invalidates the cached stable
    /// prefix.
    private func clearTails() {
        stableRevision &+= 1
        stableTail = []
        provisionalTail = []
        tail = []
        tailPauseIndices = []
        tailStableCount = 0
    }

    private func replaceProvisional(with points: [RecordingPoint]) {
        provisionalTail = []
        for (index, point) in points.indexed() {
            appendProvisional(
                point.coordinate,
                arrivesAcrossPause: index > points.startIndex && point.flags.contains(.resumed)
            )
        }
    }

    private func appendProvisional(_ coordinate: CLLocationCoordinate2D, arrivesAcrossPause: Bool) {
        guard Self.isDistinct(coordinate, from: provisionalTail.last?.coordinate) else { return }
        provisionalTail.append(ProvisionalPoint(coordinate: coordinate, arrivesAcrossPause: arrivesAcrossPause))
    }

    /// - Parameter continuingFromFirst: whether the first point is one the
    ///   line already has, so that a pause named on it is not another.
    private func appendStable(_ points: [RecordingPoint], continuingFromFirst: Bool = false) {
        var appended = false
        for (index, point) in points.indexed() where Self.isDistinct(point.coordinate, from: stableTail.last) {
            let continues = continuingFromFirst && index == points.startIndex
            if point.flags.contains(.resumed), !continues, !stableTail.isEmpty {
                sealFullChunks()
                pausedSeams.insert(committedChunks.count)
                committedChunks.append(Array(stableTail))
                stableTail.removeAll(keepingCapacity: true)
            }
            stableTail.append(point.coordinate)
            appended = true
        }
        // A fix too close to the last one is dropped, and a new revision for
        // it would force a full rebuild of the identical tail.
        guard appended else { return }
        stableRevision &+= 1
        sealFullChunks()
    }

    private func sealFullChunks() {
        while stableTail.count >= Self.chunkSize {
            committedChunks.append(
                Array(stableTail.prefix(Self.chunkSize))
            )
            stableTail.removeFirst(Self.chunkSize - 1)
        }
    }

    /// Rebuilds `tail` from the stable and provisional halves, and reports
    /// whether the result differs from what was there before.
    ///
    /// `stableRevision` saves copying the stable prefix, which a live match
    /// seldom moves, on every fix. The provisional remainder is compared,
    /// because a revision for an unchanged tail costs an `MKPolyline` rebuild
    /// and an overlay swap.
    private func rebuildTail() -> Bool {
        let changed: Bool
        let previousPauses = tailPauseIndices
        tailPauseIndices.removeAll(keepingCapacity: true)
        if tailStableRevision != stableRevision {
            tail = Array(stableTail)
            tailStableCount = tail.count
            tailStableRevision = stableRevision
            appendProvisionalToTail()
            changed = true
        } else {
            previousProvisional.removeAll(keepingCapacity: true)
            previousProvisional.append(contentsOf: tail[tailStableCount...])
            tail.removeLast(tail.count - tailStableCount)
            appendProvisionalToTail()
            changed = previousPauses != tailPauseIndices
                || !Self.isSame(previousProvisional, tail[tailStableCount...])
        }
        if changed {
            tailRevision &+= 1
        }
        return changed
    }

    private func appendProvisionalToTail() {
        for point in provisionalTail where Self.isDistinct(point.coordinate, from: tail.last) {
            if point.arrivesAcrossPause, !tail.isEmpty {
                tailPauseIndices.append(tail.count)
            }
            tail.append(point.coordinate)
        }
    }

    private static func isSame(
        _ lhs: [CLLocationCoordinate2D],
        _ rhs: ArraySlice<CLLocationCoordinate2D>
    ) -> Bool {
        guard lhs.count == rhs.count else { return false }
        for (left, right) in zip(lhs, rhs)
        where left.latitude != right.latitude
            || left.longitude != right.longitude {
            return false
        }
        return true
    }

    /// Whether `coordinate` is far enough from the point before it to be more
    /// than noise.
    private static func isDistinct(
        _ coordinate: CLLocationCoordinate2D,
        from previous: CLLocationCoordinate2D?
    ) -> Bool {
        let minimumDistinctDistanceMeters = 0.05
        guard let previous else { return true }
        return RouteGeometry.distanceMeters(from: previous, to: coordinate) > minimumDistinctDistanceMeters
    }

    /// The line a widget draws: at most `maxPoints` of the points kept, and
    /// the indices among them a pause arrives at, both ends of each kept as
    /// ``SharedTrailSnapshot/line(of:cutAt:maxPoints:pauseEndBudget:coordinate:)``
    /// keeps a saved route's.
    func widgetPolyline(
        maxPoints: Int = 180
    ) -> (polyline: [SharedTrailSnapshot.CodableCoordinate], pauseIndices: [Int]) {
        var line: [CLLocationCoordinate2D] = []
        var pauseIndices: [Int] = []
        for (index, chunk) in committedChunks.indexed() {
            line += chunk
            if pausedSeams.contains(index) {
                pauseIndices.append(line.count)
            } else {
                // What comes next begins on this chunk's last point.
                line.removeLast()
            }
        }
        pauseIndices += tailPauseIndices.map { line.count + $0 }
        line += tail

        // The sampling keeps a line's two ends whatever it is asked for.
        guard maxPoints > 1 else {
            return (line.prefix(max(0, maxPoints)).map(Self.codable), [])
        }
        return SharedTrailSnapshot.line(
            of: line,
            cutAt: TrailRuns(pointCount: line.count, pauseIndices: pauseIndices),
            maxPoints: maxPoints,
            coordinate: Self.codable
        )
    }

    private static func codable(_ coordinate: CLLocationCoordinate2D) -> SharedTrailSnapshot.CodableCoordinate {
        SharedTrailSnapshot.CodableCoordinate(latitude: coordinate.latitude, longitude: coordinate.longitude)
    }
}
