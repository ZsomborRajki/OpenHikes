//
//  TrailRuns.swift
//  OpenHikesShared
//
//  Which legs of a line are trail, and which are a pause: the one reading of
//  a line's pause indices, so every surface breaks the line in the same
//  places.
//
//  A pause is not trail. The leg arriving at a pause index is a drive or a
//  lift between two recorded pieces, or the jump between two GPX `<trkseg>`s:
//  it is no distance, and is drawn faded and dotted.
//
//  - Read a stored route's pauses here, through
//    `[RouteCoordinate].trailRuns`. A reader that walks the legs itself has
//    to remember the rule. The exceptions are fed one point at a time, live
//    and saved alike, and read each point's own boundary, so both figures
//    come from one rule.
//  - A lone fix, with a pause on both sides, belongs to no walked run.
//    ``pieces`` keeps it, for a reader that treats it as a place, and
//    ``walkedRuns`` leaves it out, for one that needs a leg.
//  - A line whose every leg is a pause has nothing walked: no map draws it,
//    and it measures 0 m. Ask ``hasWalkedLeg(arrivingAcrossPause:)``, never
//    for two points: a fix, a pause and a fix are not a hike.
//

/// A line of `pointCount` points cut at its pauses.
public struct TrailRuns: Sendable, Equatable {
    /// Every index the views below name is below it. Never negative.
    public let pointCount: Int

    /// The legs a pause opened, in order, each by the index of the point it
    /// leaves: leg `i` runs from point `i` to point `i + 1`.
    ///
    /// A pause index names the point *arrived* at, so each is shifted back by
    /// one. An index the line cannot hold is dropped: `0`, which has nothing
    /// before it, and one past the last point.
    public let pausedLegs: [Int]

    /// The stretches that were walked, in order, as ranges of two point indices
    /// or more. With ``pausedStretches`` they cover every leg exactly once.
    public let walkedRuns: [Range<Int>]

    /// The line cut at every paused leg, in order: ``walkedRuns`` with the
    /// ``loneFixes`` between them. Every point is in exactly one piece.
    public let pieces: [Range<Int>]

    /// The stretches nobody walked, in order, as ranges of point indices.
    /// Adjacent paused legs are one stretch, or a GPX file of one-point
    /// segments would be as many lines to draw as it has points.
    public let pausedStretches: [Range<Int>]

    /// - Parameter pauseIndices: the indices of the points a pause arrives at.
    public init(pointCount: Int, pauseIndices: some Sequence<Int>) {
        let legs = Set(pauseIndices.filter { $0 > 0 && $0 < pointCount })
            .map { $0 - 1 }
            .sorted()
        self.pointCount = max(0, pointCount)
        pausedLegs = legs
        pieces = Self.pieces(pointCount: pointCount, pausedLegs: legs)
        walkedRuns = pieces.filter { $0.count > 1 }
        pausedStretches = Self.pausedStretches(pausedLegs: legs)
    }

    public var isPaused: Bool { !pausedLegs.isEmpty }

    /// Every leg that was walked, in order, each by the index of the point it
    /// leaves.
    public var walkedLegs: some Sequence<Int> {
        walkedRuns.lazy.flatMap { $0.dropLast() }
    }

    /// The points no leg was walked to or from, in order. A line of one point
    /// is one of these.
    public var loneFixes: [Int] {
        pieces.filter { $0.count == 1 }.map(\.lowerBound)
    }

    private static func pieces(pointCount: Int, pausedLegs: [Int]) -> [Range<Int>] {
        guard pointCount > 0 else { return [] }
        var cut: [Range<Int>] = []
        var start = 0
        for leg in pausedLegs {
            cut.append(start..<(leg + 1))
            start = leg + 1
        }
        cut.append(start..<pointCount)
        return cut
    }

    private static func pausedStretches(pausedLegs: [Int]) -> [Range<Int>] {
        var stretches: [Range<Int>] = []
        for leg in pausedLegs {
            if let last = stretches.last, last.upperBound == leg + 1 {
                stretches[stretches.count - 1] = last.lowerBound..<(leg + 2)
            } else {
                stretches.append(leg..<(leg + 2))
            }
        }
        return stretches
    }
}

// MARK: - A walked leg

public extension TrailRuns {
    /// Whether a line has a leg that was walked, read off whether each of its
    /// points, in order, arrives across a pause: the same answer as a non-empty
    /// ``walkedRuns``, without the indices.
    static func hasWalkedLeg(arrivingAcrossPause arrivals: some Sequence<Bool>) -> Bool {
        var reading = WalkedLegReading()
        for arrival in arrivals where reading.read(arrivingAcrossPause: arrival) {
            return true
        }
        return false
    }

    /// ``hasWalkedLeg(arrivingAcrossPause:)`` asked a point at a time.
    struct WalkedLegReading: Sendable, Equatable {
        public private(set) var hasWalkedLeg = false
        private var hasPoint = false

        public init() { /* nothing read yet */ }

        /// Reads the next point of the line, and answers ``hasWalkedLeg``. A
        /// pause before the first point opens no leg.
        @discardableResult public mutating func read(arrivingAcrossPause pausedBefore: Bool) -> Bool {
            if hasPoint, !pausedBefore { hasWalkedLeg = true }
            hasPoint = true
            return hasWalkedLeg
        }
    }
}
