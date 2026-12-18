//
//  BackgroundTrailTracker+Snapshot.swift
//  OpenHikes
//
//  Preparing what the widget stores, kept out of the tracker's own body: none
//  of it touches the tracker's state, and all of it runs off the main thread.
//
//  Split out for the reason `+SnapshotWriter` was — the tracker's file had
//  reached its length limit — and at the same cost: `BackgroundMatch`,
//  `match(hikeID:in:to:near:heading:timestamp:)` and
//  `buildSnapshotOffMain(from:liveFix:)` are internal rather than private so
//  the fix handler next door can still reach them. Nesting is kept, so they
//  are still only reachable through the tracker.
//

import CoreLocation
import Foundation
import OpenHikesData
import OpenHikesShared
import SwiftData

/// Preparing what the widget stores, kept out of the tracker's own body:
/// none of it touches the tracker's state, and all of it runs off the main
/// thread.
extension BackgroundTrailTracker {
    /// What a live-fix write actually put in the store, so the caller can
    /// decide whether the widget's basemaps need re-rendering without reading
    /// the file back to find out.
    nonisolated struct LiveFixWrite: Sendable {
        let snapshot: SharedTrailSnapshot
        let isNewTrail: Bool
    }

    /// What a route's heights give the widget's payload: the four totals,
    /// and the shape of the climb for the Trail Stats widget's profile.
    ///
    /// Read off a profile once and carried beside it, as the totals alone
    /// were, so a rebuild of the stored trail does not walk the route again.
    nonisolated struct SnapshotElevation: Sendable {
        /// How many heights the profile is drawn from. A large widget is
        /// some three hundred points wide, so more would be drawn on top of
        /// each other.
        static let profileSampleCount = 48

        let summary: RouteElevationSummary
        /// ``SharedTrailSnapshot/elevationProfileMeters``, or empty for a
        /// route with none.
        let profileMeters: [Double]

        init(_ profile: RouteProfile) {
            summary = profile.elevation
            profileMeters = Self.profileMeters(of: profile)
        }

        /// The route's heights at even steps of its length, or none for a
        /// route with no length or no heights. Each is the plotted sample
        /// nearest its step, which is O(log n): cheap enough to take beside
        /// every match.
        static func profileMeters(of profile: RouteProfile, count: Int = profileSampleCount) -> [Double] {
            let total = profile.totalDistanceMeters
            guard total > 0, count > 1 else { return [] }
            var heights: [Double] = []
            heights.reserveCapacity(count)
            for index in 0..<count {
                let distance = total * Double(index) / Double(count - 1)
                guard let sample = profile.sample(atDistance: distance) else { return [] }
                heights.append(sample.elevation)
            }
            return heights
        }
    }

    /// A background fix projected onto its route.
    nonisolated struct BackgroundMatch: Sendable {
        /// The hike the fix was matched against, reduced to values off the
        /// main actor so the write path never has to reach back for it.
        let input: HikeRouteInput
        /// The line the fix was matched against, as a walk names it —
        /// ``TrailWalkRecord/routeRevision(of:)`` — worked out here, off the
        /// main actor, where the line has been read anyway. It is what tells
        /// a walk its line has been edited.
        let walkRevision: String
        /// Carried so a rebuild of the stored trail doesn't walk the route a
        /// second time to recompute what this pass already has.
        let elevation: SnapshotElevation
        /// The published position, or `nil` when the fix did not land on the
        /// trail.
        let fix: SharedTrailSnapshot.LiveFix?
        /// Where matching should continue from next time, or `nil` to keep the
        /// existing reference.
        let matchedDistance: Double?
        /// How far the fix fell from the line, whether or not that was close
        /// enough to count as a match.
        ///
        /// **Kept for the unmatched case, which is the whole reason it is
        /// here.** ``matchedDistance`` and ``fix`` are both `nil` past the
        /// follow threshold, which used to throw the measurement away — and
        /// this is the feed that works while the phone is in a pocket, so it
        /// is the one that knows how far off the trail a hiker has walked.
        /// `nil` only when there was no nearest point at all, which is a
        /// route with nothing to measure against rather than a hiker who has
        /// left it.
        let offRouteMeters: Double?
    }

    /// The one hop this type makes off the main actor, and the only place its
    /// off-main work is entered from.
    ///
    /// `@concurrent` rather than `Task.detached`: the work stays inside the
    /// caller's task, so cancelling that task reaches the `Task.isCancelled`
    /// guards in `buildSnapshot` directly. Detached, those guards would read
    /// the *worker's* cancellation state and could never fire — the
    /// cancellation had to be forwarded by hand through a
    /// `withTaskCancellationHandler`, and even then only landed between the
    /// stages rather than inside the route-sized work.
    ///
    /// Its own function so the guarantee has somewhere to be tested at all.
    /// What it prevents is invisible at the call site and expensive in the
    /// field: a `Task {}` started from a method on this `@MainActor` type
    /// looks exactly like `Task.detached` and runs its body on the main
    /// thread — see `CloudSyncCoordinator.offMainThread(_:)`, which exists for
    /// the same reason after that mistake shipped once.
    @concurrent
    nonisolated static func offMainThread<T: Sendable>(
        _ work: @Sendable () -> T
    ) async -> T {
        assertOffMainThread("The widget feed's route and App Group work must stay off the main thread")
        return work()
    }

