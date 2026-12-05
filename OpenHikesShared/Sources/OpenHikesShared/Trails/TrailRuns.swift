//
//  TrailRuns.swift
//  OpenHikesShared
//
//  Which legs of a line are trail, and which are a pause: the one reading of a
//  line's pause indices that every surface drawing a trail takes, so they
//  break the line in the same places.
//
//  A pause is not trail (#962). The leg arriving at a pause index is a drive
//  or a lift between two recorded pieces, or the jump between two GPX
//  `<trkseg>`s. Each map draws the walked runs as trail and the paused
//  stretches between them faded and dotted, never as the solid line:
//
//  - the watch's map, through ``WatchTrailPackage``'s forwarding properties
//    (#997), whose tracker reads the same ``pausedLegs``
//  - the trail widget, through ``TrailStroke/Pieces``, from
//    ``SharedTrailSnapshot/pauseIndices`` (#1034)
//  - the phone's map, which cuts its route line at the walked runs (#1034)
//
//  Moved here from `WatchTrailPackage+Runs.swift` when the widget and the
//  phone came to need it, so the three cannot disagree about where a line
//  breaks. Plain indices and the standard library only, because this package
//  has no dependencies (see *Layout and targets* in AGENTS.md).
//
//  ## Readers of a stored route, too
//
//  A stored route's pauses are read through `[RouteCoordinate].trailRuns` in
//  `OpenHikesData` (#1035), by the profile's matching, a place's anchor, a
//  waypoint's track, a photograph's place, the steepness colours, the surface
//  breakdown, the photo timeline, the height-spike filter, the map's cut and
//  its paused lines, the GPX export's segments, the Health workout's pauses,
//  the heights read from the elevation squares and filled in along the line,
//  and the points the widget and the watch are sent. Each used to walk the
//  legs itself, each with its own index convention, and every bug in the
//  class came from one of those walks forgetting the rule (#962, #965, #991,
//  #992). A reader that iterates the runs never sees a paused leg to forget.
//
//  ## Readers fed one point at a time
//
//  Three readers still read the boundary on the point they are handed, as
//  `RouteCoordinate.legMeters(from:)` does for distance:
//  `ElevationAccumulator.record(_:)`, `MovingTimeAccumulator.record(_:)` and
//  the fastest-speed check in `HikeRouteStatistics`. The recorder feeds the
//  two accumulators a fix at a time, live, and every reader of a saved route
//  feeds them the same way, so the live figure and the saved one come from
//  one rule; the speed check rides the same walk. Cutting saved routes here
//  while live ones were read point by point would make two rules that have
//  to agree, which is the hazard this type exists to remove. Reading a
//  point's own boundary takes no index convention to get wrong, and a pause
//  named on the first point closes nothing in either accumulator, as `init`
//  drops one there.
//
//  ## A lone fix
//
//  A point with a pause on both sides of it — a GPX `<trkseg>` of one point,
//  or either end of a line whose first or last leg was paused — belongs to
//  no walked run. Readers differ about it on purpose, and this states both
//  answers instead of choosing one: ``pieces`` keeps it as a piece of one
//  point, for a reader that treats it as a fix the walk recorded (a
//  waypoint's track, a photograph's place, the photo timeline), and
//  ``walkedRuns`` leaves it out, for a reader that needs a leg (matching, an
//  anchor, a slope, a surface, a line to draw). ``loneFixes`` names them.
//
//  ## A line with nothing walked
//
//  A line whose every leg is a pause has no walked run, so no map draws it
//  and it measures 0 m: one point, or a fix, a pause and a fix. A recording
//  is saved only once it is more than that, and the phone's Stop, its save,
//  the watch's Stop and the phone's import of a watch walk ask it through
//  ``hasWalkedLeg(arrivingAcrossPause:)``, by the reading here rather than
//  by a count of two points, which named and saved a fix, a pause and a fix
//  as a hike nothing drew (#1973). A recording keeps its points one at a
//  time, so ``WalkedLegReading`` is the same question asked point by point.
//

/// A line of `pointCount` points cut at its pauses.
public struct TrailRuns: Sendable, Equatable {
    /// How many points the line has: every index the views below name is
    /// below it. Never negative.
    public let pointCount: Int

