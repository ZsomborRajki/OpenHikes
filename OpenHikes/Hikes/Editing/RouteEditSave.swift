//
//  RouteEditSave.swift
//  OpenHikes
//
//  Writes an edited line into its hike, and puts the original back. The same
//  row, so every walk, place, photograph, widget pin and publication still
//  points at the hike. Beside the line, an edit rewrites:
//
//  - The hike's distance, which loses what the cut took and is not measured
//    again: a recording's leaves out the windows it stood still in, and nothing
//    saved says where those were.
//  - The original, written by the first edit alone, unless another writer has
//    replaced the line since (``RouteEdit/rebased``).
//  - The recording's own walk, because it is the line. Every other walk was
//    measured against the line of its day, and stays.
//  - What described the old line, emptied so that the next open measures the
//    new one.
//  - The line Health is owed, in the same save: see ``RouteEditWorkout``.
//
//  A place stays on the hike wherever the line now ends, and a photograph from
//  a stretch that was cut stays in the gallery.
//
//  A refused save is rolled back, and then put back by hand where the rollback
//  left something: see ``Unedited/putBack(into:)``.
//

import Foundation
import OpenHikesData
import os
import SwiftData

/// Measured off the main actor, so the save has nothing to work out.
nonisolated struct EditedLine: Equatable, Sendable {
    struct Cuts: Equatable, Sendable {
        /// In metres along the whole line, or `nil` for all of it: see
        /// ``RouteEdit/trim``.
        var range: ClosedRange<Double>?
        /// See ``RouteTrim/EndPauses``.
        var takingOff: RouteTrim.EndPauses = []

        /// The ends of a whole line `wholeMeters` long that these take
        /// anything off.
        func ends(alongWholeOf wholeMeters: Double) -> Set<RouteTrimHandle> {
            guard let range else { return [] }
            return Set([RouteTrimHandle.start, .end].filter { handle in
                let meters = handle == .start ? range.lowerBound : range.upperBound
                return handle.isCut(at: meters, alongWholeOf: wholeMeters, takingOff: takingOff)
            })
        }
    }

    /// What a save does to the clock at one end of the walk: the hike's date
    /// at its start, and the recording's own walk at both.
    ///
    /// Moved only by a cut, never by an answer: a stretch drawn as its fixes
    /// has a first point of its own, and the walk still began when Start was
    /// pressed.
    enum ClockEnd: Equatable, Sendable {
        /// Not cut, or cut where it already was.
        case unchanged
        /// Cut, so the walk begins or ends at the cut's own time.
        case cut(Date)
        /// An earlier cut is gone, so the end goes back to the original's: see
        /// ``RouteEdit/Original``.
        case uncut
    }

    let route: [RouteCoordinate]
    /// The line Health's workout is written from. Where a step took this
    /// line's clock, the line before that step, less what this one no longer
    /// goes through.
    let workoutRoute: [RouteCoordinate]
    let lengthMeters: Double
    /// Less than nothing for an edit that gives ground back.
    let removedMeters: Double
    /// The same in recorded time, carried through the steps: see
    /// ``recordedSeconds(of:cutTo:)``.
    let removedSeconds: TimeInterval
    /// Of the new line: see ``TrailWalkRecord/routeRevision(of:)``.
    let revision: String
    let start: ClockEnd
    let end: ClockEnd
    let cuts: Cuts
    /// Made on the whole line, before the cuts.
    let steps: [RouteStep]
    /// `nil` for a hike with no stretches to check.
    let assembly: RouteAssembly?
    let notOnFoot: RouteEdit.NotOnFoot?

    /// The line of `applied` cut down to `cuts`, or `nil` when that leaves no
    /// line.
    ///
    /// - Parameters:
    /// - applied: The whole line under the answers of `assembly`, with `steps`
    ///   made on it.
    /// - steps: The steps `applied` has made.
    /// - distances: ``RouteTrim/distances(along:)`` of its line.
    /// - cuts: Where the kept line begins and ends on it.
    /// - current: The line the hike has now.
    /// - cutBefore: The ends the hike's trim had already cut.
    /// - assembly: The whole line's pieces, for a hike that has any.
    /// - recordedBefore: The recorded time of the line the hike has now, or
    ///   `nil` to read it off `current`.
    init?(
        _ applied: RouteSteps.Applied,
        steps: [RouteStep],
        distances: [Double],
        cuts: Cuts,
        replacing current: [RouteCoordinate],
        cutBefore: Set<RouteTrimHandle> = [],
        assembly: RouteAssembly? = nil,
        recordedBefore: TimeInterval? = nil
    ) {
        let kept = cuts.range.map { range in
            RouteTrim.trimmed(applied.route, distances: distances, keeping: range, takingOff: cuts.takingOff)
        } ?? applied.route
        guard kept.count > 1 else { return nil }
        let length = kept.lengthMeters
        guard length > 0 else { return nil }
        route = kept
        workoutRoute = applied.clockedRoute.isEmpty ? kept : RouteSteps.walked(applied.clockedRoute, stillOn: kept)
        lengthMeters = length
        removedMeters = current.lengthMeters - length
        // A line with no times leaves the walk's time as it was.
        let before = recordedBefore ?? RouteTrim.recordedSeconds(of: current)
        let now = Self.recordedSeconds(of: applied, cutTo: kept)
        removedSeconds = before > 0 && now > 0 ? before - now : 0
        revision = TrailWalkRecord.routeRevision(of: kept)
        let cutNow = cuts.ends(alongWholeOf: distances.last ?? 0).union(applied.movedEnds)
        start = Self.clock(
            isCut: cutNow.contains(.start),
            wasCut: cutBefore.contains(.start),
            at: kept.first?.timestamp,
            before: current.first?.timestamp
        )
        end = Self.clock(
            isCut: cutNow.contains(.end),
            wasCut: cutBefore.contains(.end),
            at: kept.last?.timestamp,
            before: current.last?.timestamp
        )
        self.cuts = cuts
        self.steps = steps
        self.assembly = assembly
        // A save is a look: the hiker has had the line in front of them.
        notOnFoot = RouteEdit.NotOnFoot(
            RouteCarriedEnds.found(in: kept, distances: RouteTrim.distances(along: kept)),
            isChecked: true
        )
    }

    /// What the steps carried, less what the cuts take off. A line turned
    /// round has no clock and is no less a walk for it: see *The clock a step
    /// leaves* in `RouteStep.swift`.
    static func recordedSeconds(
        of applied: RouteSteps.Applied,
        cutTo kept: [RouteCoordinate]
    ) -> TimeInterval {
        applied.recordedSeconds + RouteTrim.recordedSeconds(of: kept) - RouteTrim.recordedSeconds(of: applied.route)
    }

    /// - Parameters:
    /// - time: The time on the kept line's point at that end.
    /// - before: The time on the point the hike's line has there now.
    private static func clock(isCut: Bool, wasCut: Bool, at time: Date?, before: Date?) -> ClockEnd {
        guard isCut else { return wasCut ? .uncut : .unchanged }
        // Nor does a line with no times move the clock.
        guard let time, !wasCut || time != before else { return .unchanged }
        return .cut(time)
    }
}