    /// Reads the tracked hike and projects a background fix onto its route.
    ///
    /// The read belongs here rather than at the call site because it is the
    /// larger half: fetching a five-hour hike materialises its externally
    /// stored route before any of the arithmetic below can start, and that
    /// measured worse than the two O(route points) passes that follow it.
    /// Doing it here is safe rather than clever — `ModelContainer` is
    /// `Sendable`, and the `ModelContext` built from it is created, used and
    /// discarded inside this one call, so neither it nor the non-`Sendable`
    /// `Hike` it vends ever crosses an isolation boundary. Only the
    /// ``HikeRouteInput`` of values taken from that hike leaves.
    ///
    /// The projection is `RouteProfile.nearestPointHeadingFirst(to:near:heading:)`
    /// rather than the foreground's `nearestPoint`: a fix's course outranks
    /// `referenceDistance` at once, because these fixes are too sparse to wait
    /// for the several that `FollowAnchor` does before believing a turn. The
    /// position published is the point that projection fell on, never one
    /// read back from its distance, the same rule the foreground's follows —
    /// see ``publishLiveFix(hike:profile:match:line:walk:)``.
    ///
    /// Returns `nil` when the hike is gone or too short to match against.
    nonisolated static func match(
        hikeID: UUID,
        in container: ModelContainer,
        to coordinate: CLLocationCoordinate2D,
        near referenceDistance: Double?,
        heading: CLLocationDirection?,
        timestamp: Date
    ) -> BackgroundMatch? {
        assertOffMainThread("Reading a hike for the widget feed must stay off the main thread")
        let context = ModelContext(container)
        let descriptor = FetchDescriptor<Hike>(predicate: #Predicate { $0.id == hikeID })
        guard let hike = (try? context.fetch(descriptor))?.first, hike.pointCount > 1 else { return nil }
        let input = HikeRouteInput(hike: hike)
        let profile = RouteProfile(route: input.route)
        let walkRevision = TrailWalkRecord.routeRevision(of: input.route)
        let elevation = SnapshotElevation(profile)
        // Taken once and read twice: the match decides whether there is a fix
        // to publish, and its distance from the line is worth reporting even
        // when there is not.
        let nearest = profile.nearestPointHeadingFirst(
            to: coordinate,
            near: referenceDistance,
            heading: heading
        )
        guard let match = nearest,
              match.offRouteMeters <= RouteProfile.followMatchThresholdMeters else {
            return BackgroundMatch(
                input: input,
                walkRevision: walkRevision,
                elevation: elevation,
                fix: nil,
                matchedDistance: nil,
                // The one thing this branch does know, and now says.
                offRouteMeters: nearest?.offRouteMeters
            )
        }
        return BackgroundMatch(
            input: input,
            walkRevision: walkRevision,
            elevation: elevation,
            fix: SharedTrailSnapshot.LiveFix(
                coordinate: .init(latitude: match.coordinate.latitude, longitude: match.coordinate.longitude),
                distanceAlongRouteMeters: match.distanceAlongRoute,
                offRouteMeters: match.offRouteMeters,
                timestamp: timestamp,
                elevationMeters: profile.sample(atDistance: match.distanceAlongRoute)?.elevation
            ),
            matchedDistance: match.distanceAlongRoute,
            offRouteMeters: match.offRouteMeters
        )
    }

    nonisolated static func buildSnapshotOffMain(
        from input: HikeRouteInput,
        liveFix: SharedTrailSnapshot.LiveFix?
    ) async -> SharedTrailSnapshot? {
        await offMainThread { buildSnapshot(from: input, liveFix: liveFix) }
    }

    nonisolated private static func buildSnapshot(
        from input: HikeRouteInput,
        liveFix: SharedTrailSnapshot.LiveFix?
    ) -> SharedTrailSnapshot? {
        guard !Task.isCancelled else { return nil }
        let profile = RouteProfile(route: input.route)
        guard !Task.isCancelled else { return nil }
        return buildSnapshot(
            from: input,
            elevation: SnapshotElevation(profile),
            liveFix: liveFix
        )
    }

    /// Internal because `SnapshotWriter` rebuilds through it, from its own
    /// file — the same trade `TrailBasemapRenderer.RenderInput` makes for
    /// `Render`.
    nonisolated static func buildSnapshot(
        from input: HikeRouteInput,
        elevation: SnapshotElevation,
        liveFix: SharedTrailSnapshot.LiveFix?
    ) -> SharedTrailSnapshot? {
        guard !Task.isCancelled else { return nil }
        // Decimated with both ends of its pauses kept, so the widget can draw
        // a drive between two walked pieces as a pause rather than as trail.
        let line = SharedTrailSnapshot.line(of: input.route, cutAt: input.route.trailRuns) { coordinate in
            SharedTrailSnapshot.CodableCoordinate(latitude: coordinate.latitude, longitude: coordinate.longitude)
        }
        return SharedTrailSnapshot(
            hikeID: input.hikeID,
            title: input.title,
            tintHex: input.tintHex,
            totalDistanceMeters: input.totalDistanceMeters,
            polyline: line.polyline,
            pauseIndices: line.pauseIndices,
            elevationLowMeters: elevation.summary.lowMeters,
            elevationHighMeters: elevation.summary.highMeters,
            elevationGainMeters: elevation.summary.gainMeters,
            elevationLossMeters: elevation.summary.lossMeters,
            elevationProfileMeters: elevation.profileMeters.isEmpty ? nil : elevation.profileMeters,
            liveFix: liveFix
        )
    }
}
