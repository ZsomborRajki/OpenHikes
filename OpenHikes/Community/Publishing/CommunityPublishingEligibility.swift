//
//  CommunityPublishingEligibility.swift
//  OpenHikes
//
//  Whether a hike is this hiker's to publish, and whether it is worth
//  publishing at all. Where an allowed hike is on its way to being published is
//  ``CommunityPublicationState``'s.
//
//  Three rules, and the first that applies is the one a hiker is told about:
//
//  1. **It is somebody else's.** Only a hike saved from the community carries
//     ``Hike/importedFromListingID``.
//  2. **It is too short** to be a walk anyone is looking for.
//  3. **It retraces something this hiker already shared.** Last, because it
//     needs a fetch.
//
//  When the trail is already in the list, the photographs may still go on it:
//  ``CommunityPublishingEligibility/photographsOnly(_:because:)``. That needs a
//  listing, so a retread of a hike still waiting for review is refused.
//
//  An imported GPX file is not refused, wherever it came from. And none of this
//  is a bar on quality, which the reviewer decides.
//

import Foundation
import OpenHikesData
import os
import SwiftData

/// Whether this hike may be offered to the community, and why not.
nonisolated enum CommunityPublishingEligibility: Equatable, Sendable {
    case eligible
    /// The trail is already in the list, and the photographs are what is new:
    /// where they would go, and why the route stays behind.
    case photographsOnly(CommunityPhotoTarget, because: Reason)
    case refused(Reason)

    /// Why a hike cannot be published, with what the screen has to name. The
    /// cases are in the linter's order. The rules are applied in the file
    /// header's.
    enum Reason: Equatable, Sendable {
        /// The same ground as a hike this hiker has already sent, whose title
        /// `title` is.
        case retreads(title: String)
        /// Saved from a route OpenStreetMap already had. Its own case, because
        /// there is no person whose work would be published again.
        case savedFromOpenStreetMap
        /// Saved from another hiker's listing. `author` is absent for a listing
        /// shared without a name.
        case savedFromTheCommunity(author: String?)
        /// Below ``minimumDistanceMeters``.
        case tooShort(meters: Double)
    }

    /// One kilometer, low enough that clearing it says only that this was a
    /// walk. Anything higher starts to leave out real ones, such as a gorge
    /// path or a town circuit.
    static let minimumDistanceMeters: Double = 1000

    /// What can be answered from this hike alone, for a toolbar button being
    /// laid out.
    ///
    /// The distance is checked after the provenance, so it never applies to a
    /// saved trail: photographs from half a mile of one are still worth adding.
    ///
    /// - Parameter title: What the hiker's own copy of the hike is called. Only
    ///   read for a saved trail (``CommunityPhotoTarget/title``).
    static func of(
        importedFromListingID: String?,
        importedAuthorName: String?,
        distanceMeters: Double,
        title: String = ""
    ) -> Self {
        if let importedFromListingID {
            // By the id and not by a missing author, because a hiker can
            // publish without typing a name.
            let saved: Reason = CommunityIdentity.isCurated(importedFromListingID)
                ? .savedFromOpenStreetMap
                : .savedFromTheCommunity(author: importedAuthorName)
            let target = CommunityPhotoTarget(
                listingID: importedFromListingID,
                title: title,
                authorName: saved.creditedAuthor
            )
            return .photographsOnly(target, because: saved)
        }
        if distanceMeters < minimumDistanceMeters {
            return .refused(.tooShort(meters: distanceMeters))
        }
        return .eligible
    }

    var isEligible: Bool { self == .eligible }

    /// Why the route is not going, whether or not the photographs may.
    var reason: Reason? {
        switch self {
        case .eligible: nil
        case .photographsOnly(_, let reason): reason
        case .refused(let reason): reason
        }
    }

    /// The hike the photographs would go on, or `nil` when there is not one.
    var photoTarget: CommunityPhotoTarget? {
        guard case .photographsOnly(let target, _) = self else { return nil }
        return target
    }
}