enum RouteEditRefusal: LocalizedError, Equatable, Sendable {
    /// Edited on another of the hiker's devices while the editor was open.
    case lineChanged
    /// A later build wrote the edit record: see
    /// ``Hike/hasUnreadableRouteEdit``. No sync will make it read, only
    /// updating the app here.
    case newerVersion
    /// See ``RouteReroute``.
    case noMappedWay
    /// iCloud has brought the hike and not yet its original line.
    case noOriginal
    /// The same, of the original or of the recorded trace an answer is drawn
    /// from. The cuts and the stretches are measured on those.
    case notHereYet
    /// No diagnostic, as in ``TrailDraftRefusal/notSaved``.
    case notSaved
    /// Past ``RouteSteps/maximumPathCoordinates``.
    case tooMuchToKeep

    /// Whether no change to the route can be saved here yet, so *Edit Route*
    /// closes with the alert.
    var closesTheEditor: Bool {
        switch self {
        case .newerVersion, .notHereYet: true
        case .lineChanged, .noMappedWay, .noOriginal, .notSaved, .tooMuchToKeep: false
        }
    }

    var errorDescription: String? {
        switch self {
        case .lineChanged, .notSaved: String(localized: "This route couldn’t be saved.")
        case .noOriginal: String(localized: "The original route couldn’t be restored.")
        case .notHereYet, .newerVersion: String(localized: "This route can’t be edited yet.")
        case .noMappedWay: String(localized: "No trail was found between these points.")
        case .tooMuchToKeep: String(localized: "This stretch is too long to redraw.")
        }
    }

