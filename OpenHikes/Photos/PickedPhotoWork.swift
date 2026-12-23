//
//  PickedPhotoWork.swift
//  OpenHikes
//
//  The route-sized steps of filing photographs from the system picker, run off
//  the main actor for the reasons ``PhotoDiscoveryWork`` gives.
//
//  The line can change while a photograph's bytes load, are placed and are
//  written. So the hike is read again for every photograph once it is on disk,
//  the last wait before it is attached. If the plan no longer describes the
//  line, the photograph is placed and written again on a new one.
//
//  The steps are closures only so a suite can see which thread they ran on.
//  Nothing but ``standard`` is used by the app.
//

import CoreLocation
import Foundation
import OpenHikesData
import SwiftData

nonisolated struct PickedPhotoWork: Sendable {
    /// Fetches the hike a selection reads —
    /// ``HikePhotoSearchPlan/SourceRead/fetchHike(_:_:)``.
    let fetchHike: @Sendable (ModelContext, PersistentIdentifier) throws -> Hike?
    /// Builds the selection's plan, profile included.
    let buildPlan: @Sendable (HikePhotoSearchPlan.Source) -> HikePhotoSearchPlan
    /// Places one photograph by what it says about itself.
    let place: @Sendable (PickedPhotoMetadata, HikePhotoSearchPlan?, CLLocationCoordinate2D?) -> PickedPhotoPlacement

    static let standard = Self(
        fetchHike: HikePhotoSearchPlan.SourceRead.fetchHike,
        buildPlan: { HikePhotoSearchPlan(source: $0, profilesRoute: true) },
        place: { metadata, plan, fallback in
            PickedPhotoPlacement.resolve(metadata, plan: plan, fallback: fallback)
        }
    )

    /// The plan a selection starts from.
    ///
    /// `nil` for a selection filed under a place, which names no hike — see
    /// ``PhotoCaptureController/Filing/pickerSearchSource`` — for an import
    /// already cancelled, and for a hike the store no longer holds or could not
    /// read.
    @concurrent
    func plan(from read: HikePhotoSearchPlan.SourceRead?) async -> HikePhotoSearchPlan? {
        guard let read, !Task.isCancelled else { return nil }
        assertOffMainThread("Reading and indexing a hike's route for picked photos must stay off the main thread")
        return try? read.source(fetch: fetchHike).map(buildPlan)
    }

    /// What photographs are placed against from here on: `plan`, while it still
    /// describes the hike `read` names, and otherwise the plan that hike
    /// supports now. `nil` as for ``plan(from:)``.
    @concurrent
    func current(
        _ plan: HikePhotoSearchPlan,
        of read: HikePhotoSearchPlan.SourceRead
    ) async -> HikePhotoSearchPlan? {
        assertOffMainThread("Reading and indexing a hike's route for picked photos must stay off the main thread")
        guard let source = try? read.source(fetch: fetchHike) else { return nil }
        return source.fingerprint == plan.fingerprint ? plan : buildPlan(source)
    }

    /// Where one photograph belongs, by the capture time and position in its
    /// bytes.
    @concurrent
    func placement(
        of data: Data,
        plan: HikePhotoSearchPlan?,
        fallback: CLLocationCoordinate2D?
    ) async -> PickedPhotoPlacement {
        assertOffMainThread("Placing a picked photo must stay off the main thread")
        return place(PickedPhotoMetadata.read(data), plan, fallback)
    }
}

extension PhotoCaptureController.Filing {
    /// What a selection from the picker filed here is matched against, named on
    /// the hike's actor — see ``HikePhotoSearchPlan/SourceRead``.
    ///
    /// `nil` for a selection filed under a place, which is where its pictures
    /// are pinned whatever their clocks or cameras say — see
    /// ``PickedPhotoPlacement/resolve(_:plan:fallback:now:)``.
    var pickerSearchSource: HikePhotoSearchPlan.SourceRead? {
        placeID == nil ? HikePhotoSearchPlan.SourceRead(hike) : nil
    }
}
