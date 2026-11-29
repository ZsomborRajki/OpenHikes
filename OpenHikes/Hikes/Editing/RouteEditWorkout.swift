//
//  RouteEditWorkout.swift
//  OpenHikes
//
//  The workout Health holds for a hike whose line was edited: taken out, and
//  written again from the line the hike has now.
//
//  A recording saved with *Save to Health* on left a workout there, with the
//  drive in it if the recording ran on through one. Cut off the hike and left
//  in Health, the two would disagree for good — Health cannot be read, so
//  nothing would ever notice — and the owner's decision is that an edit
//  replaces it. A revert writes the original back the same way.
//
//  ## Only what this phone wrote, and only while the switch is on
//
//  ``HikeLocalState/wroteToHealth`` is device-local, so a hike edited on the
//  iPad leaves the phone's workout alone: only the device that wrote one can
//  find it again, by the hike's identifier. And the hiker's switch is read
//  here as it is at every export (``HikeWorkoutExport/isEnabled(in:)``): with
//  it off nothing is written to Health, a replacement included, and a workout
//  that cannot be put back is not taken out.
//
//  ## Out before in, and not in unless out
//
//  Two workouts for one walk is the outcome every Health path here exists to
//  prevent, so the new one is written only once the delete has answered. A
//  delete that failed leaves the old workout, which is still a true record of
//  the hike as it was saved. So the delete is the one a replacement makes
//  (``HikeWorkoutWriting/deleteWorkoutToReplace(of:)``), which takes the
//  workout out last and only once nothing after it can fail: the delete a
//  hike's deletion makes can throw with the workout already gone.
//
//  ## Owed until it lands
//
//  The write can still fail once the old workout is out, or never be
//  finished by this process, and then Health holds neither while the edited
//  hike stays saved. So the line being written is filed on the hike's
//  sidecar before the delete is asked for, and taken off once Health has the
//  new workout (``HikeLocalState/owedWorkoutRoute``). A line that cannot be
//  filed is not taken out, because its workout could not be put back. Each
//  return to the foreground makes every owed replacement again
//  (``retryOwed(through:)``), out before in as ever, so a workout a failed
//  write left behind is not doubled. A delete that failed leaves the line
//  owed too: the workout it kept is the line before the edit.
//
//  A retry writes what is owed when its turn comes, never what was owed
//  when it was asked for. An edit made since files its own line in place of
//  the old one, or forgets it for a line with no clock, and a hike deleted
//  since takes its sidecar with it, so an older line is never written over
//  a newer one, or for a hike that is gone.
//
//  ## One at a time
//
//  Each visit to the editor fires off its own replacement, and the recording
//  may still be writing the first workout. Two of them side by side would
//  interleave their deletes and writes and leave two workouts, so each takes
//  its turn on the recorder's ``HikeWorkoutQueue``.
//
//  ## Whose figures
//
//  The line's own, as the hike's screen reads them: its first and last stamp,
//  its pauses (``HikeWorkoutPauses``), its distance, and the climb and
//  descent ``RouteProfile`` adds up. The barometer's totals the first export
//  carried were about the whole recording and cannot be cut.
//

import Foundation
import OpenHikesData
import os
import SwiftData

@MainActor
enum RouteEditWorkout {
    nonisolated private static let logger = Logger(subsystem: "OpenHikes", category: "Health")

    /// What a replacement needs of the app, which a launch with no Health
    /// has none of — see ``OpenHikesModel/makeWorkoutWriter()``.
    struct Health {
        let writer: any HikeWorkoutWriting
        /// The recorder's, which every other path into Health takes its
        /// turn on too.
        let queue: HikeWorkoutQueue
        let container: ModelContainer
        let defaults: UserDefaults
        let weatherState: () -> WeatherBadgeState
    }

