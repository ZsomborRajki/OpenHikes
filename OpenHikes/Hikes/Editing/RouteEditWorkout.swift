//
//  RouteEditWorkout.swift
//  OpenHikes
//
//  Replaces the workout Health holds for a hike whose line was edited or
//  reverted. Health cannot be read, so nothing would notice that the two
//  disagree.
//
//  - Only this device's own workout (``HikeLocalState/wroteToHealth``), and
//    only with *Save to Health* on. With it off Health is asked nothing, but a
//    line already owed gives way to the edit's, or the retry would write the
//    older one.
//  - Out before in, so a walk never has two. The delete is
//    ``HikeWorkoutWriting/deleteWorkoutToReplace(of:)``, which takes the
//    workout out only once nothing after it can fail. One that throws leaves
//    the line owed.
//  - The line is filed on the hike's sidecar in the edit's own save, and comes
//    off once Health has it or refuses it. Each return to the foreground writes
//    what is owed, a hike's first write included.
//  - A retry reads the line at its turn, and takes off only the filing it
//    wrote: a line filed meanwhile stays owed.
//  - One at a time, on the recorder's ``HikeWorkoutQueue``, or two interleave.
//  - The figures are the edited line's. The barometer's are the whole
//    recording's and cannot be cut.
//

import Foundation
import OpenHikesData
import os
import SwiftData

@MainActor
enum RouteEditWorkout {
    nonisolated private static let logger = Logger(subsystem: "OpenHikes", category: "Health")

    /// `nil` for a launch with no Health: see
    /// ``OpenHikesModel/makeWorkoutWriter()``.
    struct Health {
        let writer: any HikeWorkoutWriting
        /// The recorder's, on which every path into Health takes its turn.
        let queue: HikeWorkoutQueue
        let container: ModelContainer
        let defaults: UserDefaults
        let weatherState: () -> WeatherBadgeState
    }

    /// Whether an edit should replace this phone's workout of `hike`.
    static func isOwed(for hike: Hike, in defaults: UserDefaults) -> Bool {
        hike.localState?.wroteToHealth == true && HikeWorkoutExport.isEnabled(in: defaults)
    }

    /// Makes the replacement `hikeID` owes, behind whatever is asked of Health
    /// for it already. Fired off, as the recorder's export is.
    ///
    /// - Returns: The task, for a suite to wait on.
    @discardableResult static func replace(of hikeID: UUID, through health: Health) -> Task<Void, Never> {
        health.queue.enqueue(for: hikeID) {
            await replaceInTurn(of: hikeID, through: health)
        }
    }

