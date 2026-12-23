//
//  HikePhotoSearchPlan.swift
//  OpenHikes
//
//  Everything a hike can say about when its hiker was out, and in what order
//  those answers are trusted.
//
//  **A photograph taken inside the route's own window is the route's to place,
//  including when the route refuses it.** Its refusals are right, for a picture
//  inside a GPS gap or one whose camera disagrees with the walk, and a
//  ``HikeWalk``, a window and a covered stretch, is too coarse to overrule
//  them. Walks answer only for the moments the route cannot speak to, which on
//  a line with no times is every moment.
//
//  The windows are never joined into one span: for a trail recorded in 2019 and
//  walked this morning, that would ask for every photograph taken in between.
//

import Algorithms
import Foundation
import OpenHikesData
import OpenHikesShared

nonisolated struct HikePhotoSearchPlan: Sendable {
    /// `nil` when the route's points carry no timestamps.
    let timeline: HikePhotoTimeline?
    /// Finished walks along this trail, oldest first.
    let walks: [HikeWalkPhotoTimeline]
    let route: [RouteCoordinate]
    /// For ``LibraryPhotoMatcher``'s off-route test, built once per search, and
    /// only with a ``timeline``: the walks test against ``profile``.
    let legs: RecordedRouteLegs?
    /// Built only with walks to place photographs along, or when the caller
    /// asks, because it is route-sized work.
    let profile: RouteProfile?
    /// What this plan was built from, to set beside what its hike holds later.
    let fingerprint: Fingerprint

    /// - Parameter profilesRoute: Build ``profile`` with no walks too, for the
    ///   picker, which projects a photograph's own position onto the line.
    init(
        timeline: HikePhotoTimeline?,
        walks: [HikeWalkPhotoTimeline],
        route: [RouteCoordinate],
        profilesRoute: Bool = false
    ) {
        self.timeline = timeline
        self.walks = walks
        self.route = route
        legs = timeline == nil ? nil : RecordedRouteLegs(route: route)
        profile = walks.isEmpty && !profilesRoute ? nil : RouteProfile(route: route)
        fingerprint = Fingerprint(route: route, walks: walks)
    }

    /// Nothing to search by: ``PhotoDiscoveryController/Phase/unsupported``.
    var isEmpty: Bool { timeline == nil && walks.isEmpty }

    /// The windows to ask the photo library for, ascending. Overlaps are the
    /// ordinary case, and are merged: a recording writes a ``HikeWalk`` of its
    /// own over the route's window.
    var searchWindows: [ClosedRange<Date>] {
        var windows = walks.map(\.searchWindow)
        if let routeWindow = timeline?.searchWindow { windows.append(routeWindow) }
        windows.sort { $0.lowerBound < $1.lowerBound }
        var merged: [ClosedRange<Date>] = []
        for window in windows {
            if let last = merged.last, window.lowerBound <= last.upperBound {
                merged[merged.count - 1] = last.lowerBound...max(last.upperBound, window.upperBound)
            } else {
                merged.append(window)
            }
        }
        return merged
    }

    /// Every asset that belongs to this hike, in the order they were taken.
    ///
    /// - Parameters:
    ///   - assets: What the library returned for ``searchWindows``. One outside
    ///     every window is refused here too.
    ///   - alreadyImported: See ``Hike/importedPhotoAssetIdentifiers``.
    func matches(
        assets: [PhotoLibraryAsset],
        alreadyImported: Set<String> = []
    ) -> [LibraryPhotoMatch] {
        assets
            .filter { !alreadyImported.contains($0.localIdentifier) }
            .sorted { $0.createdAt < $1.createdAt }
            .compactMap(match)
    }

    /// The precedence in this file's header, applied to one asset.
    private func match(_ asset: PhotoLibraryAsset) -> LibraryPhotoMatch? {
        if let timeline, timeline.searchWindow.contains(asset.createdAt) {
            // A refusal is an answer too. The legs are unwrapped in here, so a
            // plan without them cannot hand the route's moment to a walk.
            return legs.flatMap { LibraryPhotoMatcher.match(asset, timeline: timeline, legs: $0) }
        }
        guard let profile else { return nil }
        // The first walk whose window holds the moment and that places the
        // photograph: where two overlap, the later is asked once the earlier
        // has refused.
        return walks.firstNonNil { walk in
            walk.searchWindow.contains(asset.createdAt)
                ? LibraryPhotoMatcher.match(asset, walk: walk, profile: profile)
                : nil
        }
    }
}

nonisolated extension HikePhotoSearchPlan {
    /// What a plan is built from: plain values and no model, so the route-sized
    /// indexing can run off the main actor — see ``PhotoDiscoveryWork`` and
    /// ``PickedPhotoWork``.
    struct Source: Sendable {
        let route: [RouteCoordinate]
        /// Only the walks along `route`: see ``Hike/walkPhotoTimelines``.
        let walks: [HikeWalkPhotoTimeline]

        /// Reads every point, so it is worked out off the main actor too.
        var fingerprint: Fingerprint { Fingerprint(route: route, walks: walks) }
    }

    /// What a plan's answers rest on, small enough to outlive the plan:
    /// everything that can move a pin, and nothing that cannot. A height is
    /// left out, because ``HikeElevationFill`` writes a new line with every
    /// point where it was, and so is ``RouteMotion``.
    ///
    /// By value, because ``Hike/lineRevision`` moves only for a line this
    /// context wrote, and a walk has no counter. Not
    /// ``TrailWalkRecord/routeRevision(of:)``, which leaves the clock out.
    struct Fingerprint: Equatable, Sendable {
        private let line: UInt64
        private let walks: [HikeWalkPhotoTimeline]

        init(route: [RouteCoordinate], walks: [HikeWalkPhotoTimeline]) {
            var hasher = StableHasher()
            for point in route {
                hasher.combine(point.latitude)
                hasher.combine(point.longitude)
                if let timestamp = point.timestamp { hasher.combine(timestamp.timeIntervalSinceReferenceDate) }
                if let boundary = point.boundary { hasher.combine(boundary.rawValue) }
                if let provenance = point.provenance { hasher.combine(provenance.rawValue) }
            }
            line = hasher.value
            self.walks = walks
        }
    }

    init(source: Source, profilesRoute: Bool = false) {
        self.init(
            timeline: HikePhotoTimeline(route: source.route),
            walks: source.walks,
            route: source.route,
            profilesRoute: profilesRoute
        )
    }
}

extension Hike {
    /// What this hike's ``HikePhotoSearchPlan`` is built from, read on the
    /// thread that owns this row's context: ``HikePhotoSearchPlan/SourceRead``.
    nonisolated var photoSearchSource: HikePhotoSearchPlan.Source {
        HikePhotoSearchPlan.Source(route: route, walks: walkPhotoTimelines)
    }
}