    var recoverySuggestion: String? {
        switch self {
        case .lineChanged:
            String(localized: "The route changed while you were editing it. Check it, then try again.")
        case .noOriginal, .notHereYet:
            String(localized: "It isn’t on this device yet. Try again once iCloud has caught up.")
        case .newerVersion:
            String(localized: "It was edited in a newer version of OpenHikes. Update the app here to edit it.")
        case .notSaved:
            String(localized: "Your hike wasn’t changed. Check that the device has storage available, then try again.")
        case .noMappedWay:
            String(localized: "Move the handles onto mapped trails, or straighten the stretch instead.")
        case .tooMuchToKeep:
            String(localized: "Pick a shorter stretch, or undo an earlier change first.")
        }
    }
}

enum RouteEditOutcome: Equatable, Sendable {
    case refused(RouteEditRefusal)
    /// With the line Health's workout is written from: see
    /// ``EditedLine/workoutRoute``.
    case saved([RouteCoordinate])
}

enum RouteEditSave {
    nonisolated private static let logger = Logger(subsystem: "OpenHikes", category: "RouteEdit")

    /// Writes `edited` in place of `line`: see the header for what goes with
    /// it.
    ///
    /// - Parameter line: the hike's line as the editor read it, which the
    ///   caller has checked is still the hike's. Reading it here would decode
    ///   it on the main actor.
    /// - Parameter replacingWorkout: see ``RouteEditWorkout/isOwed(for:in:)``.
    ///   A line already owed is replaced whatever this says.
    @discardableResult static func write(
        _ edited: EditedLine,
        to hike: Hike,
        replacing line: [RouteCoordinate],
        in context: ModelContext,
        replacingWorkout: Bool = false,
        save: (ModelContext) throws -> Void = { try $0.save() }
    ) -> RouteEditOutcome {
        guard edited.route.count > 1 else { return .refused(.notSaved) }
        // Or this would pass for a first edit, and write over the original.
        guard !hike.hasUnreadableRouteEdit else { return .refused(.newerVersion) }
        guard commitPending(in: context, save: save) else { return .refused(.notSaved) }
        // A record that no longer describes the line starts over from it: see
        // ``RouteEdit/rebased``.
        let stored = hike.routeEdit
        let isRebased = stored.map { !$0.describes(line) } ?? false
        var edit = stored.map { isRebased ? $0.rebased : $0 } ?? RouteEdit()
        // The original is read only where this edit writes it, and there is
        // one to put back.
        let before = Unedited(
            hike,
            route: line,
            original: edit.original == nil ? .was(isRebased ? hike.originalRoute : []) : .untouched
        )
        if edit.original == nil {
            hike.originalRoute = line
            edit.original = RouteEdit.Original(
                distanceMeters: hike.distanceMeters,
                date: hike.date,
                recordedWalk: before.walk?.figures,
                notOnFoot: edit.notOnFoot
            )
        }
        edit.editedUnderSubmissionID = hike.communitySubmissionID
        edit.assembly = edited.assembly ?? edit.assembly
        edit.trim = edited.cuts.range
        edit.endPausesTakenOff = edited.cuts.takingOff
        edit.routeSteps = edited.steps
        edit.notOnFoot = edited.notOnFoot
        edit.lineRevision = edited.revision
        hike.routeEdit = edit
        replaceLine(of: hike, with: edited.route, before: before)
        hike.distanceMeters = max(0, min(edited.lengthMeters, hike.distanceMeters - edited.removedMeters))
        moveClocks(of: hike, walk: before.walk?.row, to: edited, original: edit.original)
        if let walk = before.walk?.row {
            walk.activeSeconds = max(0, walk.activeSeconds - edited.removedSeconds)
            walk.coveredIntervals = [0, edited.lengthMeters]
            walk.furthestDistanceMeters = edited.lengthMeters
            walk.routeDistanceMeters = edited.lengthMeters
            walk.routeRevision = edited.revision
        }
        return commit(
            hike,
            to: edited.workoutRoute,
            before: before,
            replacingWorkout: replacingWorkout,
            in: context,
            save: save
        )
    }