    /// Whether `hike` has a workout of this phone's in Health that an edit
    /// should replace.
    static func isOwed(for hike: Hike, in defaults: UserDefaults) -> Bool {
        hike.localState?.wroteToHealth == true && HikeWorkoutExport.isEnabled(in: defaults)
    }

    /// Replaces the workout of the hike `hikeID` with one of `route`, once
    /// everything asked of Health for the hike before it has finished.
    ///
    /// Awaited by nobody: the caller has saved the hike and fires this off,
    /// as the recorder fires its export.
    ///
    /// - Returns: The task that makes the replacement, for a suite to wait on.
    @discardableResult static func replace(
        of hikeID: UUID,
        with route: [RouteCoordinate],
        distanceMeters: Double,
        through health: Health
    ) -> Task<Void, Never> {
        health.queue.enqueue(for: hikeID) {
            await replaceInTurn(of: hikeID, with: route, distanceMeters: distanceMeters, through: health)
        }
    }

    /// Makes again every replacement this phone still owes Health — see
    /// *Owed until it lands* in this file's header. Each takes its turn
    /// behind whatever is asked of Health for its hike already.
    ///
    /// - Returns: The tasks that make them, for a suite to wait on.
    @discardableResult static func retryOwed(through health: Health) -> [Task<Void, Never>] {
        guard HikeWorkoutExport.isEnabled(in: health.defaults) else { return [] }
        let owed = FetchDescriptor<HikeLocalState>(predicate: #Predicate { $0.owedWorkoutDistanceMeters != nil })
        let hikeIDs: [UUID]
        do {
            hikeIDs = try health.container.mainContext.fetch(owed).map(\.hikeID)
        } catch {
            logger.error(
                "Could not look for workouts owed to Health: \(error.localizedDescription, privacy: .public)"
            )
            return []
        }
        return hikeIDs.map { hikeID in
            health.queue.enqueue(for: hikeID) {
                await retryInTurn(of: hikeID, through: health)
            }
        }
    }

    private static func replaceInTurn(
        of hikeID: UUID,
        with route: [RouteCoordinate],
        distanceMeters: Double,
        through health: Health
    ) async {
        guard let request = await request(for: hikeID, route: route, distanceMeters: distanceMeters, health) else {
            // A line owed from an earlier edit is not this hike's any more.
            forgetOwed(hikeID, in: health.container)
            return
        }
        guard owe(request, in: health.container) else { return }
        await putBack(request, through: health)
    }

    /// What is owed now, read at the retry's turn rather than when it was
    /// asked for.
    private static func retryInTurn(of hikeID: UUID, through health: Health) async {
        guard HikeWorkoutExport.isEnabled(in: health.defaults),
              let owed = await owedLine(of: hikeID, in: health.container) else { return }
        guard let request = await request(
            for: hikeID,
            route: owed.route,
            distanceMeters: owed.distanceMeters,
            health
        ) else {
            forgetOwed(hikeID, in: health.container)
            return
        }
        await putBack(request, through: health)
    }

    /// Out before in, and owed no more once Health has the new workout.
    private static func putBack(_ request: HikeWorkoutRequest, through health: Health) async {
        let hikeID = request.hikeID
        do {
            try await health.writer.deleteWorkoutToReplace(of: hikeID)
        } catch {
            logger.error(
                """
                Health kept the workout of an edited hike \(hikeID, privacy: .private): \
                \(error.localizedDescription, privacy: .public)
                """
            )
            return
        }
        if await HikeWorkoutExport.write(request, with: health.writer, filingInto: health.container) {
            forgetOwed(hikeID, in: health.container)
        }
    }

    /// The workout `route` becomes, or `nil` for a line with no clock, which
    /// is no workout.
    private static func request(
        for hikeID: UUID,
        route: [RouteCoordinate],
        distanceMeters: Double,
        _ health: Health
    ) async -> HikeWorkoutRequest? {
        guard let startedAt = route.first(where: { $0.timestamp != nil })?.timestamp else { return nil }
        let endedAt = HikeWorkoutPauses.end(stoppedAt: nil, startedAt: startedAt, route: route)
        guard endedAt > startedAt else { return nil }
        let relief = await relief(of: route)
        return HikeWorkoutRequest(
            hikeID: hikeID,
            startedAt: startedAt,
            endedAt: endedAt,
            pauses: HikeWorkoutPauses.pauses(in: route, from: startedAt, to: endedAt),
            distanceMeters: distanceMeters,
            elevationGainMeters: relief.gainMeters,
            elevationLossMeters: relief.lossMeters,
            weather: HikeWorkoutWeather(state: health.weatherState(), walkFrom: startedAt, to: endedAt),
            route: route
        )
    }

    /// The line's climb and descent, added up off the main actor: a long
    /// recording is twenty thousand points.
    @concurrent
    nonisolated private static func relief(of route: [RouteCoordinate]) async -> RouteElevationSummary {
        RouteProfile(route: route).elevation
    }

    // MARK: What is owed

    /// A line an edit owes Health a workout of, and the distance it carries.
    nonisolated struct OwedLine: Sendable {
        let route: [RouteCoordinate]
        let distanceMeters: Double
    }

    /// Files `request`'s line as owed before the old workout is taken out.
    ///
    /// - Returns: Whether it was filed. A hike already gone is not, because
    ///   that would put a sidecar back for it, and has no workout to replace.
    private static func owe(_ request: HikeWorkoutRequest, in container: ModelContainer) -> Bool {
        let context = container.mainContext
        let hikeID = request.hikeID
        let isGone = HikeWorkoutExport.hikeIsGone {
            var descriptor = FetchDescriptor<Hike>(predicate: #Predicate { $0.id == hikeID })
            descriptor.fetchLimit = 1
            return try context.fetchCount(descriptor)
        }
        guard !isGone else { return false }
        do {
            let state = HikeLocalState.forHike(hikeID, in: context)
            state.owedWorkoutRoute = request.route
            state.owedWorkoutDistanceMeters = request.distanceMeters
            try context.save()
            return true
        } catch {
            logger.error(
                """
                Health kept the workout of an edited hike \(hikeID, privacy: .private), because \
                its replacement could not be filed: \(error.localizedDescription, privacy: .public)
                """
            )
            return false
        }
    }

    /// Takes the owed line off the hike's sidecar, if it holds one. A save
    /// that fails leaves it owed, and a retry writes the same workout again,
    /// out before in.
    private static func forgetOwed(_ hikeID: UUID, in container: ModelContainer) {
        let context = container.mainContext
        guard let state = HikeLocalState.existing(for: hikeID, in: context),
              state.owedWorkoutDistanceMeters != nil else { return }
        state.owedWorkoutDistanceMeters = nil
        state.owedWorkoutRoute = []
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

    /// The line owed for `hikeID`, or `nil` when none is or it could not be
    /// read. Read in a context of its own, off the main actor, because it is
    /// a hike's whole line; the owing context saved it before Health heard
    /// anything.
    @concurrent
    nonisolated private static func owedLine(of hikeID: UUID, in container: ModelContainer) async -> OwedLine? {
        assertOffMainThread("Reading a line owed to Health must stay off the main thread")
        var descriptor = FetchDescriptor<HikeLocalState>(predicate: #Predicate { $0.hikeID == hikeID })
        descriptor.fetchLimit = 1
        do {
            guard let state = try ModelContext(container).fetch(descriptor).first,
                  let distanceMeters = state.owedWorkoutDistanceMeters else { return nil }
            return OwedLine(route: state.owedWorkoutRoute, distanceMeters: distanceMeters)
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
    /// What a replacement needs, through `recorder`'s writer and its queue,
    /// or `nil` on a launch with no Health — see
    /// ``OpenHikesModel/makeWorkoutWriter()``.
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