    /// Makes again every replacement this phone still owes, and every first
    /// write Health could not take.
    ///
    /// - Returns: The tasks, for a suite to wait on.
    @discardableResult static func retryOwed(through health: Health) -> [Task<Void, Never>] {
        guard HikeWorkoutExport.isEnabled(in: health.defaults) else { return [] }
        let owed = FetchDescriptor<HikeLocalState>(predicate: #Predicate { $0.owedWorkoutFiling != nil })
        let hikeIDs: [UUID]
        do {
            hikeIDs = try health.container.mainContext.fetch(owed).map(\.hikeID)
        } catch {
            logger.error(
                "Could not look for workouts owed to Health: \(error.localizedDescription, privacy: .public)"
            )
            return []
        }
        return hikeIDs.map { replace(of: $0, through: health) }
    }

    /// Nothing is taken out or forgotten for a hike that is missing: it can come
    /// back (``UnclaimedWait``), and nothing could be written in its place.
    private static func replaceInTurn(of hikeID: UUID, through health: Health) async {
        guard HikeWorkoutExport.isEnabled(in: health.defaults),
              !HikeWorkoutExport.hikeIsGone(hikeID, in: health.container.mainContext),
              let owed = await owedLine(of: hikeID, in: health.container) else { return }
        guard let request = await request(for: hikeID, owed: owed, health) else {
            forgetOwed(owed.filing, of: hikeID, in: health.container)
            return
        }
        if owed.healthWasAsked {
            do {
                try await health.writer.deleteWorkoutToReplace(of: hikeID)
            } catch {
                logger.error(
                    """
                    Health kept what it holds of a hike owed a workout \(hikeID, privacy: .private): \
                    \(error.localizedDescription, privacy: .public)
                    """
                )
                return
            }
        }
        if await !HikeWorkoutExport.write(request, with: health.writer, filingInto: health.container).isOwed {
            forgetOwed(owed.filing, of: hikeID, in: health.container)
        }
    }

    /// `nil` for a line with no clock, which is no workout.
    private static func span(of route: [RouteCoordinate]) -> (startedAt: Date, endedAt: Date)? {
        guard let startedAt = route.first(where: { $0.timestamp != nil })?.timestamp else { return nil }
        let endedAt = HikeWorkoutPauses.end(stoppedAt: nil, startedAt: startedAt, route: route)
        return endedAt > startedAt ? (startedAt, endedAt) : nil
    }

    /// `nil` for a line with no clock.
    private static func request(for hikeID: UUID, owed: OwedLine, _ health: Health) async -> HikeWorkoutRequest? {
        let route = owed.route
        guard let span = span(of: route) else { return nil }
        let relief = await relief(of: route)
        return HikeWorkoutRequest(
            hikeID: hikeID,
            startedAt: span.startedAt,
            endedAt: span.endedAt,
            pauses: HikeWorkoutPauses.pauses(in: route, from: span.startedAt, to: span.endedAt),
            distanceMeters: owed.distanceMeters,
            elevationGainMeters: relief.gainMeters,
            elevationLossMeters: relief.lossMeters,
            weather: HikeWorkoutWeather(state: health.weatherState(), walkFrom: span.startedAt, to: span.endedAt),
            route: route
        )
    }

    /// Off the main actor: a long recording is twenty thousand points.
    @concurrent
    nonisolated private static func relief(of route: [RouteCoordinate]) async -> RouteElevationSummary {
        RouteProfile(route: route).elevation
    }

    // MARK: What is owed

    /// An edit's replacement, or a first write that has not landed.
    nonisolated struct OwedLine: Sendable {
        let route: [RouteCoordinate]
        let distanceMeters: Double
        let filing: UUID
        /// Whether Health may hold something of this app's to take out first.
        /// Where it was never asked no delete is made: without the hiker's
        /// leave it would fail at every return, and the write, whose refusal
        /// forgets the line, would never be tried.
        let healthWasAsked: Bool
    }

    /// The owed columns as an edit found them.
    struct Unfiled {
        let state: HikeLocalState
        let filing: UUID?
        let distanceMeters: Double

        /// Writes back what a refused edit's rollback left as the edit filed
        /// it: see ``RouteEditSave``. The line is read from the store, which
        /// still holds it, so that no other edit reads it on the main actor.
        func putBack() {
            guard state.owedWorkoutFiling != filing else { return }
            state.owedWorkoutRoute = filing == nil ? [] : storedRoute()
            state.owedWorkoutDistanceMeters = distanceMeters
            state.owedWorkoutFiling = filing
        }

        private func storedRoute() -> [RouteCoordinate] {
            guard let container = state.modelContext?.container else { return [] }
            return HikeLocalState.existing(for: state.hikeID, in: ModelContext(container))?.owedWorkoutRoute ?? []
        }
    }

    /// Files `route` as the line Health is owed, for the edit's own save to
    /// commit. A line with no clock is no workout, and forgets one owed.
    ///
    /// - Parameter replacing: See ``isOwed(for:in:)``. Without it, the line is
    ///   filed only in place of one already owed.
    /// - Returns: What the sidecar held, for a refused save to put back, or
    ///   `nil` when nothing changed.
    static func file(
        _ route: [RouteCoordinate],
        distanceMeters: Double,
        for hike: Hike,
        replacing: Bool
    ) -> Unfiled? {
        guard let state = hike.localState, replacing || state.owedWorkoutFiling != nil else { return nil }
        let unfiled = Unfiled(
            state: state,
            filing: state.owedWorkoutFiling,
            distanceMeters: state.owedWorkoutDistanceMeters
        )
        if span(of: route) != nil {
            _ = state.oweWorkout(of: route, distanceMeters: distanceMeters)
        } else {
            guard state.owedWorkoutFiling != nil else { return nil }
            forget(state)
        }
        return unfiled
    }

    private static func forget(_ state: HikeLocalState) {
        state.owedWorkoutFiling = nil
        state.owedWorkoutDistanceMeters = 0
        state.owedWorkoutRoute = []
    }

    /// Only while `filing` is still the one owed: a line filed since is the
    /// next turn's. A save that fails leaves it owed, and the retry writes the
    /// same workout again.
    /// ``HikeWorkoutExport/export(_:owing:with:filingInto:)`` takes a first
    /// write off here too.
    static func forgetOwed(_ filing: UUID, of hikeID: UUID, in container: ModelContainer) {
        let context = container.mainContext
        guard let state = HikeLocalState.existing(for: hikeID, in: context),
              state.owedWorkoutFiling == filing else { return }
        forget(state)
        do {
            try context.save()
        } catch {
            logger.error(
                """
                Could not file that Health has the workout of \(hikeID, privacy: .private): \
                \(error.localizedDescription, privacy: .public)
                """
            )
        }
    }

    /// `nil` when none is owed or it could not be read. In a context of its
    /// own, off the main actor, because it is a hike's whole line.
    @concurrent
    nonisolated private static func owedLine(of hikeID: UUID, in container: ModelContainer) async -> OwedLine? {
        assertOffMainThread("Reading a line owed to Health must stay off the main thread")
        var descriptor = FetchDescriptor<HikeLocalState>(predicate: #Predicate { $0.hikeID == hikeID })
        descriptor.fetchLimit = 1
        do {
            guard let state = try ModelContext(container).fetch(descriptor).first,
                  let filing = state.owedWorkoutFiling else { return nil }
            return OwedLine(
                route: state.owedWorkoutRoute,
                distanceMeters: state.owedWorkoutDistanceMeters,
                filing: filing,
                healthWasAsked: state.wroteToHealth
            )
        } catch {
            logger.error(
                """
                Could not read the workout owed to Health for \(hikeID, privacy: .private): \
                \(error.localizedDescription, privacy: .public)
                """
            )
            return nil
        }
    }
}

extension RouteEditWorkout.Health {
    /// `nil` on a launch with no Health.
    init?(recorder: HikeRecorder, container: ModelContainer, defaults: UserDefaults) {
        guard let writer = recorder.workoutWriter else { return nil }
        self.init(
            writer: writer,
            queue: recorder.workoutQueue,
            container: container,
            defaults: defaults,
            weatherState: recorder.weatherState
        )
    }
}
