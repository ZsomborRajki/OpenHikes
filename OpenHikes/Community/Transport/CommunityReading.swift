//
//  CommunityReading.swift
//  OpenHikes
//
//  The half of the community's seam a hiker browses through: the lists, and what
//  a listing opens onto. OpenStreetMap is behind this half alone
//  (``MergedCommunityTransport``).
//

import Foundation
import OpenHikesData

/// What browsing the community needs from a backend. None of it needs an
/// account.
///
/// The list queries take the blocked authors
/// (``CommunityListing/blockableAuthorID``), because `limit` is a budget and
/// only the conformance can read another page (``CommunityPageBudget``).
/// Filtering the answer alone would draw an empty list over a page of one
/// blocked author's hikes.
nonisolated protocol CommunityReading: Sendable {
    /// Published hikes that start within `area`'s radius of its center, nearest
    /// first, and, when `scope` asks, the curated routes in the part of the map
    /// `area` saw.
    ///
    /// A curated half that failed is reported beside the rows and not thrown
    /// (``CommunityNearbyAnswer``).
    ///
    /// `firstHalf` is handed whichever source lands first with rows, while the
    /// other is still being asked: CloudKit answers in under a second, and
    /// Overpass can queue a request for half a minute. The returned answer
    /// replaces it and is what ends the request.
    ///
    /// It is called at most once, and never with nothing: an empty half would
    /// draw *No community hikes here* over an area still being asked about.
    /// Trails still waiting for their lines do not go up early, and a
    /// conformance with one source never calls it. After it, only a
    /// cancellation is thrown. How the OpenStreetMap half went is in the whole
    /// answer alone.
    @concurrent
    func listings(
        near area: CommunitySearchArea,
        limit: Int,
        excluding: Set<String>,
        scope: CommunityNearbyScope,
        firstHalf: @Sendable (CommunityNearbyAnswer) async -> Void
    ) async throws -> CommunityNearbyAnswer

    /// Published hikes whose title matches `query`, newest first, then curated
    /// routes by name around `area`, the part of the map on screen, or `nil`
    /// before the map has reported one. CloudKit is asked by title alone,
    /// wherever the hike is.
    ///
    /// `firstHalf` is ``listings(near:limit:excluding:scope:firstHalf:)``'s, with
    /// the rows alone: a match brings no line, because the map draws none until
    /// one is opened.
    /// The curated half is ``CuratedTrailNotice/incomplete(_:)`` when a square
    /// could not be read, so the same text may be asked again.
    @concurrent
    func listings(
        matching query: String,
        near area: CommunitySearchArea?,
        limit: Int,
        excluding: Set<String>,
        firstHalf: @Sendable ([CommunityListing]) async -> Void
    ) async throws -> CommunityNearbyAnswer

    /// The coarse shape of each published hike's route, by
    /// ``CommunityListing/id``, in one request for the whole page. A curated
    /// route's comes with its row (``CommunityNearbyAnswer/outlines``).
    ///
    /// Partial by contract: a listing is missing when its submission has no
    /// outline or could not be read, and its pin still stands. Only a failure
    /// of the whole request throws.
    @concurrent
    func outlines(
        for listings: [CommunityListing]
    ) async throws -> [String: [RouteCoordinate]]

    /// The route and photographs behind a listing, downloaded into `directory`,
    /// which the caller owns and deletes.
    @concurrent
    func detail(
        for listing: CommunityListing,
        downloadingInto directory: URL
    ) async throws -> CommunityHikeDetail

    /// Every published set of photographs on the hike `listingID` names,
    /// downloaded into `directory`, oldest first. The caller owns and deletes
    /// `directory`. Asked when a hike opens, never for a list.
    ///
    /// `listingID` is a ``CommunityIdentity``. CloudKit is asked for a curated
    /// route's too, which has no record here and can still have photographs.
    ///
    /// - Parameter excluding: Blocked authors, by
    ///   ``CommunitySchema/Contribution/authorID``. Their sets must not be
    ///   downloaded. The field has no index, so a conformance filters after the
    ///   query and reads another page when one went on blocked sets
    ///   (``CommunityPageBudget``).
    @concurrent
    func contributedPhotos(
        for listingID: String,
        excluding: Set<String>,
        downloadingInto directory: URL
    ) async throws -> [CommunityPhotoContribution]

    /// Openly licensed photographs from Wikimedia Commons taken along `route`,
    /// downloaded into `directory`, for a curated route, and none for anything
    /// else. The route and the published photographs never wait for them.
    ///
    /// `progress` hears how many were picked and each one as it lands, in order
    /// and before the answer
    /// (``CommonsPhotoSourcing/photos(along:downloadingInto:progress:)``).
    @concurrent
    func commonsPhotos(
        for listing: CommunityListing,
        along route: [RouteCoordinate],
        downloadingInto directory: URL,
        progress: @Sendable (CommonsRouteProgress) async -> Void
    ) async throws -> [CommonsPhoto]

    /// `route`, a curated listing's line, with the heights OpenStreetMap does
    /// not carry, or as it came when there are none to add.
    ///
    /// Asked after ``detail(for:downloadingInto:)`` and not inside it: on a
    /// poor connection it can run for its whole budget, and the line on the map
    /// needs none of it. A hike saved before the heights land gets them when it
    /// is next opened (``HikeElevationFill``).
    @concurrent
    func filledHeights(of route: [RouteCoordinate], for listing: CommunityListing) async -> [RouteCoordinate]
}

nonisolated extension CommunityReading {
    /// No curated routes, so no photographs of them.
    @concurrent
    func commonsPhotos(
        for listing: CommunityListing,
        along route: [RouteCoordinate],
        downloadingInto directory: URL,
        progress _: @Sendable (CommonsRouteProgress) async -> Void
    ) async -> [CommonsPhoto] {
        []
    }

    /// No curated routes, so no heights to add to one.
    @concurrent
    func filledHeights(of route: [RouteCoordinate], for listing: CommunityListing) async -> [RouteCoordinate] {
        route
    }
}
