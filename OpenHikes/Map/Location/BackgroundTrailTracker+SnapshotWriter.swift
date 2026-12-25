//
//  BackgroundTrailTracker+SnapshotWriter.swift
//  OpenHikes
//
//  The tracker's App Group reads and writes, off the main thread, and the
//  selection counter they check themselves against.
//

import Foundation
import OpenHikesData
import OpenHikesShared
import Synchronization

extension BackgroundTrailTracker {
    /// The revision of the tracked hike: raised on the main actor by each
    /// selection and by a walk along another trail, and asked about off it too.
    nonisolated final class SelectionGeneration: Sendable {
        private let value = Atomic<UInt64>(0)

        var current: UInt64 { value.load(ordering: .acquiring) }

        func raise() { value.wrappingAdd(1, ordering: .releasing) }

        func matches(_ candidate: UInt64) -> Bool { current == candidate }
    }

    /// Every read and write of the App Group snapshot the tracker makes.
    ///
    /// `SharedStore` reads, changes and writes one file, so the actor keeps a
    /// live fix and the trail it belongs to from interleaving. It does not
    /// order them, because an actor promises nothing about which waiting caller
    /// resumes first: the tracker's own queues do. The generation keeps a
    /// replaced selection's work from writing.
    actor SnapshotWriter {
        private let generation: SelectionGeneration
        private let widgetReload: TrailWidgetReload
        /// How often each hike's trail was cleared for its deletion.
        private var deletions: [UUID: Int] = [:]

        init(generation: SelectionGeneration, widgetReload: TrailWidgetReload) {
            self.generation = generation
            self.widgetReload = widgetReload
        }

        func save(_ snapshot: SharedTrailSnapshot, ifCurrent revision: UInt64) -> Bool {
            assertOffMainThread("Widget snapshot writes must stay off the main thread")
            guard generation.matches(revision) else { return false }
            SharedStore.save(snapshot)
            return generation.matches(revision)
        }

        /// A sweep's static route, unless this feed owns the trail, whose own
        /// copy is filed where its mirror is missing: the launch's prune keeps
        /// the selected trail's, and a walk holds this feed while another trail
        /// is selected.
        ///
        /// Asked after the route is built, because ownership can change
        /// meanwhile, and on this actor: `SharedStore.save` writes the per-hike
        /// file before the selected one, so a check from outside could still
        /// see the former selection and overwrite the live copy.
        ///
        /// - Parameter deletions: ``deletions(of:)`` as the build began. The
        ///   route of a hike deleted since is late.
        func savePinned(_ snapshot: SharedTrailSnapshot, ifDeletions deletions: Int) {
            assertOffMainThread("Pinned widget snapshot writes must stay off the main thread")
            guard self.deletions(of: snapshot.hikeID) == deletions else { return }
            guard let live = SharedStore.load(), live.hikeID == snapshot.hikeID else {
                SharedStore.saveTrailSnapshot(snapshot)
                return
            }
            if !SharedStore.hasTrailSnapshot(for: live.hikeID) { SharedStore.saveTrailSnapshot(live) }
        }

        /// Whether the selected file holds `hikeID`'s trail. Each write of that
        /// file is mirrored into the per-hike store, so the launch sweep leaves
        /// such a trail to this feed, even when its hike is gone.
        func ownsTrail(_ hikeID: UUID) -> Bool {
            assertOffMainThread("Reading the widget snapshot must stay off the main thread")
            return SharedStore.load()?.hikeID == hikeID
        }

        func clear(ifCurrent revision: UInt64) -> Bool {
            assertOffMainThread("Widget snapshot deletion must stay off the main thread")
            guard generation.matches(revision) else { return false }
            SharedStore.clear()
            return generation.matches(revision)
        }

        func deletions(of hikeID: UUID) -> Int { deletions[hikeID, default: 0] }

        /// Deletes a deleted hike's trail: its own copy, and the selected file
        /// while that holds it, which a selection that could not be read leaves.
        /// Here because only this actor is behind a write under way.
        ///
        /// - Returns: whether there was anything to delete.
        func clearTrail(of hikeID: UUID) -> Bool {
            deletions[hikeID, default: 0] += 1
            let isSelected = ownsTrail(hikeID)
            guard isSelected || SharedStore.hasTrailSnapshot(for: hikeID) else { return false }
            if isSelected { SharedStore.clear() }
            SharedStore.clearTrailSnapshot(for: hikeID)
            return true
        }

        func load() -> SharedTrailSnapshot? {
            assertOffMainThread("Reading the widget snapshot must stay off the main thread")
            return SharedStore.load()
        }

        /// Redraws the widget unless a recording owns it: see
        /// ``TrailWidgetReload``. Here because the decision reads the App
        /// Group. Takes no revision, because at worst it redraws what is on
        /// screen.
        func reloadWidget() { widgetReload.requestUnlessRecording() }

        /// Replaces the live fix of the stored snapshot, building the trail
        /// from `input` first when the store holds another, as a background
        /// relaunch finds it.
        ///
        /// - Parameter rebuilding: whether the stored trail can be an older line
        ///   of the same hike's, along which `fix` was not measured.
        /// - Returns: `nil` when the selection has moved on, and a write would
        ///   bring the replaced trail back.
        func applyLiveFix(
            _ fix: SharedTrailSnapshot.LiveFix?,
            input: HikeRouteInput,
            elevation: SnapshotElevation,
            walk: SharedTrailSnapshot.Walk?,
            ifCurrent revision: UInt64,
            rebuilding: Bool = false
        ) -> LiveFixWrite? {
            assertOffMainThread("Widget live-fix writes must stay off the main thread")
            guard generation.matches(revision) else { return nil }
            var stored = SharedStore.load()
            let isNewTrail = rebuilding || stored?.hikeID != input.hikeID
            if isNewTrail {
                stored = BackgroundTrailTracker.buildSnapshot(
                    from: input,
                    elevation: elevation,
                    liveFix: nil
                )
            }
            guard var snapshot = stored, generation.matches(revision) else { return nil }
            snapshot.liveFix = fix
            snapshot.walk = walk
            // A trail an earlier build stored has no profile, and is not
            // otherwise rebuilt while it stays selected.
            if snapshot.elevationProfileMeters == nil, !elevation.profileMeters.isEmpty {
                snapshot.elevationProfileMeters = elevation.profileMeters
                snapshot.elevationProfilePauseIndices = elevation.profilePauseIndices.isEmpty
                    ? nil
                    : elevation.profilePauseIndices
            }
            snapshot.updatedAt = .now
            SharedStore.save(snapshot)
            return LiveFixWrite(snapshot: snapshot, isNewTrail: isNewTrail)
        }

        /// Replaces the walk of the stored snapshot and leaves the fix where it
        /// is.
        ///
        /// The end of a walk, a `nil` one, may be late: another walk can start
        /// right behind it, and nothing else takes it off the widget. Not once
        /// the trail's own copy went with its hike, which a save files again.
        ///
        /// - Returns: `nil` when nothing was written.
        func applyWalk(
            _ walk: SharedTrailSnapshot.Walk?,
            hikeID: UUID,
            ifCurrent revision: UInt64
        ) -> SharedTrailSnapshot? {
            assertOffMainThread("Widget walk writes must stay off the main thread")
            guard var snapshot = SharedStore.load(), snapshot.hikeID == hikeID,
                  generation.matches(revision) || (walk == nil && SharedStore.hasTrailSnapshot(for: hikeID))
            else { return nil }
            snapshot.walk = walk
            snapshot.updatedAt = .now
            SharedStore.save(snapshot)
            return snapshot
        }
    }
}
