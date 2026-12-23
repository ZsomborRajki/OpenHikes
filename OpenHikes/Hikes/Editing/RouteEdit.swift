//
//  RouteEdit.swift
//  OpenHikes
//
//  What a hike remembers of its edits: what it was before the first one, for
//  *Revert to Original*, and what its line is now derived from.
//
//  The figures kept beside ``Hike/originalRoute`` are the ones the line cannot
//  give again: a recording's distance leaves out the windows it stood still in,
//  and its walk ends at Stop, which can be long after its last point.
//
//  One synced column of JSON, so an edit made on the phone can be reverted on
//  the iPad and a new field costs no schema change.
//
//  It describes only the line the last edit saved (``lineRevision``). A 1.6
//  build's maker, or a CloudKit conflict, can put another line beside it, and
//  rebuilt from this record that line would be lost. So a record that no longer
//  describes the hike's line starts over from that line (``rebased``).
//

import Foundation
import OpenHikesData

nonisolated struct RouteEdit: Codable, Equatable, Sendable {
    /// As Stop wrote it: see ``HikeWalk/recorded(_:prepared:)``.
    struct RecordedWalk: Codable, Equatable, Sendable {
        var startedAt: Date
        var endedAt: Date
        var activeSeconds: Double
        var coveredIntervals: [Double]
        var furthestDistanceMeters: Double
        var routeDistanceMeters: Double
        var routeRevision: String?
    }

    /// The ends of a line that were not walked: see ``RouteCarriedEnds``. Kept
    /// so the hike's screen can say so without reading the line.
    struct NotOnFoot: Codable, Equatable, Sendable {
        var leadingMeters: Double?
        var trailingMeters: Double?
        /// Whether the hiker has looked. A ride on a cable car can be right.
        var isChecked = false

        var totalMeters: Double { (leadingMeters ?? 0) + (trailingMeters ?? 0) }

        init?(_ ends: RouteCarriedEnds, isChecked: Bool = false) {
            guard !ends.isEmpty else { return nil }
            leadingMeters = ends.leading?.carriedMeters
            trailingMeters = ends.trailing?.carriedMeters
            self.isChecked = isChecked
        }
    }

    /// A value of their own, so that a record written before there were steps
    /// reads as one with none.
    struct Steps: Codable, Equatable, Sendable {
        var made: [RouteStep]
    }

    /// What goes back with ``Hike/originalRoute``.
    struct Original: Codable, Equatable, Sendable {
        var distanceMeters: Double
        /// A trimmed start moves the hike's.
        var date: Date
        /// `nil` for an import, or a recording too short for one.
        var recordedWalk: RecordedWalk?
        var notOnFoot: NotOnFoot?
    }

    /// The hike before its first edit. Set exactly while there is an original
    /// to go back to.
    var original: Original?
    /// The submission the hike had when its line was last changed. A
    /// submission is write-once, so the share menu says the shared copy shows
    /// the old route.
    var editedUnderSubmissionID: String?
    /// What a recording's line was put together from, or `nil` for a hike
    /// trail matching never touched. Written by Stop, so a hike nobody has
    /// edited has it.
    var assembly: RouteAssembly?
    /// What is kept of the whole line, in metres along it, or `nil` for all of
    /// it. The whole line is the one ``assembly`` rebuilds with ``steps`` made
    /// on it, so a cut can be moved back out.
    var trim: ClosedRange<Double>?
    /// The pauses on the whole line's ends that ``trim`` takes off. Read
    /// through ``endPausesTakenOff``.
    var trimEndPauses: RouteTrim.EndPauses?
    /// What was done to the line ``assembly`` rebuilds, before ``trim`` cuts
    /// it. Read through ``routeSteps``.
    var steps: Steps?
    /// Of the line as it is drawn now.
    var notOnFoot: NotOnFoot?
    /// The line the last edit or revert saved, as
    /// ``TrailWalkRecord/routeRevision(of:)``. `nil` for a record no edit has
    /// saved.
    var lineRevision: String?

    /// An empty record keeps no column.
    var isEmpty: Bool {
        original == nil && editedUnderSubmissionID == nil && assembly == nil && trim == nil && notOnFoot == nil
            && routeSteps.isEmpty
    }

    /// Whether the line the last edit saved is still the hike's.
    func describes(_ line: [RouteCoordinate]) -> Bool {
        lineRevision.map { $0 == TrailWalkRecord.routeRevision(of: line) } ?? true
    }

    /// This record for a hike whose line it no longer describes: only what is
    /// about the hike, so the next edit keeps the line there is as its
    /// original.
    var rebased: Self {
        var kept = Self()
        kept.editedUnderSubmissionID = editedUnderSubmissionID
        return kept
    }

    var routeSteps: [RouteStep] {
        get { steps?.made ?? [] }
        set { steps = newValue.isEmpty ? nil : Steps(made: newValue) }
    }

    var endPausesTakenOff: RouteTrim.EndPauses {
        get { trimEndPauses ?? [] }
        set { trimEndPauses = newValue.isEmpty ? nil : newValue }
    }

    /// Stretches to check: see ``HikeRouteCheckNotice``.
    var uncheckedCount: Int { assembly?.uncheckedCount ?? 0 }

    var uncheckedNotOnFoot: NotOnFoot? {
        notOnFoot.flatMap { $0.isChecked ? nil : $0 }
    }

    /// Whether the hike's screen has anything to say about the line.
    var isOwedALook: Bool { uncheckedCount > 0 || uncheckedNotOnFoot != nil }

    /// Everything looked at, and nothing else changed.
    var looked: Self {
        var seen = self
        if var pieces = seen.assembly {
            for index in pieces.checks.indices { pieces.checks[index].isChecked = true }
            seen.assembly = pieces
        }
        seen.notOnFoot?.isChecked = true
        return seen
    }
}

