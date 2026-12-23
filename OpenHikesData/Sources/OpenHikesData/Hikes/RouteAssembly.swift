//
//  RouteAssembly.swift
//  OpenHikesData
//
//  What a saved recording's line was put together from: the stretches trail
//  matching moved, bridged or could not decide, each with the other ways it
//  could be drawn, and the stretches it left alone. Stop draws each the way
//  that needs no answer (``RouteCheck/savedChoice``), and *Edit Route* asks
//  later, on any of the hiker's devices.
//
//  Rebuilt, never patched: ``line(saved:raw:)`` puts the whole line together
//  from its pieces, by the rules Stop joins them by, so an answer changed and
//  changed back gives the line there was.
//
//  A stretch names its points in the saved line and in ``Hike/rawRoute`` by
//  index. Only the alternatives are kept here, and they are bounded
//  (``maximumAlternativeCoordinates``), because this travels in a field of the
//  hike's record.
//
//  iCloud can bring the hike before its trace. A stretch answered as its fixes
//  then has nothing to be drawn from, and drawn as it was saved it would put
//  the old line back under the new answer. So a line is edited only once it
//  ``isDrawable(raw:)``.
//

import CoreLocation
import Foundation

/// One stretch of a saved recording the hiker can still answer for.
nonisolated public struct RouteCheck: Codable, Equatable, Identifiable, Sendable {
    public enum Kind: String, Codable, Sendable {
        /// More than one mapped route fits the fixes either side.
        case ambiguous = "ambiguous"
        /// The recording lost its fixes across it.
        case gap = "gap"
        /// Matching moved the line onto a mapped trail, and is confident of it.
        case snapped = "snapped"
    }

    public enum Choice: Codable, Hashable, Sendable {
        /// One of ``RouteCheck/alternatives``, by its id.
        case alternative(Int)
        /// The recorded fixes and nothing else: across a gap, a straight line.
        case gps
        /// The mapped trail the matcher found.
        case matched
    }

    /// A mapped route across an ambiguous stretch.
    public struct Alternative: Codable, Equatable, Identifiable, Sendable {
        public var id: Int
        public var points: [RouteCoordinate]
        /// Those that have names.
        public var trailNames: [String]

        public init(id: Int, points: [RouteCoordinate], trailNames: [String] = []) {
            self.id = id
            self.points = points
            self.trailNames = trailNames
        }
    }

    public var id: Int
    public var kind: Kind
    /// Where it has a name.
    public var trailName: String?
    /// How long the recording went without a fix across it, for a gap.
    public var unobservedSeconds: Double?
    /// `true` for a stretch that is not a gap.
    public var isBridged: Bool
    /// The answer that needs no asking: the fixes for an ambiguous stretch,
    /// the trail for a confident one, and for a gap the mapped route where
    /// there is one.
    public var savedChoice: Choice
    /// In the line as it was saved.
    public var savedRange: ClosedRange<Int>
    /// In the recorded trace.
    public var rawRange: ClosedRange<Int>
    public var alternatives: [Alternative]
    public var choice: Choice
    /// Whether the hiker has answered, or said the line is right as it is.
    public var isChecked: Bool

    public init(
        id: Int,
        kind: Kind,
        savedChoice: Choice,
        savedRange: ClosedRange<Int>,
        rawRange: ClosedRange<Int>,
        trailName: String? = nil,
        unobservedSeconds: Double? = nil,
        isBridged: Bool = true,
        alternatives: [Alternative] = []
    ) {
        self.id = id
        self.kind = kind
        self.trailName = trailName
        self.unobservedSeconds = unobservedSeconds
        self.isBridged = isBridged
        self.savedChoice = savedChoice
        self.savedRange = savedRange
        self.rawRange = rawRange
        self.alternatives = alternatives
        choice = savedChoice
        isChecked = false
    }

    /// In the order they are offered. A gap no mapped route crosses has one,
    /// and is a notice and not a question.
    public var availableChoices: [Choice] {
        switch kind {
        case .snapped: [.matched, .gps]
        case .ambiguous: [.gps] + alternatives.map { .alternative($0.id) }
        case .gap: isBridged ? [.matched, .gps] : [.gps]
        }
    }

    public var isQuestion: Bool { availableChoices.count > 1 }
}

