//
//  RouteAssembly.swift
//  OpenHikes
//
//  What a saved recording's line was put together from: the stretches trail
//  matching moved, bridged or could not decide, each with the other ways it
//  could be drawn, and the stretches between them it left alone.
//
//  ## Why a saved hike keeps this
//
//  A recording the matcher had touched used to stop before it was saved,
//  until the hiker had answered for every such stretch. Stop now saves at
//  once, with each stretch drawn the way that needs no answer (see
//  ``RouteCheck/savedChoice``), and the question is kept with the hike for
//  *Edit Route* to ask whenever the hiker looks. So the answer has to be
//  changeable on a line that is already saved, on any of the hiker's
//  devices, and that takes knowing which points of the line each stretch is.
//
//  ## Rebuilt, never patched
//
//  ``line(saved:raw:)`` puts the whole line together again from its pieces
//  under whatever choices stand now, exactly as the matcher's own result is
//  resolved at Stop: piece after piece, the fix two pieces meet at written
//  once (``isSameFix(_:_:)``). Nothing is cut out of a line and spliced, so
//  changing an answer and changing it back gives the line there was. An
//  assembly a 1.7 build saved is joined as that build joined it (``join``).
//
//  ## Where the other ways are kept
//
//  Not here, where they would be most of a long hike over again. A stretch
//  as it was saved is in the line as it was saved, and the recorded fixes
//  are the hike's ``Hike/rawRoute``: a stretch names its points in each by
//  index. Only the routes offered across an ambiguous stretch exist nowhere
//  else, and those are short, few and bounded
//  (``maximumAlternativeCoordinates``), because this travels in a field of
//  the hike's record and not as an asset.
//
//  ## A trace that has not come yet
//
//  Both lines are assets, and iCloud can bring the hike before the trace. A
//  stretch drawn as its fixes then has nothing to be drawn from, and drawing
//  it as it was saved instead would put the old line back under the new
//  answer, for the next save to keep. So an answer is drawn only where
//  ``canDraw(_:of:raw:)`` says it can be, and a line whose answers cannot
//  all be (``isDrawable(raw:)``) is not edited until they can.
//

import CoreLocation
import Foundation

/// One stretch of a saved recording the hiker can still answer for.
nonisolated public struct RouteCheck: Codable, Equatable, Identifiable, Sendable {
    /// Why the stretch is one to check.
    public enum Kind: String, Codable, Sendable {
        /// More than one mapped route fits the fixes either side.
        case ambiguous = "ambiguous"
        /// The recording lost its fixes across it.
        case gap = "gap"
        /// Matching moved the line onto a mapped trail, and is confident of it.
        case snapped = "snapped"
    }

    /// A way of drawing the stretch.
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
        /// The trails it follows, where they have names.
        public var trailNames: [String]

        public init(id: Int, points: [RouteCoordinate], trailNames: [String] = []) {
            self.id = id
            self.points = points
            self.trailNames = trailNames
        }
    }

    public var id: Int
    public var kind: Kind
    /// The trail the stretch was matched to, where it has a name.
    public var trailName: String?
    /// How long the recording went without a fix across it, for a gap.
    public var unobservedSeconds: Double?
    /// Whether a mapped route was found across a gap. `true` for a stretch
    /// that is not one.
    public var isBridged: Bool
    /// How the stretch was drawn when the hike was saved: the answer that
    /// needs no asking. An ambiguous stretch keeps the measurement, a
    /// confident one the trail, and a gap the mapped route where there is
    /// one.
    public var savedChoice: Choice
    /// The stretch's points in the line as it was saved.
    public var savedRange: ClosedRange<Int>
    /// The fixes it spans in the recorded trace.
    public var rawRange: ClosedRange<Int>
    public var alternatives: [Alternative]
    /// How the stretch is drawn now.
    public var choice: Choice
    /// Whether the hiker has looked: answered for it, or said the line is
    /// right as it is.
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

    /// Every way the stretch can be drawn, in the order it is offered. A gap
    /// no mapped route crosses has one, which makes it a notice and not a
    /// question.
    public var availableChoices: [Choice] {
        switch kind {
        case .snapped: [.matched, .gps]
        case .ambiguous: [.gps] + alternatives.map { .alternative($0.id) }
        case .gap: isBridged ? [.matched, .gps] : [.gps]
        }
    }

    /// Whether there is anything to choose between.
    public var isQuestion: Bool { availableChoices.count > 1 }
}