nonisolated extension RouteEdit {
    /// Spelled out, because JSON refuses a NaN height, and one would make the
    /// whole record unwritable: the next edit would then write over the
    /// original.
    private static let nonFinite = (positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")

    static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.nonConformingFloatEncodingStrategy = .convertToString(
            positiveInfinity: nonFinite.positiveInfinity,
            negativeInfinity: nonFinite.negativeInfinity,
            nan: nonFinite.nan
        )
        return encoder
    }

    static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.nonConformingFloatDecodingStrategy = .convertFromString(
            positiveInfinity: nonFinite.positiveInfinity,
            negativeInfinity: nonFinite.negativeInfinity,
            nan: nonFinite.nan
        )
        return decoder
    }
}

extension RouteEdit.RecordedWalk {
    @MainActor
    init(_ walk: HikeWalk) {
        startedAt = walk.startedAt
        endedAt = walk.endedAt
        activeSeconds = walk.activeSeconds
        coveredIntervals = walk.coveredIntervals
        furthestDistanceMeters = walk.furthestDistanceMeters
        routeDistanceMeters = walk.routeDistanceMeters
        routeRevision = walk.routeRevision
    }

    @MainActor
    func write(to walk: HikeWalk) {
        walk.startedAt = startedAt
        walk.endedAt = endedAt
        walk.activeSeconds = activeSeconds
        walk.coveredIntervals = coveredIntervals
        walk.furthestDistanceMeters = furthestDistanceMeters
        walk.routeDistanceMeters = routeDistanceMeters
        walk.routeRevision = routeRevision
    }
}

extension Hike {
    /// `nil` also for a record that fails to decode: see
    /// ``hasUnreadableRouteEdit``.
    var routeEdit: RouteEdit? {
        get {
            guard let routeEditData else { return nil }
            return try? RouteEdit.decoder().decode(RouteEdit.self, from: routeEditData)
        }
        set {
            routeEditData = newValue.flatMap { $0.isEmpty ? nil : try? RouteEdit.encoder().encode($0) }
        }
    }

    /// A later build wrote it on another device. Taken for a hike never
    /// edited, the next save would write over the original.
    var hasUnreadableRouteEdit: Bool {
        routeEditData != nil && routeEdit == nil
    }

    /// See ``RouteEdit/editedUnderSubmissionID``, and ``Hike/drawnRouteData``
    /// for a trail a 1.6 build's maker edited.
    var isSharedCopyOutOfDate: Bool {
        guard let submission = communitySubmissionID else { return false }
        return routeEdit?.editedUnderSubmissionID == submission
            || drawnEditedUnderSubmissionID == submission
    }

    /// All this build reads of ``Hike/drawnRouteData``.
    private var drawnEditedUnderSubmissionID: String? {
        guard let drawnRouteData else { return nil }
        return (try? JSONDecoder().decode(DrawnTrailMarker.self, from: drawnRouteData))?.editedUnderSubmissionID
    }

    /// The walk Stop wrote for this recording.
    var recordedWalk: HikeWalk? {
        walks?.first { $0.endReason == .recorded }
    }
}

nonisolated private struct DrawnTrailMarker: Decodable {
    var editedUnderSubmissionID: String?
}