nonisolated public struct RouteAssembly: Codable, Equatable, Sendable {
    public enum Piece: Codable, Equatable, Sendable {
        /// A ``RouteCheck``, by its id.
        case check(Int)
        /// Points of the line as it was saved that no check covers.
        case kept(ClosedRange<Int>)
    }

    /// Which first point of a piece is the line's last one drawn again, and is
    /// written once: see ``RouteAssembly/join``.
    public enum Join: String, Codable, Sendable {
        /// The same fix, wherever each piece draws it: see
        /// ``RouteAssembly/isSameFix(_:_:)``.
        case fix = "fix"
        /// The same spot, within ``RouteAssembly/joinMeters``: how a 1.7 build
        /// joined them.
        case place = "place"

        /// Whether `next`, the first point of a piece, is `last`, the line's.
        public func joins(_ last: RouteCoordinate, _ next: RouteCoordinate) -> Bool {
            switch self {
            case .fix:
                RouteAssembly.isSameFix(last, next)
            case .place:
                RouteGeometry.distanceMeters(from: last.clCoordinate, to: next.clCoordinate)
                    <= RouteAssembly.joinMeters
            }
        }
    }

    public struct Line: Equatable, Sendable {
        public let route: [RouteCoordinate]
        /// In ``route``, by the check's id.
        public let checkRanges: [Int: ClosedRange<Int>]
        /// Each of ``RouteAssembly/pieces`` in ``route``, or `nil` for one
        /// that drew nothing. Two pieces share the fix they meet at. Where
        /// that is not one fix, a leg neither piece holds joins them.
        public let pieceRanges: [ClosedRange<Int>?]

        public init(
            route: [RouteCoordinate],
            checkRanges: [Int: ClosedRange<Int>] = [:],
            pieceRanges: [ClosedRange<Int>?] = []
        ) {
            self.route = route
            self.checkRanges = checkRanges
            self.pieceRanges = pieceRanges
        }
    }

    /// Across all the alternatives of one assembly. A point is about a hundred
    /// bytes of JSON, in a record whose fields must stay under a megabyte
    /// together.
    public static let maximumAlternativeCoordinates = 1500

    /// How near two meeting points stand to be one where neither says when it
    /// was recorded, or in an assembly joined by place.
    public static let joinMeters = 0.05

    public var pieces: [Piece]
    public var checks: [RouteCheck]
    /// How the pieces were joined when the line was saved: ``Join/fix`` for
    /// every assembly Stop makes now.
    ///
    /// A record a 1.7 build wrote does not say. That build joined by place and
    /// wrote a fix twice where a stretch on the trail met one drawn as its
    /// fixes, and the hike's trim and steps are measured along that line.
    /// Joined by the fix it would be a few metres shorter at each such place,
    /// and every cut and step past one would move. So such a record is joined
    /// by place, unless both joins draw it alike
    /// (``earlierJoin(pieces:checks:)``).
    ///
    /// A 1.7 build reads this build's records by place as well, so there a cut
    /// saved here can stand a few metres off.
    public var join: Join

    public init(pieces: [Piece], checks: [RouteCheck], join: Join = .fix) {
        self.pieces = pieces
        self.checks = checks
        self.join = join
    }

    private enum CodingKeys: String, CodingKey {
        case checks = "checks"
        case join = "join"
        case pieces = "pieces"
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        pieces = try container.decode([Piece].self, forKey: .pieces)
        checks = try container.decode([RouteCheck].self, forKey: .checks)
        join = try container.decodeIfPresent(Join.self, forKey: .join)
            ?? Self.earlierJoin(pieces: pieces, checks: checks)
    }

    /// How a record with no ``join`` is joined. By the fix where every answer
    /// stands as it was saved and each piece begins on the saved point the one
    /// before it ends on: the two joins then draw one line. That is so for
    /// every assembly Stop makes now, which a 1.7 build's *Looks Good* writes
    /// again without the key. By place otherwise.
    static func earlierJoin(pieces: [Piece], checks: [RouteCheck]) -> Join {
        guard checks.allSatisfy({ $0.choice == $0.savedChoice }) else { return .place }
        let checksByID = Dictionary(checks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let ranges = pieces.map { piece -> ClosedRange<Int>? in
            switch piece {
            case .check(let id): checksByID[id]?.savedRange
            case .kept(let range): range
            }
        }
        for (end, next) in zip(ranges, ranges.dropFirst()) {
            guard let end, let next, next.lowerBound == end.upperBound else { return .place }
        }
        return .fix
    }

    /// Not looked at yet.
    public var uncheckedCount: Int { checks.count { !$0.isChecked } }

    public var isAsSaved: Bool { checks.allSatisfy { $0.choice == $0.savedChoice } }

    /// Every stretch as it was saved, the hiker's looks kept.
    public var asSaved: Self {
        var reset = self
        for index in reset.checks.indices { reset.checks[index].choice = reset.checks[index].savedChoice }
        return reset
    }

    /// Whether every answer can be drawn: see ``canDraw(_:of:raw:)``.
    public func isDrawable(raw: [RouteCoordinate]) -> Bool {
        checks.allSatisfy { Self.canDraw($0.choice, of: $0, raw: raw) }
    }

    /// As it was saved, always; as an alternative, which travels with it; as
    /// its fixes, only where `raw` holds them.
    ///
    /// A hike with no trace kept none because its line never left it, so none
    /// of its stretches was saved as anything but its fixes.
    public static func canDraw(_ choice: RouteCheck.Choice, of check: RouteCheck, raw: [RouteCoordinate]) -> Bool {
        guard choice != check.savedChoice else { return true }
        switch choice {
        case .matched:
            // A stretch saved as its fixes keeps no mapped trail.
            return false
        case .alternative(let id):
            return check.alternatives.contains { $0.id == id && !$0.points.isEmpty }
        case .gps:
            return check.rawRange.lowerBound >= 0 && check.rawRange.upperBound < raw.count
        }
    }

    /// The line under the choices that stand.
    ///
    /// A stretch that cannot be drawn under its choice keeps the points it was
    /// saved with, so whoever is about to save the line asks
    /// ``isDrawable(raw:)`` first.
    ///
    /// - Parameters:
    /// - saved: The line as Stop saved it.
    /// - raw: The recorded trace, empty where the hike kept none.
    public func line(saved: [RouteCoordinate], raw: [RouteCoordinate]) -> Line {
        var route: [RouteCoordinate] = []
        route.reserveCapacity(saved.count)
        var ranges: [Int: ClosedRange<Int>] = [:]
        var pieceRanges: [ClosedRange<Int>?] = []
        let checksByID = Dictionary(checks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for piece in pieces {
            let points: [RouteCoordinate] = switch piece {
            case .kept(let range): Self.slice(saved, range)
            case .check(let id): checksByID[id].map { Self.stretch(of: $0, saved: saved, raw: raw) } ?? []
            }
            let drawn = Self.append(points, to: &route, joining: join).map { $0...(route.count - 1) }
            pieceRanges.append(drawn)
            if case .check(let id) = piece, let drawn { ranges[id] = drawn }
        }
        return Line(route: route, checkRanges: ranges, pieceRanges: pieceRanges)
    }

    public static func stretch(
        of check: RouteCheck,
        saved: [RouteCoordinate],
        raw: [RouteCoordinate]
    ) -> [RouteCoordinate] {
        stretch(of: check, choosing: check.choice, saved: saved, raw: raw)
    }

    /// The points `check` would be drawn with under `choice`.
    public static func stretch(
        of check: RouteCheck,
        choosing choice: RouteCheck.Choice,
        saved: [RouteCoordinate],
        raw: [RouteCoordinate]
    ) -> [RouteCoordinate] {
        let savedStretch = slice(saved, check.savedRange)
        guard choice != check.savedChoice, canDraw(choice, of: check, raw: raw) else { return savedStretch }
        switch choice {
        case .matched:
            return savedStretch
        case .alternative(let id):
            return check.alternatives.first { $0.id == id }?.points ?? savedStretch
        case .gps:
            var fixes = slice(raw, check.rawRange)
            guard !fixes.isEmpty else { return savedStretch }
            // A straight line across a gap is no measurement, even when it is
            // chosen.
            if check.kind == .gap, fixes.count > 1 { fixes[fixes.count - 1].provenance = .inferred }
            return fixes
        }
    }

    private static func slice(_ points: [RouteCoordinate], _ range: ClosedRange<Int>) -> [RouteCoordinate] {
        guard range.lowerBound >= 0, range.upperBound < points.count else { return [] }
        return Array(points[range])
    }

    /// Whether `next`, the first point of a stretch, is `last`, the line's
    /// own, drawn again. The one rule wherever a recording's line is joined:
    /// Stop, the pieces it keeps and the rebuild here have to agree, or a
    /// piece names points of another line.
    ///
    /// The time a fix was recorded makes it one, because it can stand in two
    /// places: on the trail in a matched stretch, and a few metres off in one
    /// drawn as its fixes. Joined by place, both would be kept, with a leg of
    /// no seconds between them. The line keeps `last`, whose
    /// ``RouteCoordinate/provenance`` and ``RouteCoordinate/boundary`` say how
    /// the fix was reached, except where the walk resumed
    /// (``isResumedAt(_:_:)``).
    ///
    /// Without a time on both, they are one only within ``joinMeters`` and
    /// where they agree on a pause, so a pause is never written over.
    public static func isSameFix(_ last: RouteCoordinate, _ next: RouteCoordinate) -> Bool {
        if let recorded = last.timestamp, recorded == next.timestamp { return true }
        return last.isPauseBoundary == next.isPauseBoundary
            && RouteGeometry.distanceMeters(from: last.clCoordinate, to: next.clCoordinate) <= joinMeters
    }

    /// Whether the fix two stretches meet at is where the walk resumed after a
    /// pause, so that the line draws it as `next` does.
    ///
    /// That fix begins the walking after the pause and ends nothing. Kept as
    /// `last`, it would hold that walk on the trail after its stretch was
    /// handed back to its fixes, and change its length. The matcher's legs go
    /// by the same rule at Stop.
    public static func isResumedAt(_ last: RouteCoordinate, _ next: RouteCoordinate) -> Bool {
        last.isPauseBoundary && next.isPauseBoundary
    }

    /// Appends `stretch`, writing the point it shares with the line's end
    /// once.
    ///
    /// - Returns: where the stretch begins in `route`, or `nil` for one with
    ///   no points.
    @discardableResult private static func append(
        _ stretch: [RouteCoordinate],
        to route: inout [RouteCoordinate],
        joining join: Join
    ) -> Int? {
        guard let first = stretch.first else { return nil }
        guard let last = route.last, join.joins(last, first) else {
            route.append(contentsOf: stretch)
            return route.count - stretch.count
        }
        if join == .fix, isResumedAt(last, first) { route[route.count - 1] = first }
        route.append(contentsOf: stretch.dropFirst())
        return route.count - stretch.count
    }
}