    /// The legs a pause opened, in order, each by the index of the point it
    /// leaves: leg `i` runs from point `i` to point `i + 1`.
    ///
    /// A pause index names the point a recording resumed on, and the leg
    /// *arriving* there is the pause, so each one is shifted back by one. An
    /// index the line cannot hold is dropped rather than trusted — `0` has
    /// nothing before it to have been paused across, and an index past the
    /// last point names a leg that is not there — and one named twice is the
    /// same leg.
    public let pausedLegs: [Int]

    /// The stretches that were walked, in order, as ranges of point indices:
    /// the line cut at every paused leg.
    ///
    /// Each holds two points or more. A run of one — the point between two
    /// adjacent pauses, or the lone point a line starts or ends on when its
    /// first or last leg was paused — is a place, not a line; it stays drawn
    /// inside the paused stretch that passes through it.
    ///
    /// Together with ``pausedStretches`` this covers every leg exactly once,
    /// so nothing is left undrawn and nothing is drawn twice.
    public let walkedRuns: [Range<Int>]

    /// The line cut at every paused leg, in order, as ranges of point
    /// indices: ``walkedRuns`` with the ``loneFixes`` between them, each a
    /// piece of one point.
    ///
    /// Every point is in exactly one piece, so a reader that numbers the
    /// stretches of a walk, or treats each as a set of neighbours, reads
    /// every fix. Empty only for a line of no points.
    public let pieces: [Range<Int>]

    /// The stretches nobody walked, in order, as ranges of point indices:
    /// each run of adjacent ``pausedLegs``, from the point the first leaves to
    /// the point the last arrives at.
    ///
    /// Adjacent legs are one stretch rather than one each because each is a
    /// line a map has to draw: a GPX file whose segments hold a point apiece
    /// is paused on every leg, and drawn leg by leg it would be as many lines
    /// as it has points. Joined, it is one.
    public let pausedStretches: [Range<Int>]

    /// - Parameters:
    ///   - pointCount: how many points the line has.
    ///   - pauseIndices: the indices of the points a pause arrives at, the
    ///     convention ``WatchTrailPackage/pauseIndices`` and the phone's
    ///     `RouteBoundary` keep.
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

    /// Whether any leg is paused: `false` is a line drawn as one run.
    public var isPaused: Bool { !pausedLegs.isEmpty }

    /// Every leg that was walked, in order, each by the index of the point it
    /// leaves: the legs of the ``walkedRuns``, and every leg not in
    /// ``pausedLegs``.
    public var walkedLegs: some Sequence<Int> {
        walkedRuns.lazy.flatMap { $0.dropLast() }
    }

    /// The points with a pause on both sides, or on the one side they have,
    /// in order: each piece of one point. No leg was walked to or from one,
    /// so a reader that measures legs measures nothing there. A line of one
    /// point is one of these.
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
    /// points, in order, arrives across a pause: the same answer as a
    /// non-empty ``walkedRuns`` for those pauses, without the line's indices.
    /// A line without one is a place, or places, and nothing a map draws —
    /// see this file's header.
    static func hasWalkedLeg(arrivingAcrossPause arrivals: some Sequence<Bool>) -> Bool {
        var reading = WalkedLegReading()
        for arrival in arrivals where reading.read(arrivingAcrossPause: arrival) {
            return true
        }
        return false
    }

    /// ``hasWalkedLeg(arrivingAcrossPause:)`` asked a point at a time, for a
    /// recording that keeps its points one by one and is asked at Stop
    /// whether they make a line yet.
    struct WalkedLegReading: Sendable, Equatable {
        /// Whether a leg of the points read so far was walked.
        public private(set) var hasWalkedLeg = false
        private var hasPoint = false

        public init() { /* nothing read yet */ }

        /// Reads the next point of the line, and answers ``hasWalkedLeg``.
        ///
        /// A point arriving across no pause ends a walked leg, unless it is
        /// the first: a pause before the first point opens no leg, as
        /// ``TrailRuns`` drops a pause named on point `0`.
        @discardableResult public mutating func read(arrivingAcrossPause pausedBefore: Bool) -> Bool {
            if hasPoint, !pausedBefore { hasWalkedLeg = true }
            hasPoint = true
            return hasWalkedLeg
        }
    }
}
