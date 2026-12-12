//
//  HikeWorkoutExport.swift
//  OpenHikes
//
//  What every path into Health shares: whether the hiker asked for it, the
//  mark that lets the hike's deletion take the write back, and the line a
//  first write owes Health until it lands.
//
//  Two paths write a workout — a recording this phone finished, in
//  `HikeRecorder`, and a walk the watch recorded and handed over, in
//  ``WatchWalkHealthExport``. They build their requests from different
//  sources, and nothing else about them may differ: a switch read one way here
//  and another way there is a walk written to Health for a hiker who turned
//  it off.
//
//  ## Owed until it lands
//
//  A first write can fail for a reason that passes, or never be finished by
//  this process, and the hike stays saved either way. A walk from the watch
//  has had its receipt by then, so no redelivery writes it again, and a
//  recording has nothing to come back to it (#1990). So the request's line
//  is filed on the hike's sidecar as owed before Health hears anything, in
//  the columns an edit's replacement files in
//  (``HikeLocalState/owedWorkoutRoute``), and taken off once Health has it.
//
//  Filed in the save that keeps the hike, never one after it: a walk from
//  the watch in the import's own (``WatchWalkImport``), whose receipt and
//  republish come before its export, and a recording in Stop's
//  (``FirstWrite/init(staging:in:)``). A process can be ended between two
//  saves even with nothing suspending between them, and a hike committed
//  without its filing owes Health nothing: the next launch's recovery finds
//  it saved and writes nothing, and the retry finds nothing owed. A save
//  that is refused takes the filing back with the hike
//  (``FirstWrite/rollBack(in:)``).
//
//  What is owed is written again with an edit's replacements, at each
//  return to the foreground and only while the switch is on
//  (``RouteEditWorkout/retryOwed(through:)``): out before in, by the hike's
//  identifier, which everything a write saves carries. That identifier is
//  the workout's identity, and taking out whatever carries it before writing
//  is what makes a write that failed part way, or never came back, converge
//  on one workout. A retry describes the line as a replacement does — its
//  own stamps, pauses, length and climb — because the barometer's totals and
//  the moment Stop was pressed went with the recording.
//
//  A first write is made only as the first thing asked of Health for its
//  hike (``export(_:owing:with:filingInto:)``). A walk from the watch can be
//  waiting behind its republish while a return to the foreground writes it,
//  and that retry can fail having left part of itself in Health, or land
//  and fail to file that it did, so its line stays owed. The first write has
//  no delete before it, so it leaves the line to the next retry, which
//  takes out whatever carries the hike's identifier before it writes.
//
//  ## What is not owed
//
//  A refusal is the hiker's answer, and owes nothing more: Health's own
//  settings say no to workouts (``HikeWorkoutFailure/notAuthorized``), or the
//  hike is gone. A question the system could not put is not one
//  (``HikeWorkoutFailure/notDetermined``), and neither is anything else that
//  fails (``Outcome``), so a new kind of failure is sorted there. With the
//  switch off nothing is filed, and a line owed when it went off waits for
//  it, as an edit's does.
//
//  A line whose earlier write may have left part of itself in Health is the
//  exception: a hiker who then says no stops this app from taking that part
//  out, so the retry's delete is refused and the line stays owed, as an
//  edit's does, to be made whole once they let it. A line never yet asked
//  for (``HikeLocalState/wroteToHealth`` unset) has nothing of this app's in
//  Health, so the retry writes it without a delete first, and a refusal
//  there forgets it — see ``RouteEditWorkout/retryOwed(through:)``.
//

import Foundation
import OpenHikesData
import os
import SwiftData

@MainActor
enum HikeWorkoutExport {
    private static let logger = Logger(subsystem: "OpenHikes", category: "Health")

    /// The hiker's switch, read at each export rather than captured, so
    /// turning it off between one hike and the next takes effect on the next
    /// one.
    static func isEnabled(in defaults: UserDefaults) -> Bool {
        defaults.object(forKey: SettingsKey.savesHikesToHealth) as? Bool
            ?? SettingsDefault.savesHikesToHealth
    }

