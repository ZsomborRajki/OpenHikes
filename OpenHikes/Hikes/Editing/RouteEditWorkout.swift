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
//  sidecar in the edit's own save (``file(_:distanceMeters:for:replacing:)``),
//  and taken off once Health has the new workout, or refuses it for want of
//  the hiker's leave (``HikeLocalState/owedWorkoutRoute``). An edit that
//  cannot be saved files nothing and takes nothing out, and there is no
//  moment when the hike holds the edit and its sidecar does not. Each
//  return to the foreground makes every owed replacement again
//  (``retryOwed(through:)``), out before in as ever, so a workout a failed
//  write left behind is not doubled. A delete that failed leaves the line
//  owed too: the workout it kept is the line before the edit.
//
//  ## A first write owed too
//
//  A hike's first write files its line in the same columns before Health
//  hears anything, and leaves it owed when Health could not take it (#1990)
//  — see *Owed until it lands* in `HikeWorkoutExport.swift`. So the retry
//  here makes that one too, the same way: out before in, which takes out
//  whatever a write that failed part way or never came back left in
//  Health, and writes the line as a replacement would. An edit made while
//  it is owed takes its place, as it takes an older edit's.
//
//  Except for a line Health was never asked for: the hike's mark
//  (``HikeLocalState/wroteToHealth``) is set before any write begins, so a
//  hike without it has nothing of this app's in Health to take out, and the
//  delete is not made. That is what lets a hiker who said no in the meantime
//  answer the write itself, which forgets the line as a refusal, rather than
//  be asked by a delete that this app may not make, every time the app
//  comes to the front.
//
//  ## Every edit files, the switch or not
//
//  An edit saved with the switch off asks Health nothing, and one whose hike
//  owes nothing leaves its workout as it was. But a line already owed is a
//  replacement half made: Health holds neither workout, and the retry waits
//  for the switch. So the edit's line takes its place, or a line with no
//  clock forgets it, whatever the switch says. Otherwise, once the switch
//  was back on, the retry would write the older line over a hike that holds
//  the newer one.
//
//  ## The newest line, and only its own taken off
//
//  A retry writes what is owed when its turn comes, never what was owed
//  when it was asked for: every edit has filed its line by then, and a hike
//  deleted since takes its sidecar with it. Every filing is new
//  (``HikeLocalState/owedWorkoutFiling``), and a write takes off only the
//  one it wrote, so a line an edit files while an older one is being
//  written stays owed, and the turn behind writes it.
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

    /// Makes the replacement the hike `hikeID` owes, once everything asked
    /// of Health for the hike before it has finished: the line its edit
    /// filed in its save, or one filed since.
    ///
    /// Awaited by nobody: the caller has saved the hike and fires this off,
    /// as the recorder fires its export.
    ///
    /// - Returns: The task that makes the replacement, for a suite to wait on.
    @discardableResult static func replace(of hikeID: UUID, through health: Health) -> Task<Void, Never> {
        health.queue.enqueue(for: hikeID) {
            await replaceInTurn(of: hikeID, through: health)
        }
    }

    /// Makes again every replacement this phone still owes Health, and every
    /// first write Health could not take — see *Owed until it lands* and *A
    /// first write owed too* in this file's header. Each takes its turn
    /// behind whatever is asked of Health for its hike already.
    ///
    /// - Returns: The tasks that make them, for a suite to wait on.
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

    /// What is owed now, read at the turn rather than when it was asked for,
    /// put back out before in, and owed no more once Health has it.
    private static func replaceInTurn(of hikeID: UUID, through health: Health) async {
        guard HikeWorkoutExport.isEnabled(in: health.defaults),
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

    /// When the walk `route` holds began and ended, or `nil` for a line
    /// with no clock, which is no workout.
    private static func span(of route: [RouteCoordinate]) -> (startedAt: Date, endedAt: Date)? {
        guard let startedAt = route.first(where: { $0.timestamp != nil })?.timestamp else { return nil }
        let endedAt = HikeWorkoutPauses.end(stoppedAt: nil, startedAt: startedAt, route: route)
        return endedAt > startedAt ? (startedAt, endedAt) : nil
    }

    /// The workout `owed` becomes, or `nil` for a line with no clock.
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

    /// The line's climb and descent, added up off the main actor: a long
    /// recording is twenty thousand points.
    @concurrent
    nonisolated private static func relief(of route: [RouteCoordinate]) async -> RouteElevationSummary {
        RouteProfile(route: route).elevation
    }

    // MARK: What is owed

    /// A line owed Health a workout of, an edit's replacement or a first
    /// write that has not landed, the distance it carries, and which filing
    /// it is.
    nonisolated struct OwedLine: Sendable {
        let route: [RouteCoordinate]
        let distanceMeters: Double
        let filing: UUID
        /// Whether Health has been asked to write the hike, and so may hold
        /// something of this app's to take out first — see *A first write
        /// owed too* in this file's header.
        let healthWasAsked: Bool
    }

    /// The owed columns of a hike's sidecar as an edit found them.
    struct Unfiled {
        let state: HikeLocalState
        let filing: UUID?
        let distanceMeters: Double

        /// Writes back what a refused edit's rollback left as the edit filed
        /// it, and nothing the rollback took back — see *A refused save* in
        /// `RouteEditSave.swift`.
        ///
        /// The line is read back from the store, which the refused save left
        /// holding it, so that an edit reads an owed line on the main actor
        /// only on the rare refusal whose rollback took nothing back.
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

    /// Files `route` on `hike`'s sidecar as the line of the workout its
    /// edit owes Health, for the edit's own save to commit — see *Owed until
    /// it lands* and *Every edit files, the switch or not* in this file's
    /// header. A line with no clock is no workout, and forgets one owed.
    ///
    /// - Parameter replacing: Whether the edit replaces the hike's workout —
    ///   see ``isOwed(for:in:)``. Without it, the line is filed only in
    ///   place of one already owed.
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

    /// Takes `filing`'s line off the hike's sidecar if it is still the one
    /// owed: a line filed since is the turn behind's to write. A save that
    /// fails leaves it owed, and a retry writes the same workout again, out
    /// before in. A hike's first write takes its own off here too — see
    /// ``HikeWorkoutExport/export(_:owing:with:filingInto:)``.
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

    /// The line owed for `hikeID`, or `nil` when none is or it could not be
    /// read. Read in a context of its own, off the main actor, because it is
    /// a hike's whole line; the edit's save filed it before Health heard
    /// anything.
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
