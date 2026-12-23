//
//  PhotoDiscoveryWork.swift
//  OpenHikes
//
//  The route-sized steps of "Find Photos of This Hike", run off the main actor.
//
//  Reading the hike, indexing its line into a ``HikePhotoSearchPlan`` and
//  matching the library against it can take most of a second on a long trail.
//  So each step takes plain values and is `@concurrent`, never a bare `Task`,
//  which would inherit the controller's actor.
//  ``HikePhotoSearchPlan/SourceRead`` has how the hike itself is read.
//
//  The steps are closures so that a suite can see which thread each ran on,
//  hold one while the line changes, or make the fetch fail. The app uses only
//  ``standard``.
//

import Foundation
import OpenHikesData
import SwiftData

nonisolated struct PhotoDiscoveryWork: Sendable {
    /// Fetches the hike a search reads —
    /// ``HikePhotoSearchPlan/SourceRead/fetchHike(_:_:)``.
    let fetchHike: @Sendable (ModelContext, PersistentIdentifier) throws -> Hike?
    /// Builds the plan's indexes from what was read off the hike.
    let buildPlan: @Sendable (HikePhotoSearchPlan.Source) -> HikePhotoSearchPlan
    /// Matches the library's answer against a plan, leaving out the identifiers
    /// already attached.
    let matchAssets: @Sendable (HikePhotoSearchPlan, [PhotoLibraryAsset], Set<String>) -> [LibraryPhotoMatch]

    static let standard = Self(
        fetchHike: HikePhotoSearchPlan.SourceRead.fetchHike,
        buildPlan: { HikePhotoSearchPlan(source: $0) },
        matchAssets: { plan, assets, alreadyImported in
            plan.matches(assets: assets, alreadyImported: alreadyImported)
        }
    )

    /// The plan the hike `read` names supports.
    ///
    /// `nil` for a hike the store no longer holds, where an empty plan would
    /// say that its route has no clock. A read that fails throws, because the
    /// hike is still there: see ``PhotoDiscoveryController/Phase/readFailed``.
    @concurrent
    func plan(for read: HikePhotoSearchPlan.SourceRead) async throws -> HikePhotoSearchPlan? {
        assertOffMainThread("Reading and indexing a hike's route for a photo search must stay off the main thread")
        return try read.source(fetch: fetchHike).map(buildPlan)
    }

    /// What the hike `read` names holds now, to compare with the
    /// ``HikePhotoSearchPlan/fingerprint`` of a plan built earlier. `nil` for a
    /// hike the store no longer holds or could not read, which no plan can be
    /// shown to describe.
    @concurrent
    func fingerprint(of read: HikePhotoSearchPlan.SourceRead) async -> HikePhotoSearchPlan.Fingerprint? {
        assertOffMainThread("Reading a hike's route for a photo search must stay off the main thread")
        return (try? read.source(fetch: fetchHike))?.fingerprint
    }

    /// What `plan` makes of `assets`. Nothing for a search already cancelled,
    /// whose caller drops the answer.
    @concurrent
    func matches(
        in plan: HikePhotoSearchPlan,
        of assets: [PhotoLibraryAsset],
        alreadyImported: Set<String>
    ) async -> [LibraryPhotoMatch] {
        assertOffMainThread("Matching a photo search must stay off the main thread")
        guard !Task.isCancelled else { return [] }
        return matchAssets(plan, assets, alreadyImported)
    }
}