    /// Writes `request`, marking its hike as written to Health before Health
    /// hears anything — and, when the hike was deleted while Health was
    /// answering, takes the write straight back out.
    ///
    /// Logs rather than throws, because every caller has already saved the
    /// hike and there is nothing to report: a hike Health would not take is
    /// still a hike. What it answers is whether the workout is still owed —
    /// see *Owed until it lands* in this file's header.
    ///
    /// **Marked first** (``HikeLocalState/wroteToHealth``). A write can leave
    /// something in Health on every way out of it: a workout a locked phone
    /// saved without handing it back, a sample a failed write could not take
    /// back, a write this process never came back to finish. Health cannot be
    /// read to find any of them afterwards. Everything the write saves
    /// carries the hike's identifier, so a deletion only needs to know
    /// whether to ask, and marking the hike before the first call is what
    /// makes the answer yes on every one of those paths. A hike that cannot be
    /// marked is not written: that write could leave Health holding a walk
    /// nothing would ever take back.
    ///
    /// **Looked up on both sides of the write.** A hike already gone gets no
    /// write and no mark, because marking it would put a sidecar back for a
    /// hike that is gone. And the write suspends for as long as HealthKit
    /// takes, so a hike can be deleted in that window. ``HikeDeletion`` asks
    /// Health as the deletion commits, which can be before this write's
    /// objects exist, so a hike found gone once Health answers has its write
    /// taken back here as well.
    ///
    /// - Returns: What the write came to: refused for a hike that was gone,
    ///   failed for one that could not be marked.
    @discardableResult static func write(
        _ request: HikeWorkoutRequest,
        with writer: any HikeWorkoutWriting,
        filingInto container: ModelContainer
    ) async -> Outcome {
        let context = container.mainContext
        let hikeID = request.hikeID
        let countHikes = {
            var descriptor = FetchDescriptor<Hike>(predicate: #Predicate { $0.id == hikeID })
            descriptor.fetchLimit = 1
            return try context.fetchCount(descriptor)
        }
        if hikeIsGone(counting: countHikes) { return .refused }
        do {
            try HikeLocalState.forHike(hikeID, in: context).wroteToHealth = true
            try context.save()
        } catch {
            logger.error(
                """
                Health export for \(hikeID, privacy: .private) was not started, because \
                its hike could not be marked: \(error.localizedDescription, privacy: .public)
                """
            )
            return .failed
        }
        var outcome = Outcome.written
        do {
            try await writer.write(request)
        } catch {
            outcome = error as? HikeWorkoutFailure == .notAuthorized ? .refused : .failed
            logger.error(
                """
                Health export failed for \(hikeID, privacy: .private): \
                \(error.localizedDescription, privacy: .public)
                """
            )
        }
        if hikeIsGone(counting: countHikes) {
            await withdraw(hikeID, from: writer)
        }
        return outcome
    }

    /// What a write came to, and so whether its hike still owes Health the
    /// workout — see *What is not owed* in this file's header.
    enum Outcome: Equatable {
        /// It may yet: the write failed for a reason that can pass, or its
        /// hike could not be marked first.
        case failed
        /// Nothing will take it: the hike is gone, or the hiker does not let
        /// this app write workouts.
        case refused
        /// Health has it.
        case written

        /// Whether the workout is still owed.
        var isOwed: Bool { self == .failed }
    }

    // MARK: A first write

    /// A hike's first write, its line filed on the hike's sidecar for the
    /// save that keeps the hike to commit — see ``init(staging:in:)``.
    struct FirstWrite {
        /// What the write asks Health for.
        let request: HikeWorkoutRequest
        /// The filing, for ``export(_:owing:with:filingInto:)`` to take off
        /// once Health has it, or `nil` when the sidecar could not be read.
        /// That write is made all the same and owed nowhere, as every first
        /// write was before.
        let filing: UUID?
        /// What the sidecar held before the filing.
        private let before: Before

        /// Files `request`'s line on its hike's sidecar as the workout the
        /// hike owes Health, in `context`, for the save that keeps the hike
        /// to commit with it — see *Owed until it lands* in this file's
        /// header. Never saved here: a hike committed a moment before its
        /// filing is one a process ended in that moment left owing nothing.
        ///
        /// The sidecar is made only after a fetch that answered there is
        /// none, as ``HikeLocalState/forHike(_:in:)`` makes it, so that a
        /// refused save can be told whether to take the row out or give it
        /// back.
        init(staging request: HikeWorkoutRequest, in context: ModelContext) {
            self.request = request
            let existing: HikeLocalState?
            do {
                existing = try HikeLocalState.fetchExisting(for: request.hikeID, in: context)
            } catch {
                logger.error(
                    """
                    Could not file the workout \(request.hikeID, privacy: .private) owes Health: \
                    \(error.localizedDescription, privacy: .public)
                    """
                )
                filing = nil
                before = .unread
                return
            }
            let state: HikeLocalState
            if let existing {
                state = existing
                before = .held(
                    existing,
                    route: existing.owedWorkoutRoute,
                    distanceMeters: existing.owedWorkoutDistanceMeters,
                    filing: existing.owedWorkoutFiling
                )
            } else {
                state = HikeLocalState(hikeID: request.hikeID)
                context.insert(state)
                before = .made(state)
            }
            filing = state.oweWorkout(of: request.route, distanceMeters: request.distanceMeters)
        }

        /// Takes the filing back out of `context`, for a save that refused
        /// the hike. A hike that was not kept owes nothing, and a draft that
        /// can still be saved keeps the sidecar it had. Left in the context,
        /// the filing would be committed by its next save, and the retry
        /// would write a walk the library does not hold.
        func rollBack(in context: ModelContext) {
            switch before {
            case .unread:
                break
            case .made(let made):
                context.delete(made)
            case let .held(state, route, distanceMeters, filing):
                state.owedWorkoutRoute = route
                state.owedWorkoutDistanceMeters = distanceMeters
                state.owedWorkoutFiling = filing
            }
        }

        private enum Before {
            /// The sidecar could not be read, and nothing was filed.
            case unread
            /// The hike had none, and this one was made for the filing.
            case made(HikeLocalState)
            /// The hike's sidecar, and the line it owed before, if any.
            case held(HikeLocalState, route: [RouteCoordinate], distanceMeters: Double, filing: UUID?)
        }
    }

    /// Writes a hike's first workout, and takes `filing` off its sidecar
    /// once Health has it or will never take it. A write that failed for a
    /// reason that can pass leaves it owed, for
    /// ``RouteEditWorkout/retryOwed(through:)`` to make.
    ///
    /// A filing no longer owed is a write already made, by a retry that came
    /// first, or one an edit's newer line has taken the place of, whose own
    /// write is the one to make. Neither is made again: this write has no
    /// delete before it, so a second would be a second workout. Nor is a
    /// filing still owed after a retry came first and asked Health anything,
    /// which may have left part of itself there: the next retry makes it,
    /// out before in.
    ///
    /// - Parameter filing: What ``FirstWrite/init(staging:in:)`` filed, or
    ///   `nil` for a write owed nowhere, which is made as it always was.
    static func export(
        _ request: HikeWorkoutRequest,
        owing filing: UUID?,
        with writer: any HikeWorkoutWriting,
        filingInto container: ModelContainer
    ) async {
        let hikeID = request.hikeID
        if let filing, !isStillOwed(filing, of: hikeID, in: container.mainContext) { return }
        let outcome = await write(request, with: writer, filingInto: container)
        guard let filing, !outcome.isOwed else { return }
        RouteEditWorkout.forgetOwed(filing, of: hikeID, in: container)
    }

    /// Whether `filing` is still the line the hike owes, and Health has been
    /// asked nothing for the hike yet: the write is first or not at all,
    /// because it has no delete before it — see *Owed until it lands* in
    /// this file's header. A sidecar that could not be read says nothing,
    /// and the write is made: a workout this app may have to take back is
    /// better than a walk Health never gets.
    private static func isStillOwed(_ filing: UUID, of hikeID: UUID, in context: ModelContext) -> Bool {
        do {
            guard let state = try HikeLocalState.fetchExisting(for: hikeID, in: context) else { return false }
            return state.owedWorkoutFiling == filing && !state.wroteToHealth
        } catch {
            logger.error(
                """
                Could not tell whether \(hikeID, privacy: .private) still owes Health its workout: \
                \(error.localizedDescription, privacy: .public)
                """
            )
            return true
        }
    }

    /// Whether the store *answered* that the hike is no longer there.
    ///
    /// A fetch that failed is not that answer. It reads as "still here", so
    /// the hike is marked and written, and its write is kept, exactly as they
    /// would have been: if the hike does exist — overwhelmingly the likelier
    /// case — its later deletion takes the write back; taking it back now
    /// instead would delete a walk from Health that is still in the list.
    ///
    /// - Parameter count: How many hikes carry the id, handed in because
    ///   nothing makes a `ModelContext` throw on demand, and the branch worth
    ///   pinning is the failing one.
    static func hikeIsGone(counting count: () throws -> Int) -> Bool {
        do {
            return try count() == 0
        } catch {
            logger.error(
                """
                Could not tell whether an exported hike still exists: \
                \(error.localizedDescription, privacy: .public)
                """
            )
            return false
        }
    }

    /// Takes a write out of Health whose hike was deleted while it was being
    /// written. Awaited rather than fired off, because the caller is already
    /// a task of its own and has nothing else left to do.
    private static func withdraw(_ hikeID: UUID, from writer: any HikeWorkoutWriting) async {
        do {
            try await writer.deleteWorkout(of: hikeID)
        } catch {
            logger.error(
                """
                Health kept a workout whose hike \(hikeID, privacy: .private) was deleted \
                during its export: \(error.localizedDescription, privacy: .public)
                """
            )
        }
    }
}

extension HikeLocalState {
    /// Files `route` as the line of the workout this device's Health is
    /// owed, in place of any owed before, for the caller's save to commit —
    /// see *Owed until it lands* in `HikeWorkoutExport.swift`.
    ///
    /// - Returns: The filing, new every time, so a write of an older line
    ///   never takes this one off.
    nonisolated func oweWorkout(of route: [RouteCoordinate], distanceMeters: Double) -> UUID {
        let filing = UUID()
        owedWorkoutRoute = route
        owedWorkoutDistanceMeters = distanceMeters
        owedWorkoutFiling = filing
        return filing
    }
}
