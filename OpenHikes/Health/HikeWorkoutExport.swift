//
//  HikeWorkoutExport.swift
//  OpenHikes
//
//  What every path into Health shares: the hiker's switch, the mark that lets
//  the hike's deletion take a write back, and the line a first write owes.
//
//  ## Owed until it lands
//
//  A first write can fail for a reason that passes, or never be finished by
//  this process, and nothing else would come back to it. So its line is filed
//  on the hike's sidecar in the save that keeps the hike, never one after it: a
//  process can be ended between two saves. It is taken off once Health has the
//  workout or the hiker refuses it.
//
//  ``RouteEditWorkout/retryOwed(through:)`` writes what is owed, out before in,
//  by the hike's identifier, so that a write that failed part way still comes
//  to one workout. A first write has no delete before it, so it is made only as
//  the first thing asked of Health for its hike.
//

import Foundation
import OpenHikesData
import os
import SwiftData

@MainActor
enum HikeWorkoutExport {
    private static let logger = Logger(subsystem: "OpenHikes", category: "Health")

    /// Read at each export, so that turning it off takes effect on the next
    /// hike.
    static func isEnabled(in defaults: UserDefaults) -> Bool {
        defaults.isOn(.saveHikesToHealth)
    }

    /// Writes `request`. Logs and does not throw, because the hike is saved
    /// whatever Health says.
    ///
    /// The hike is marked first (``HikeLocalState/wroteToHealth``). A write can
    /// leave something behind on every way out of it, and Health cannot be read
    /// to find it, so the mark is what has the hike's deletion ask. A hike that
    /// cannot be marked is not written.
    ///
    /// The hike is looked up on both sides of the write. One already gone gets
    /// no mark, which would put its sidecar back. One deleted while Health was
    /// answering has the write taken back here, because ``HikeDeletion`` can
    /// have asked before its objects existed.
    ///
    /// - Returns: Failed for a hike that is not there on either side of the
    ///   write, whatever Health said, and for one that could not be marked.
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
        if hikeIsGone(counting: countHikes) { return .failed }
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
            outcome = switch error as? HikeWorkoutFailure {
            case .notAuthorized, .tooLong: .refused
            case .notDetermined, nil: .failed
            }
            logger.error(
                """
                Health export failed for \(hikeID, privacy: .private): \
                \(error.localizedDescription, privacy: .public)
                """
            )
        }
        if hikeIsGone(counting: countHikes) {
            await withdraw(hikeID, from: writer)
            return .failed
        }
        return outcome
    }

    /// What a write came to, and so whether its hike still owes Health the
    /// workout. Only a failure that can pass leaves it owed.
    enum Outcome: Equatable {
        /// It may yet: the write failed for a reason that can pass, or its
        /// hike could not be marked first, or is missing. A deleted hike took
        /// what it owed along, and any other can come back.
        case failed
        /// Nothing will take it: the hiker does not let this app write
        /// workouts, or the walk is longer than Health takes.
        case refused
        /// Health has it.
        case written

        var isOwed: Bool { self == .failed }
    }

    // MARK: A first write

    /// A hike's first write, its line filed for the save that keeps the hike to
    /// commit.
    struct FirstWrite {
        let request: HikeWorkoutRequest
        /// What ``export(_:owing:with:filingInto:)`` takes off once Health has
        /// it. `nil` when the sidecar could not be read: the write is made all
        /// the same, and owed nowhere.
        let filing: UUID?
        private let before: Before

        /// Files `request`'s line on its hike's sidecar. Never saved here: see
        /// *Owed until it lands* in this file's header.
        ///
        /// The sidecar is made only when a fetch answered that there is none,
        /// so that a refused save knows whether to take the row out or give it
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

        /// Takes the filing back, for a save that refused the hike. Left in the
        /// context, it would be committed by the next save, and the retry would
        /// write a walk the library does not hold.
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
            /// The hike had none. This one was made for the filing.
            case made(HikeLocalState)
            /// The line the hike's sidecar owed before, if any.
            case held(HikeLocalState, route: [RouteCoordinate], distanceMeters: Double, filing: UUID?)
        }
    }

    /// Writes a hike's first workout, and takes `filing` off its sidecar once
    /// Health has it or will never take it.
    ///
    /// A filing no longer owed was written by a retry, or replaced by an edit's
    /// newer line. It is not written again: with no delete before it, this
    /// write would make a second workout.
    ///
    /// - Parameter filing: What ``FirstWrite/init(staging:in:)`` filed, or
    ///   `nil` for a write owed nowhere, which is always made.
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

    /// Whether `filing` is still owed and Health has been asked nothing for the
    /// hike yet. Once it has, part of a retry may be there, and the next retry
    /// makes the write.
    ///
    /// A sidecar that could not be read counts as owed: a workout this app may
    /// have to take back is better than a walk Health never gets.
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

    /// Whether the store answered that the hike is gone. A fetch that failed is
    /// not that answer: the hike is likelier there, and taking its write back
    /// would delete a walk that is still in the list.
    ///
    /// - Parameter count: Handed in, because a suite cannot make a
    ///   `ModelContext` throw.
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

    /// Takes out a write whose hike was deleted while it was being written.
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
    /// Files `route` as the line of the workout Health is owed, in place of any
    /// owed before, for the caller's save to commit.
    ///
    /// - Returns: A new filing every time, so that a write of an older line
    ///   never takes this one off.
    nonisolated func oweWorkout(of route: [RouteCoordinate], distanceMeters: Double) -> UUID {
        let filing = UUID()
        owedWorkoutRoute = route
        owedWorkoutDistanceMeters = distanceMeters
        owedWorkoutFiling = filing
        return filing
    }
}
