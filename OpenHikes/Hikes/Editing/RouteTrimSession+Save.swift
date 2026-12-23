//
//  RouteTrimSession+Save.swift
//  OpenHikes
//
//  What *Save*, *Revert to Original* and *Looks Good* do with a visit: whether
//  the line it was made on is still the hike's, and whether Health is owed a
//  replacement. Here and not in the screen, whose body no hosted suite
//  evaluates.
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
        var health: RouteEditWorkout.Health?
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

    /// Writes the cuts and the answers into the hike. Refused when the line
    /// was edited on another device meanwhile, because the distances are the
    /// old line's.
    ///
    /// - Returns: whether it landed. A refusal is in ``refusal``.
    @discardableResult func save(to destination: Destination) async -> Bool {
        guard !isSaving else { return false }
        isSaving = true
        defer { isSaving = false }
        let shown = sourcesRevision
        let edited = await editedLine()
        // A load that landed meanwhile has already put the newer line in
        // ``sources``.
        guard sourcesRevision == shown else {
            refusal = .lineChanged
            return false
        }
        guard let edited, let sources else { return false }
        await destination.settle()
        guard destination.settledLine() == sources.current else {
            refusal = .lineChanged
            return false
        }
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
        let shown = destination.settledLine()
        await destination.settle()
        let base = destination.settledLine()
        guard base.count > 1, base == shown else {
            refusal = .lineChanged
            return false
        }
        return land(in: destination) { revertOutcome(in: destination, from: base, replacingWorkout: $0) }
    }

    /// Says the line is right as it is: every stretch counts as looked at.
    /// Only when the answers left nothing changed, because those are Save's to
    /// keep.
    ///
    /// Refused when the hike no longer holds the line and the record the
    /// screen showed: another device's edit can land before the screen
    /// reloads, and nobody here has seen its checks.
    ///
    /// - Parameter shown: the ``sourcesRevision`` the button was drawn over.
    ///   Taken there, because a reload queued at the tap lands before this
    ///   runs. The record is compared by its bytes: see
    ///   ``RouteEditSources/recordData``.
    @discardableResult func confirmChecks(in destination: Destination, tappedOn shown: Int) async -> Bool {
        guard !isSaving else { return false }
        isSaving = true
        defer { isSaving = false }
        await settled()
        await destination.settle()
        guard let sources, !hasChanges else { return false }
        guard sourcesRevision == shown,
              destination.settledLine() == sources.current,
              let record = sources.recordData, destination.hike.routeEditData == record
        else {
            refusal = .lineChanged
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
            self.refusal = refusal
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
    init(hike: Hike, context: ModelContext, health: RouteEditWorkout.Health?, line: ShownLine) {
        self.init(
            hike: hike,
            context: context,
            health: health,
            settledLine: { [line] in line.isSettled ? line.current?.route ?? [] : [] },
            settle: { [line] in await line.settle() }
        )
    }
}