// MARK: - What the screen says

nonisolated extension CommunityPublishingEligibility.Reason {
    /// The headline: what is already true, and not what cannot happen.
    var title: String {
        switch self {
        case .savedFromTheCommunity: String(localized: "This trail is already shared")
        case .savedFromOpenStreetMap: String(localized: "This trail is already public")
        case .tooShort: String(localized: "This hike is too short to share")
        case .retreads: String(localized: "You’ve already shared this trail")
        }
    }

    /// Who published the trail these photographs would join, or `nil` when
    /// there is nobody to name: an OpenStreetMap route, or a hike of the
    /// hiker's own.
    var creditedAuthor: String? {
        guard case .savedFromTheCommunity(let author) = self else { return nil }
        let trimmed = author?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (trimmed?.isEmpty ?? true) ? nil : trimmed
    }

    /// What is true of the route, and what to do instead where the button under
    /// it does not say so. It never promises that the photographs go, because a
    /// hike may have none.
    ///
    /// - Parameter locale: A test seam: the distances are regional.
    func explanation(locale: Locale = .autoupdatingCurrent) -> String {
        switch self {
        case .savedFromTheCommunity(let author):
            let who = author.map { name in String(localized: "\(name) shared it") }
                ?? String(localized: "Another hiker shared it")
            return String(localized: """
            \(who), so it can’t be published again under your name. Your own photos can \
            go on the trail that’s already listed.
            """)
        case .tooShort(let meters):
            // `usage: .road`, as every other distance in the app, so that it is
            // in the unit of the figure it is compared with.
            let floor = Self.road(CommunityPublishingEligibility.minimumDistanceMeters, locale)
            let walked = Self.road(meters, locale)
            return String(localized: """
            Community hikes start at \(floor); this one is \(walked). It stays in your own list.
            """)
        case .savedFromOpenStreetMap:
            return String(localized: """
            You saved this from OpenStreetMap, where anyone can already find it. Your own \
            photos can go on the trail that’s already listed.
            """)
        case .retreads(let title):
            // It says nothing of the photographs, because the earlier hike may
            // still be waiting for review.
            return String(localized: "\(title) already covers the same ground, so this hike stays in your own list.")
        }
    }

    private static func road(_ meters: Double, _ locale: Locale) -> String {
        Measurement(value: meters, unit: UnitLength.meters)
            .formatted(
                .measurement(width: .abbreviated, usage: .road).locale(locale)
            )
    }

    /// Read out after the glyph on the hike's own screen. About the route
    /// alone, because the same reason can end in an offer or in a refusal.
    var shortLabel: String {
        switch self {
        case .savedFromTheCommunity: String(localized: "Saved from the community")
        case .savedFromOpenStreetMap: String(localized: "Saved from OpenStreetMap")
        case .tooShort: String(localized: "Too short to share")
        case .retreads: String(localized: "Already shared")
        }
    }
}

// MARK: - Asking it of a hike

/// Works out a hike's eligibility, the half that needs the library included.
@MainActor
enum CommunityPublishingCheck {
    private static let logger = Logger(subsystem: "OpenHikes", category: "Community")

    /// One already-shared hike, as much of it as the comparison and the offer
    /// need.
    struct SharedHike: Sendable {
        var title: String
        /// The published listing, or `nil` while it is waiting for review.
        var listingID: String?
        var route: [RouteCoordinate]
    }