nonisolated public struct RouteAssembly: Codable, Equatable, Sendable {
    /// One piece of the line, in order.
    public enum Piece: Codable, Equatable, Sendable {
        /// A ``RouteCheck``, by its id.
        case check(Int)
        /// Points of the line as it was saved that no check covers.
        case kept(ClosedRange<Int>)
    }

    /// Which first point of a piece is the point the line already ends
    /// with, drawn again, and written once — see ``RouteAssembly/join``.
    public enum Join: String, Codable, Sendable {
        /// The same fix, wherever each piece draws it — see
        /// ``RouteAssembly/isSameFix(_:_:)``.
        case fix = "fix"
        /// The same spot, within ``RouteAssembly/joinMeters``, and nothing
        /// else: how a 1.7 build joined them.
        case place = "place"

        /// Whether `next`, the first point of a piece, is `last`, the point
        /// the line already ends with.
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

    /// The line rebuilt under the choices that stand.
    public struct Line: Equatable, Sendable {
        public let route: [RouteCoordinate]
        /// Where each check's stretch is in ``route``, by its id.
        public let checkRanges: [Int: ClosedRange<Int>]
        /// Where each of the assembly's ``RouteAssembly/pieces`` is in
        /// ``route``, in their order, or `nil` for one that drew nothing.
        /// Two pieces share the fix they meet at — see
        /// ``RouteAssembly/isSameFix(_:_:)`` — unless their points there say
        /// nothing of when they were recorded and stand apart, when they are
        /// joined by a leg of their own that neither piece holds. Joined by
        /// place (``RouteAssembly/Join/place``), they share a point only
        /// where both stand on it.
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

    /// How many points the alternatives of one assembly may carry between
    /// them. About a hundred bytes a point as JSON, in a record whose fields
    /// have to add up to less than a megabyte.
    public static let maximumAlternativeCoordinates = 1500

    /// How near two pieces' meeting points have to stand to be one point
    /// where neither says when it was recorded — see ``isSameFix(_:_:)`` —
    /// and in an assembly joined by place (``Join/place``).
    public static let joinMeters = 0.05

    public var pieces: [Piece]
    public var checks: [RouteCheck]
    /// How the pieces were joined when the line was saved, and so how
    /// ``line(saved:raw:)`` joins them again: ``Join/fix`` for every assembly
    /// Stop makes now.
    ///
    /// A record a 1.7 build wrote says nothing of it: a reading of older data
    /// that *Schema and migration policy* in AGENTS.md would not keep, kept
    /// because data a build on the App Store wrote has to survive an update.
    /// That build joined pieces by place, wrote a fix twice wherever a stretch
    /// on the trail met one drawn as its fixes, and measured the hike's trim
    /// and steps (see `RouteEdit`) along the line it put together so. Joined
    /// by the fix, that line loses a connector of a few metres at each such
    /// join: every cut and step past one moves along it, a step past the new
    /// end is lost, and the line it saved no longer rebuilds as itself. So
    /// such a record is joined by place, its doubled fixes with it, unless
    /// the two joins draw it alike (``earlierJoin(pieces:checks:)``), when
    /// nothing measured on it can move and the fix joins it.
    ///
    /// A 1.7 build knows only place, and reads a record this build wrote by
    /// it too. Once an answer has changed here, its connectors come back on
    /// that device, and a cut saved here past one stands a few metres off
    /// there; nothing on this side can keep that build to a rule it does not
    /// know. A record it writes again loses this key, and reads here by
    /// what that build drew.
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

    /// How a record a 1.7 build wrote is joined — see ``join``. By the fix
    /// where every answer stands as it was saved and each piece begins on
    /// the point of the saved line the piece before it ends on: each piece
    /// is then drawn from the saved line, every pair meets on the very same
    /// point, both joins write it once, and the two lines are one. That
    /// holds for every assembly Stop makes now, which a 1.7 build's *Looks
    /// Good* writes again without this key, and for a 1.7 hike whose pieces
    /// all met within a few centimetres. By place otherwise: a piece that
    /// begins on the point after the last one's end is a fix that build
    /// wrote twice, and an answer it changed was drawn, and measured on,
    /// with its connectors.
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

    /// How many stretches the hiker has not looked at yet.
    public var uncheckedCount: Int { checks.count { !$0.isChecked } }

    /// Whether every stretch is drawn the way it was saved.
    public var isAsSaved: Bool { checks.allSatisfy { $0.choice == $0.savedChoice } }

    /// Every stretch back to the way it was saved, the hiker's looks kept.
    public var asSaved: Self {
        var reset = self
        for index in reset.checks.indices { reset.checks[index].choice = reset.checks[index].savedChoice }
        return reset
    }

    /// Whether every stretch can be drawn the way it is answered from `raw`
    /// — see ``canDraw(_:of:raw:)``.
    public func isDrawable(raw: [RouteCoordinate]) -> Bool {
        checks.allSatisfy { Self.canDraw($0.choice, of: $0, raw: raw) }
    }

    /// Whether `check` can be drawn under `choice` from the recorded trace
    /// `raw`: as it was saved, always; as one of its alternatives, which
    /// travel with it; as its fixes only where `raw` holds them — see the
    /// file header.
    ///
    /// A hike that kept no trace kept none because its saved line never left
    /// it, so no stretch of it was saved as anything but its fixes, and
    /// drawing one as its fixes is drawing it as it was saved.
    public static func canDraw(_ choice: RouteCheck.Choice, of check: RouteCheck, raw: [RouteCoordinate]) -> Bool {
        guard choice != check.savedChoice else { return true }
        switch choice {
        case .matched:
            // Only ever the saved choice: a stretch saved as its fixes has
            // no mapped trail kept for it.
            return false
        case .alternative(let id):
            return check.alternatives.contains { $0.id == id && !$0.points.isEmpty }
        case .gps:
            return check.rawRange.lowerBound >= 0 && check.rawRange.upperBound < raw.count
        }
    }

    /// The line under the choices that stand — see the file header.
    ///
    /// A stretch that cannot be drawn under its choice (see
    /// ``canDraw(_:of:raw:)``) keeps the points it was saved with, so the
    /// line is never shorter than it was; a caller about to keep the line
    /// asks ``isDrawable(raw:)`` first.
    ///
    /// - Parameters:
    ///   - saved: The line as it was saved at Stop.
    ///   - raw: The recorded trace, or nothing where the hike kept none
    ///     because its saved line never left it.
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

    /// The points one check's stretch is drawn with under the choice it has.
    public static func stretch(
        of check: RouteCheck,
        saved: [RouteCoordinate],
        raw: [RouteCoordinate]
    ) -> [RouteCoordinate] {
        stretch(of: check, choosing: check.choice, saved: saved, raw: raw)
    }

    /// The points one check's stretch would be drawn with under `choice`.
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
            // A straight line across ground nobody observed is no measurement
            // whichever way it was chosen, so it says so on the point it
            // arrives at — see ``RouteProvenance``.
            if check.kind == .gap, fixes.count > 1 { fixes[fixes.count - 1].provenance = .inferred }
            return fixes
        }
    }

    private static func slice(_ points: [RouteCoordinate], _ range: ClosedRange<Int>) -> [RouteCoordinate] {
        guard range.lowerBound >= 0, range.upperBound < points.count else { return [] }
        return Array(points[range])
    }

    /// Whether `next`, the first point of a stretch, is `last`, the point the
    /// line already ends with, drawn again: the fix the two stretches meet
    /// at, which the line writes once.
    ///
    /// The one rule for it wherever a recording's line is joined end to end:
    /// the matcher's legs resolved at Stop, the pieces Stop keeps of them,
    /// and the line put together again here. The three have to agree, or a
    /// piece names points of some other line, and Stop keeps no assembly
    /// that does not rebuild the line it saved.
    ///
    /// A fix can stand in two places. A stretch the matcher moved onto the
    /// trail draws it on the trail, and one drawn as its fixes draws it
    /// where it was recorded, a few metres off: a confident stretch beside
    /// an ambiguous one, or beside a gap nothing bridged, meets it like that
    /// at each end. Both carry the time the fix was recorded, so that is
    /// what makes them one. Matched by place alone, both were kept: a
    /// connector nobody walked, a step of no seconds for anything that
    /// divides by time, and a kink in the line. The line keeps the point it
    /// already has, the one whose leg arrives at the fix, and so the one
    /// whose ``RouteCoordinate/provenance`` and ``RouteCoordinate/boundary``
    /// say how it was reached — except at a fix the walk resumed at
    /// (``isResumedAt(_:_:)``), which the stretch after it draws.
    ///
    /// Without one time on both (a point drawn where nobody recorded the
    /// hiker carries none), two points are one fix only where one stands on
    /// the other, within ``joinMeters``, and they agree on whether a pause
    /// arrives there, so a pause is never written over.
    public static func isSameFix(_ last: RouteCoordinate, _ next: RouteCoordinate) -> Bool {
        if let recorded = last.timestamp, recorded == next.timestamp { return true }
        return last.isPauseBoundary == next.isPauseBoundary
            && RouteGeometry.distanceMeters(from: last.clCoordinate, to: next.clCoordinate) <= joinMeters
    }

    /// Whether the fix two stretches meet at, `last` as the one before draws
    /// it and `next` as the one after does, is where the walk resumed after
    /// a pause, so that the line draws it as `next` does.
    ///
    /// Everywhere else the line keeps `last` (``isSameFix(_:_:)``), because
    /// the fix ends walking as much as it begins it. A pause is no trail and
    /// no distance (``RouteBoundary``), so the fix it arrives at begins the
    /// walking after it and ends nothing. The paused leg before it is drawn
    /// straight between whatever the walking either side drew, and that is
    /// where its last point comes from. Kept, it held the walk after a pause
    /// on the trail when that walk was handed back to its fixes, as much as
    /// the candidate radius from where it was recorded, and changed that
    /// walk's length. Both points say a pause arrives there.
    ///
    /// The matcher's legs resolved at Stop go by the same rule, so Stop and
    /// the line put together again here agree. Where every answer stands as
    /// it was saved, both stand where the matcher put the fix, so the line
    /// Stop saves stands where it did.
    public static func isResumedAt(_ last: RouteCoordinate, _ next: RouteCoordinate) -> Bool {
        last.isPauseBoundary && next.isPauseBoundary
    }

    /// Appends `stretch`, writing the point it shares with the line's end
    /// once — see ``isSameFix(_:_:)`` and ``isResumedAt(_:_:)``, or
    /// ``Join/place`` for a 1.7 build's, which kept the line's end wherever
    /// it joined.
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