    /// Puts back the line `hike` had before its first edit, with the figures
    /// that were its. The parameters are
    /// ``write(_:to:replacing:in:replacingWorkout:save:)``'s.
    @discardableResult static func revert(
        _ hike: Hike,
        from line: [RouteCoordinate],
        in context: ModelContext,
        replacingWorkout: Bool = false,
        save: (ModelContext) throws -> Void = { try $0.save() }
    ) -> RouteEditOutcome {
        guard var edit = hike.routeEdit, let original = edit.original else { return .refused(.noOriginal) }
        // The original of a line another writer has replaced is not this
        // one's: see ``RouteEdit/describes(_:)``.
        guard edit.describes(line) else { return .refused(.noOriginal) }
        // On the main actor, on the tap that asks for it: the only read there
        // is.
        let originalRoute = hike.originalRoute
        guard originalRoute.count > 1 else { return .refused(.noOriginal) }
        guard commitPending(in: context, save: save) else { return .refused(.notSaved) }
        let before = Unedited(hike, route: line, original: .was(originalRoute))
        replaceLine(of: hike, with: originalRoute, before: before)
        hike.originalRoute = []
        hike.distanceMeters = original.distanceMeters
        hike.date = original.date
        if let walk = before.walk?.row { original.recordedWalk?.write(to: walk) }
        edit.original = nil
        // The looks stay: a stretch answered for once is not asked about
        // again.
        edit.assembly = edit.assembly?.asSaved
        edit.trim = nil
        edit.endPausesTakenOff = []
        edit.routeSteps = []
        edit.notOnFoot = original.notOnFoot
        edit.notOnFoot?.isChecked = true
        // A revert moves the line too, so a copy shared of the edited one is
        // now out of date.
        edit.editedUnderSubmissionID = hike.communitySubmissionID
        edit.lineRevision = TrailWalkRecord.routeRevision(of: originalRoute)
        hike.routeEdit = edit
        return commit(
            hike,
            to: originalRoute,
            before: before,
            replacingWorkout: replacingWorkout,
            in: context,
            save: save
        )
    }

    /// Says the hiker has looked at everything they were asked to, and changes
    /// nothing else.
    ///
    /// - Returns: the edit record as it now stands, or `nil` when the store
    ///   refused to keep it.
    @discardableResult static func markChecked(
        _ hike: Hike,
        in context: ModelContext,
        save: (ModelContext) throws -> Void = { try $0.save() }
    ) -> RouteEdit? {
        guard let edit = hike.routeEdit?.looked, edit.isOwedALook == false, hike.routeEdit?.isOwedALook == true else {
            return hike.routeEdit
        }
        let before = hike.routeEditData
        hike.routeEdit = edit
        do {
            try save(context)
            return edit
        } catch {
            if hike.routeEditData != before { hike.routeEditData = before }
            log(error)
            return nil
        }
    }

    /// See ``EditedLine/ClockEnd``.
    private static func moveClocks(
        of hike: Hike,
        walk: HikeWalk?,
        to edited: EditedLine,
        original: RouteEdit.Original?
    ) {
        let walked = original?.recordedWalk
        switch edited.start {
        case .unchanged:
            break
        case .cut(let time):
            hike.date = time
            walk?.startedAt = time
        case .uncut:
            if let original { hike.date = original.date }
            if let walked { walk?.startedAt = walked.startedAt }
        }
        switch edited.end {
        case .unchanged: break
        case .cut(let time): walk?.endedAt = time
        case .uncut: if let walked { walk?.endedAt = walked.endedAt }
        }
    }

    // MARK: The commit

    /// In a commit of its own: this is the shared main context, and a rename
    /// waiting there for its autosave is not this edit's to roll back.
    /// ``HikeDeletion/delete(_:store:workouts:save:)`` does the same.
    private static func commitPending(in context: ModelContext, save: (ModelContext) throws -> Void) -> Bool {
        do {
            if context.hasChanges { try save(context) }
            return true
        } catch {
            log(error)
            return false
        }
    }