    /// `hike`'s eligibility, or `nil` when the check could not be made.
    ///
    /// A failed read says nothing about the hikes, so it never answers
    /// `.eligible`: the hikes already shared answer `nil` at once, and this
    /// hike's line after one more try. The form holds its button on a `nil`.
    /// With nothing shared yet there is nothing to retrace, and the line is not
    /// waited for.
    ///
    /// - Parameters:
    ///   - context: Where the already-shared hikes are.
    ///   - fetchLine: How this hike's line is fetched, so that a suite can fail
    ///     it.
    ///   - fetchShared: How the hikes already shared are fetched, for the same
    ///     reason.
    static func eligibility(
        of hike: Hike,
        in context: ModelContext,
        fetchLine: @escaping @Sendable (ModelContext, PersistentIdentifier) throws -> Hike? = SelectedLine.fetchHike,
        fetchShared: @Sendable (ModelContext) throws -> [Hike] = sharedHikes
    ) async -> CommunityPublishingEligibility? {
        let cheap = CommunityPublishingEligibility.of(
            importedFromListingID: hike.importedFromListingID,
            importedAuthorName: hike.importedAuthorName,
            distanceMeters: hike.distanceMeters,
            title: hike.displayTitle
        )
        guard cheap.isEligible else { return cheap }

        // Off the main actor, because this runs as a sheet opens.
        let line = SelectedLine(fetch: fetchLine).read(of: hike)
        let others: [SharedHike]
        do {
            others = try await alreadyShared(
                in: context.container,
                excluding: hike.persistentModelID,
                fetch: fetchShared
            )
        } catch {
            logger.error("Could not read the hikes already shared: \(error.localizedDescription, privacy: .public)")
            return nil
        }
        guard !others.isEmpty else { return .eligible }

        guard let read = await lineRead(of: hike, from: line, fetch: fetchLine) else { return nil }
        guard let retread = await firstRetread(of: await read.route, among: others) else {
            return .eligible
        }
        let reason = CommunityPublishingEligibility.Reason.retreads(title: retread.title)
        // Only a published hike can take photographs: nobody can open one that
        // is waiting, and it may be declined.
        guard let listingID = retread.listingID else { return .refused(reason) }
        return .photographsOnly(
            // The earlier hike's title, the name on the community list, and no
            // author, because it is the hiker's own.
            CommunityPhotoTarget(
                listingID: listingID,
                title: retread.title,
                authorName: nil,
                isYours: true
            ),
            because: reason
        )
    }

    /// The read that has `hike`'s line: `read`, or, when its fetch failed, one
    /// more. `nil` when that fails too, because a failed read hands out a line
    /// with no points, and that retraces nothing.
    private static func lineRead(
        of hike: Hike,
        from read: SelectedLine.Read,
        fetch: @escaping @Sendable (ModelContext, PersistentIdentifier) throws -> Hike?
    ) async -> SelectedLine.Read? {
        guard await read.failed else { return read }
        let again = SelectedLine(fetch: fetch).read(of: hike)
        return await again.failed ? nil : again
    }

    /// Every hike this hiker has sent, as values. Read off the main actor in a
    /// context made here: each row is a whole line to decode, and five long
    /// ones held the opening sheet for most of a fifth of a second.
    ///
    /// One that is waiting for review counts, since it may be about to be a
    /// listing. Throws when the fetch fails, which is not the same answer as
    /// none.
    @concurrent
    static func alreadyShared(
        in container: ModelContainer,
        excluding hike: PersistentIdentifier,
        fetch: @Sendable (ModelContext) throws -> [Hike] = sharedHikes
    ) async throws -> [SharedHike] {
        assertOffMainThread("Reading the hikes already shared must stay off the main thread")
        return try fetch(ModelContext(container))
            .filter { $0.persistentModelID != hike }
            .map { other in
                SharedHike(
                    title: other.displayTitle,
                    listingID: other.communityListingID,
                    route: other.route
                )
            }
    }

    /// Every hike that carries a submission.
    nonisolated static func sharedHikes(_ context: ModelContext) throws -> [Hike] {
        try context.fetch(FetchDescriptor<Hike>(predicate: #Predicate { $0.communitySubmissionID != nil }))
    }

    /// The first already-shared hike this route retraces.
    @concurrent
    static func firstRetread(
        of route: [RouteCoordinate],
        among others: [SharedHike]
    ) async -> SharedHike? {
        others.first { CommunityRouteOverlap.isDuplicate(route, of: $0.route) }
    }
}
