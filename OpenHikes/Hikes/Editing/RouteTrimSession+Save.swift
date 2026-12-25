//
//  RouteTrimSession+Save.swift
//  OpenHikes
//
//  What *Save*, *Revert to Original* and *Looks Good* do with a visit: whether
//  the line it was made on is still the hike's, and whether Health is owed a
//  replacement. Here and not in the screen, so a suite needs no window for it.
//

import Foundation
import OpenHikesData
import SwiftData

extension RouteTrimSession {
    /// What a write needs of the screen.
    struct Destination {
        let hike: Hike
        let context: ModelContext
        /// `nil` on a launch with no Health.
        var health: HikeWorkoutAccess?
        /// The hike's line as its screens hold it, or none while a newer one
        /// is being read: see ``ShownLine/isSettled``.
        let settledLine: () -> [RouteCoordinate]
        /// Waits until ``settledLine`` answers for every save this device has
        /// heard of. Before that the hike can hold a line another context
        /// saved while its screens' line still reads as settled: see
        /// ``ShownLine/settle()``.
        var settle: () async -> Void = { /* nothing being brought in */ }
        var save: (ModelContext) throws -> Void = { try $0.save() }
    }

    /// Writes the cuts and the answers into the hike. Refused when the hike
    /// was edited on another device meanwhile, because the distances are the
    /// old line's.
    ///
    /// - Parameter shown: see ``isUnchanged(since:in:)``.
    /// - Returns: whether it landed. A refusal is in ``refusal``.
    @discardableResult func save(to destination: Destination, tappedOn shown: Int) async -> Bool {
        guard !isSaving else { return false }
        isSaving = true
        defer { isSaving = false }
        let edited = await editedLine()
        guard await isStillThere(destination) else { return false }
        guard let sources, isUnchanged(since: shown, in: destination) else {
            refuse(.lineChanged)
            return false
        }
        guard let edited else { return false }
        // The line as it was saved is saved as that, with the figures it had:
        // an edit would only come close to them.
        if edited.route == sources.saved, edited.steps.isEmpty, edited.assembly?.isAsSaved != false,
           sources.edit?.original != nil {
            return land(in: destination) { revertOutcome(in: destination, from: sources.current, replacingWorkout: $0) }
        }
        return land(in: destination) { replacingWorkout in
            RouteEditSave.write(
                edited,
                to: destination.hike,
                replacing: sources.current,
                in: destination.context,
                replacingWorkout: replacingWorkout,
                save: destination.save
            )
        }
    }

    /// Puts the original back over the line the screen showed. Refused when
    /// another line has come meanwhile.
    @discardableResult func revert(in destination: Destination) async -> Bool {
        guard !isSaving else { return false }
        isSaving = true
        defer { isSaving = false }
        // None while the line is owed, and then the screen shows the one the
        // visit was opened on.
        let settled = destination.settledLine()
        let shown = settled.isEmpty ? sources?.current ?? [] : settled
        guard await isStillThere(destination) else { return false }
        let base = destination.settledLine()
        guard base.count > 1, base == shown else {
            refuse(.lineChanged)
            return false
        }
        return land(in: destination) { revertOutcome(in: destination, from: base, replacingWorkout: $0) }
    }

    /// Says the line is right as it is: every stretch counts as looked at.
    /// Only when the answers left nothing changed, because those are Save's to
    /// keep.
    ///
    /// Refused when the hike was edited on another device meanwhile, because
    /// nobody here has seen its checks.
    ///
    /// - Parameter shown: see ``isUnchanged(since:in:)``.
    @discardableResult func confirmChecks(in destination: Destination, tappedOn shown: Int) async -> Bool {
        guard !isSaving else { return false }
        isSaving = true
        defer { isSaving = false }
        await settled()
        guard await isStillThere(destination) else { return false }
        guard let sources, !hasChanges else { return false }
        guard sources.recordData != nil, isUnchanged(since: shown, in: destination) else {
            refuse(.lineChanged)
            return false
        }
        guard let edit = RouteEditSave.markChecked(destination.hike, in: destination.context, save: destination.save)
        else { return false }
        // The line has not moved, so nothing reloads this visit.
        let looked = RouteEditSources(
            current: sources.current,
            saved: sources.saved,
            raw: sources.raw,
            edit: edit,
            recordData: destination.hike.routeEditData
        )
        adopt(looked)
        return true
    }

    /// Settles the hike's line, and answers whether the hike is still there to
    /// write to. One deleted on another device closes the screen, so there is
    /// nobody to tell.
    private func isStillThere(_ destination: Destination) async -> Bool {
        await destination.settle()
        return destination.hike.isAttached
    }

    /// Whether the hike still holds the line and the record the screen
    /// showed: another device's edit can land before the screen reloads. The
    /// record is asked for too, because an answer for a stretch the trim cuts
    /// off changes nothing else. By its bytes: see
    /// ``RouteEditSources/recordData``.
    ///
    /// - Parameter shown: the ``sourcesRevision`` the button was drawn over.
    ///   Taken there, because a reload queued at the tap lands before the tap
    ///   is acted on.
    private func isUnchanged(since shown: Int, in destination: Destination) -> Bool {
        guard let sources, sourcesRevision == shown, destination.settledLine() == sources.current else { return false }
        return sources.recordData == nil || destination.hike.routeEditData == sources.recordData
    }

    private func revertOutcome(
        in destination: Destination,
        from base: [RouteCoordinate],
        replacingWorkout: Bool
    ) -> RouteEditOutcome {
        RouteEditSave.revert(
            destination.hike,
            from: base,
            in: destination.context,
            replacingWorkout: replacingWorkout,
            save: destination.save
        )
    }

    /// Makes `commit`, told whether it replaces the hike's workout, and fires
    /// the replacement off once the save has landed: Health must never
    /// describe a line this app does not hold.
    private func land(
        in destination: Destination,
        _ commit: (_ replacingWorkout: Bool) -> RouteEditOutcome
    ) -> Bool {
        let health = destination.health
        let replacing = health.map { RouteEditWorkout.isOwed(for: destination.hike, in: $0.defaults) } ?? false
        switch commit(replacing) {
        case .refused(let refusal):
            refuse(refusal)
            return false
        case .saved:
            if replacing, let health {
                workoutReplacement = RouteEditWorkout.replace(of: destination.hike.id, through: health)
            }
            return true
        }
    }
}

extension RouteTrimSession.Destination {
    /// A line still being read is no line to write against.
    init(hike: Hike, context: ModelContext, health: HikeWorkoutAccess?, line: ShownLine) {
        self.init(
            hike: hike,
            context: context,
            health: health,
            settledLine: { [line] in line.isSettled ? line.current?.route ?? [] : [] },
            settle: { [line] in await line.settle() }
        )
    }
}