    private static func replaceLine(of hike: Hike, with route: [RouteCoordinate], before: Unedited) {
        hike.replaceRoute(with: route)
        // Or a 1.6 build would reopen that drawing over this line: see
        // ``Hike/drawnRouteData``.
        if hike.drawnRouteData != nil { hike.drawnRouteData = nil }
        hike.surfaceMetersByCategory = [:]
        hike.difficultyMetersByGrade = [:]
        if before.climb != nil || before.descent != nil {
            hike.climbMeters = nil
            hike.descentMeters = nil
        }
        if before.elevationRevision != nil { hike.elevationRouteRevision = nil }
    }

    /// The edit and the line it owes Health, in one save.
    private static func commit(
        _ hike: Hike,
        to route: [RouteCoordinate],
        before: Unedited,
        replacingWorkout: Bool,
        in context: ModelContext,
        save: (ModelContext) throws -> Void
    ) -> RouteEditOutcome {
        let unfiled = RouteEditWorkout.file(
            route,
            distanceMeters: hike.distanceMeters,
            for: hike,
            replacing: replacingWorkout
        )
        do {
            try save(context)
            return .saved(route)
        } catch {
            context.rollback()
            before.putBack(into: hike)
            unfiled?.putBack()
            log(error)
            return .refused(.notSaved)
        }
    }

    private static func log(_ error: any Error) {
        logger.error("An edited route could not be saved: \(error.localizedDescription, privacy: .public)")
    }

    /// Every column an edit writes, as it found them.
    private struct Unedited {
        struct Walk {
            let row: HikeWalk
            let figures: RouteEdit.RecordedWalk
        }

        enum Original {
            /// Not written by the edit, so neither read nor put back.
            case untouched
            case was([RouteCoordinate])
        }

        let route: [RouteCoordinate]
        let original: Original
        let distance: Double
        let date: Date
        let edit: Data?
        let drawn: Data?
        let surface: [String: Double]
        let difficulty: [String: Double]
        let climb: Double?
        let descent: Double?
        let elevationRevision: String?
        let walk: Walk?

        init(_ hike: Hike, route: [RouteCoordinate], original: Original) {
            self.route = route
            self.original = original
            distance = hike.distanceMeters
            date = hike.date
            edit = hike.routeEditData
            drawn = hike.drawnRouteData
            surface = hike.surfaceMetersByCategory
            difficulty = hike.difficultyMetersByGrade
            climb = hike.climbMeters
            descent = hike.descentMeters
            elevationRevision = hike.elevationRouteRevision
            walk = hike.recordedWalk.map { Walk(row: $0, figures: RouteEdit.RecordedWalk($0)) }
        }

        /// Writes back what the rollback left as the edit wrote it, and
        /// nothing else. How much that is depends on the OS: on iOS 18.6 all
        /// of it, on iOS 27.0 none.
        ///
        /// Each value is compared first, because `@Model` filters no
        /// same-value write. One written anyway leaves the hike changed in the
        /// shared context, whose next save would put these values over what
        /// another context has saved since.
        func putBack(into hike: Hike) {
            if hike.route != route { hike.replaceRoute(with: route) }
            if case .was(let originalRoute) = original, hike.originalRoute != originalRoute {
                hike.originalRoute = originalRoute
            }
            if hike.distanceMeters != distance { hike.distanceMeters = distance }
            if hike.date != date { hike.date = date }
            if hike.routeEditData != edit { hike.routeEditData = edit }
            if hike.drawnRouteData != drawn { hike.drawnRouteData = drawn }
            if hike.surfaceMetersByCategory != surface { hike.surfaceMetersByCategory = surface }
            if hike.difficultyMetersByGrade != difficulty { hike.difficultyMetersByGrade = difficulty }
            if hike.climbMeters != climb { hike.climbMeters = climb }
            if hike.descentMeters != descent { hike.descentMeters = descent }
            if hike.elevationRouteRevision != elevationRevision { hike.elevationRouteRevision = elevationRevision }
            if let walk, RouteEdit.RecordedWalk(walk.row) != walk.figures { walk.figures.write(to: walk.row) }
        }
    }
}
