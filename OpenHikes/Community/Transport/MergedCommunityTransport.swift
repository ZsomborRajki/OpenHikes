//
//  MergedCommunityTransport.swift
//  OpenHikes
//
//  The community list's two sources, CloudKit and OpenStreetMap, behind one
//  ``CommunityTransporting``. Nothing above it asks two.
//
//  - **A published hike never loses its place to a curated one.** The limit is
//    spent on CloudKit first, and curated routes fill what is left.
//  - **One source failing is not the answer failing.** A curated failure is
//    reported beside the rows (``CuratedTrailOutcome``), with the trails this
//    device already holds nearby. Only when neither has rows does CloudKit's
//    failure throw.
//  - **OpenStreetMap is asked only when the question covers it**
//    (``CommunityNearbyScope``). A refill the app makes for itself does not.
//  - **Whichever half lands first with rows goes up early**, and the merged
//    answer replaces it. A curated route goes early only if it came with its
//    line, because fetching one waits until the page's room is known.
//  - **A curated listing never reaches CloudKit.** A call about one listing
//    routes on its ``CommunityOrigin``, not on how its id is spelled, and a
//    takedown refuses a curated one: it would build record ids out of its names
//    and delete them.
//

import Algorithms
import CoreLocation
import Foundation
import OpenHikesData
import os

/// The published hikes and the curated routes, as one list.
nonisolated struct MergedCommunityTransport: CommunityTransporting {
    private static let logger = Logger(subsystem: "OpenHikes", category: "Community")

    let published: any CommunityTransporting
    let curated: any CuratedTrailSourcing
    /// Where a curated route's heights come from. The default answers nothing,
    /// so that only the composition root can reach the tile server
    /// (``OpenHikesModel/makeCommunityTransport(retryDeadline:)``).
    var elevation: any CuratedElevationSourcing = DormantElevationSource()
    /// Where a curated route's photographs come from, with a default that
    /// answers nothing, as ``elevation`` has.
    var commons: any CommonsPhotoSourcing = DormantCommonsPhotoSource()
}

// MARK: - Browsing

nonisolated extension MergedCommunityTransport {
    @concurrent
    func listings(
        near area: CommunitySearchArea,
        limit: Int,
        excluding: Set<String>,
        scope: CommunityNearbyScope,
        firstHalf: @Sendable ([CommunityListing]) async -> Void
    ) async throws -> CommunityNearbyAnswer {
        // Both halves at once (see the file's header).
        let (publishedAnswer, listed) = await race(
            published: { await attemptPublished(near: area, limit: limit, excluding: excluding) },
            curated: { await listCurated(near: area, limit: limit, for: scope) },
            early: { drawnEarly($0, limit: limit) },
            // A published-only question has no other half to go up ahead of.
            handsUpEarly: scope != .publishedOnly,
            firstHalf: { await firstHalf(nearestFirst($0, to: area.coordinate)) }
        )
        let room = max(0, limit - publishedAnswer.rows.count)
        // Lines are fetched only for the rows that fit beside the published
        // ones, whichever half landed first.
        let curatedRows = scope == .publishedOnly || room == 0
            ? CuratedAttempt.notAsked
            : await complete(Array(listed.trails.prefix(room)))

        let (rows, failure) = merge(
            published: publishedAnswer,
            curated: curatedRows.trails,
            limit: limit
        )
        if let failure { throw failure }
        return CommunityNearbyAnswer(
            listings: nearestFirst(rows, to: area.coordinate),
            curated: outcome(listed: listed, completed: curatedRows, for: scope)
        )
    }

    @concurrent
    func outlines(
        for listings: [CommunityListing]
    ) async throws -> [String: [RouteCoordinate]] {
        // `partitioned(by:)` answers (does not satisfy, satisfies).
        let (publishedListings, curatedListings) = listings.partitioned(by: \.isCurated)
        async let publishedOutlines: [String: [RouteCoordinate]] = publishedListings.isEmpty
            ? [:]
            : published.outlines(for: publishedListings)

        // Only rows that have a line. A row whose geometry was refused has
        // none, and asking here would send Overpass another request straight
        // behind its refusal. Its line comes when the hiker opens the row.
        //
        // One question about every relation at once: a drawn row's line is
        // usually in the cache, and a loop of single lookups would make every
        // miss a round trip of its own.
        //
        // The lookup throws only when it found none of them and Overpass
        // refused. That is this request's failure when there are no published
        // lines to draw, because an empty answer reads as *these pins have no
        // line*, and ``CommunityBrowser`` would not ask again. Beside published
        // lines it is logged.
        var outlines: [String: [RouteCoordinate]] = [:]
        let drawable = curatedListings.filter { $0.drawnDistanceMeters != nil }
        var trails: [Int64: CuratedTrail] = [:]
        var curatedFailure: (any Error)?
        do {
            trails = try await curated.trails(of: drawable.compactMap(\.relationID))
        } catch {
            guard !publishedListings.isEmpty else { throw error }
            curatedFailure = error
        }
        for listing in drawable {
            guard let relationID = listing.relationID,
                  let trail = trails[relationID]
            else { continue }
            outlines[listing.id] = CommunityRouteOutline
                .simplified(trail.route)
                .map(RouteCoordinate.init)
        }

        do {
            for (id, outline) in try await publishedOutlines {
                outlines[id] = outline
            }
        } catch {
            // Partial by contract, while the curated half answered. A request
            // about published hikes alone has nothing left, and there the
            // failure is the request's.
            guard !curatedListings.isEmpty, curatedFailure == nil else { throw error }
            Self.logger.error(
                """
                Published outlines unavailable, drawing \(outlines.count, privacy: .public) \
                curated lines: \(error.localizedDescription, privacy: .public)
                """
            )
        }
        if let curatedFailure {
            guard !outlines.isEmpty else { throw curatedFailure }
            Self.logger.error(
                """
                Curated outlines unavailable, drawing \(outlines.count, privacy: .public) \
                published lines: \(curatedFailure.publicLogText, privacy: .public)
                """
            )
        }
        return outlines
    }

    @concurrent
    func detail(
        for listing: CommunityListing,
        downloadingInto directory: URL
    ) async throws -> CommunityHikeDetail {
        guard let relationID = listing.relationID else {
            return try await published.detail(for: listing, downloadingInto: directory)
        }
        guard let trail = try await curated.trail(of: relationID) else {
            throw CommunityFailure.noLongerAvailable
        }
        // Without its heights, which are asked for once the route is on screen
        // (``filledHeights(of:for:)``).
        return CommunityHikeDetail(
            listing: CommunityListing(curated: trail, editedAt: listing.publishedAt),
            route: trail.route,
            // On a route relation this is usually the places it passes, which
            // is what the screen's *Details* row is for.
            trackDescription: BoundedText.bounded(trail.tags["description"], to: .notes),
            photoPins: [],
            photoFileURLs: [],
            photosOnRecord: 0
        )
    }
}

// MARK: - Everything only a published hike has

nonisolated extension MergedCommunityTransport {
    @concurrent
    func submit(_ draft: CommunitySubmissionDraft) async throws -> String {
        try await published.submit(draft)
    }

    /// Always CloudKit: a submission is one, whatever trail it came from.
    @concurrent
    func queueForReview(submissionID: String) async throws {
        try await published.queueForReview(submissionID: submissionID)
    }

    /// Always CloudKit: a ``Hike/communitySubmissionID`` is a record name.
    @concurrent
    func publication(of submissionID: String) async throws -> CommunityListing? {
        try await published.publication(of: submissionID)
    }

    @concurrent
    func holdsSubmission(_ submissionID: String) async throws -> Bool {
        try await published.holdsSubmission(submissionID)
    }

    @concurrent
    func reviewQueue() async throws -> CommunityReviewBatch {
        try await published.reviewQueue()
    }

    @concurrent
    func detail(
        ofPending pending: CommunityPendingSubmission,
        downloadingInto directory: URL
    ) async throws -> CommunityHikeDetail {
        try await published.detail(ofPending: pending, downloadingInto: directory)
    }

    @concurrent
    func keepOnlyPhotos(
        _ kept: [CommunityKeptPhoto],
        of pending: CommunityPendingSubmission,
        staging: URL
    ) async throws {
        try await published.keepOnlyPhotos(kept, of: pending, staging: staging)
    }

    @concurrent
    func publish(_ pending: CommunityPendingSubmission) async throws -> CommunityListing {
        try await published.publish(pending)
    }

    @concurrent
    func decline(_ pending: CommunityPendingSubmission) async throws {
        try await published.decline(pending)
    }

    /// Refuses a curated route, which has no records to delete (see the file's
    /// header). ``CommunityHikeView`` does not offer the action for one; this
    /// is the guard behind that.
    @concurrent
    func takeDown(_ listing: CommunityListing) async throws -> CommunityTakedownOutcome {
        guard !listing.isCurated else {
            Self.logger.error(
                "Refused to take down \(listing.id, privacy: .public): it is not a published hike."
            )
            throw CommunityFailure.notPermitted
        }
        return try await published.takeDown(listing)
    }

    // MARK: - Contributed photographs

    // Always CloudKit, for a curated trail too: a contribution is a record in
    // the public database whichever kind of trail it is about.

    @concurrent
    func submitPhotos(_ draft: CommunityPhotoDraft) async throws -> String {
        try await published.submitPhotos(draft)
    }

    @concurrent
    func queuePhotosForReview(submissionID: String) async throws {
        try await published.queuePhotosForReview(submissionID: submissionID)
    }

    @concurrent
    func contribution(of photoSubmissionID: String) async throws -> String? {
        try await published.contribution(of: photoSubmissionID)
    }

    @concurrent
    func contributedPhotos(
        for listingID: String,
        excluding: Set<String>,
        downloadingInto directory: URL
    ) async throws -> [CommunityPhotoContribution] {
        try await published.contributedPhotos(
            for: listingID,
            excluding: excluding,
            downloadingInto: directory
        )
    }

    /// Asks Commons about a curated route and nothing about any other: a
    /// published hike carries the photographs its author took.
    @concurrent
    func commonsPhotos(
        for listing: CommunityListing,
        along route: [RouteCoordinate],
        downloadingInto directory: URL,
        progress: @Sendable (CommonsRouteProgress) async -> Void
    ) async throws -> [CommonsPhoto] {
        guard listing.isCurated else { return [] }
        return try await commons.photos(along: route, downloadingInto: directory, progress: progress)
    }

    /// Adds heights to a curated route alone: a published hike's are its
    /// author's. A square that would not come leaves the route as it came.
    @concurrent
    func filledHeights(of route: [RouteCoordinate], for listing: CommunityListing) async -> [RouteCoordinate] {
        guard listing.isCurated else { return route }
        return await elevation.filled(route)
    }

    @concurrent
    func photos(
        ofPending pending: CommunityPendingPhotos,
        downloadingInto directory: URL
    ) async throws -> CommunityPhotoContribution {
        try await published.photos(ofPending: pending, downloadingInto: directory)
    }

    @concurrent
    func keepOnlyPhotos(
        _ kept: [CommunityKeptPhoto],
        ofPending pending: CommunityPendingPhotos,
        staging: URL
    ) async throws {
        try await published.keepOnlyPhotos(kept, ofPending: pending, staging: staging)
    }

    @concurrent
    func publishPhotos(
        _ pending: CommunityPendingPhotos
    ) async throws -> CommunityPhotoContribution {
        try await published.publishPhotos(pending)
    }

    @concurrent
    func declinePhotos(_ pending: CommunityPendingPhotos) async throws {
        try await published.declinePhotos(pending)
    }

    @concurrent
    func takeDownPhotos(_ contribution: CommunityPhotoAttribution) async throws -> CommunityTakedownOutcome {
        try await published.takeDownPhotos(contribution)
    }
}

// MARK: - Merging two answers

// `nonisolated` spelled out: without it Xcode 26.6 makes the nested types
// main-actor isolated, and the build fails (*Concurrency* in `AGENTS.md`).
nonisolated private extension MergedCommunityTransport {
    /// The CloudKit half of a nearby question, which is
    /// ``CommunityNearbyScope/publishedOnly`` whatever the question's own scope
    /// is.
    func attemptPublished(
        near area: CommunitySearchArea,
        limit: Int,
        excluding: Set<String>
    ) async -> PublishedAttempt {
        await attempt {
            try await published.listings(
                near: area,
                limit: limit,
                excluding: excluding,
                scope: .publishedOnly,
                firstHalf: { _ in /* one source has no first half */ }
            ).listings
        }
    }

    /// The trails worth drawing while CloudKit is still out: a whole page of
    /// them, less any row still waiting for its line.
    ///
    /// A row in hand costs no request to complete and is never followed by a
    /// thrown answer. Some may leave the list when the merged answer lands,
    /// because the limit goes to published hikes first.
    func drawnEarly(_ trails: [CuratedTrail], limit: Int) -> [CommunityListing] {
        trails.prefix(max(0, limit))
            .filter { !$0.route.isEmpty }
            .map { CommunityListing(curated: $0, editedAt: .now) }
    }

    /// The listing pass; nothing, for a question that did not ask for it; or
    /// what is already on the device, when there was no answer.
    ///
    /// It runs beside CloudKit, before anybody knows which rows will fit, so
    /// for a wide area it brings no lines: a page of them is 420 KB to 1.4 MB
    /// (``CuratedTrailQuery/areaRequest(in:)``).
    ///
    /// **The fall-back keeps the outage.** Its rows are what happens to be on
    /// the device and not the area's trails, so the caption still says that
    /// half was refused. An answer for part of the area falls back only when
    /// that part holds no rows, and keeps its ``CuratedListing/gap``.
    func listCurated(
        near area: CommunitySearchArea,
        limit: Int,
        for scope: CommunityNearbyScope
    ) async -> CuratedAttempt {
        guard scope == .withCuratedTrails else { return .notAsked }
        let attempt = await attemptCurated {
            try await curated.listings(near: area, limit: limit)
        }
        let isEmptyPart = attempt.gap != nil && attempt.trails.isEmpty
        guard attempt.outage != nil || isEmptyPart else { return attempt }
        let stored = await curated.cachedTrails(near: area, limit: limit)
        Self.logger.notice(
            """
            A curated search had no answer; drawing \(stored.count, privacy: .public) \
            trails already on this device.
            """
        )
        return CuratedAttempt(trails: stored, outage: attempt.outage, gap: attempt.gap)
    }

    /// The geometry pass, with its refusal reported and not raised. A refused
    /// line does not cost its row (``CuratedTrailSourcing/completed(_:)``).
    ///
    /// The `catch` is for a superseded search: ``CuratedTrailOutage/init(_:)``
    /// refuses a `CancellationError`, so it leaves with no rows and no outage.
    func complete(_ listed: [CuratedTrail]) async -> CuratedAttempt {
        let completion: CuratedCompletion
        do {
            completion = try await curated.completed(listed)
        } catch {
            let outage = CuratedTrailOutage(error)
            if outage != nil {
                Self.logger.error(
                    "Curated geometry unavailable: \(error.publicLogText, privacy: .public)"
                )
            }
            return CuratedAttempt(trails: [], outage: outage)
        }
        if completion.outage != nil {
            let drawn = completion.trails.count { !$0.route.isEmpty }
            Self.logger.notice(
                """
                Overpass drew \(drawn, privacy: .public) lines of \
                \(listed.count, privacy: .public); the rest are offered without one.
                """
            )
        }
        return CuratedAttempt(trails: completion.trails, outage: completion.outage)
    }

    /// The curated half, which may fail without ending the request. The reason
    /// is carried back, so that the caption can tell a refusal from an area
    /// with no trails. A cancellation is neither logged nor an outage.
    func attemptCurated(
        _ work: () async throws -> CuratedListing
    ) async -> CuratedAttempt {
        do {
            let listing = try await work()
            return CuratedAttempt(trails: listing.trails, outage: nil, gap: listing.gap)
        } catch {
            let outage = CuratedTrailOutage(error)
            if outage != nil {
                Self.logger.error(
                    "Curated trails unavailable: \(error.publicLogText, privacy: .public)"
                )
            }
            return CuratedAttempt(trails: [], outage: outage)
        }
    }

    /// What to report about the OpenStreetMap half: nothing, a count, a refusal
    /// or a part.
    ///
    /// The listing pass's outage comes first, because it explains an answer
    /// with no trails, and a gap comes before the count, because rows beside a
    /// gap count nothing. The count is what OpenStreetMap had near the area,
    /// not what the page had room for.
    ///
    /// The scope is asked, because an attempt that was never made and an empty
    /// area hold the same values.
    func outcome(
        listed: CuratedAttempt,
        completed: CuratedAttempt,
        for scope: CommunityNearbyScope
    ) -> CuratedTrailOutcome {
        guard scope == .withCuratedTrails else { return .notAsked }
        if let outage = listed.outage ?? completed.outage { return .outage(outage) }
        if let gap = listed.gap { return .partial(gap) }
        return .trails(listed.trails.count)
    }

    /// `rows` nearest `coordinate` first, each measured once and not twice in
    /// every comparison.
    func nearestFirst(
        _ rows: [CommunityListing],
        to coordinate: CLLocationCoordinate2D
    ) -> [CommunityListing] {
        rows
            .map { ($0, RouteGeometry.distanceMeters(from: coordinate, to: $0.coordinate)) }
            .sorted { $0.1 < $1.1 }
            .map(\.0)
    }
}

// MARK: - Shared by both searches

// Internal so that `MergedCommunityTransport+Titles.swift` races and merges a
// typed name's halves the same way.
nonisolated extension MergedCommunityTransport {
    /// What the CloudKit half came back with: its rows, or why there are none.
    /// The reason is a ``CommunityFailure`` or a `CancellationError`. Typed as
    /// the first alone, a cancellation would be drawn as an outage.
    typealias PublishedAttempt = (rows: [CommunityListing], failure: (any Error)?)

    /// What the OpenStreetMap half came back with, and why it did not. Rows and
    /// an outage can both be there.
    nonisolated struct CuratedAttempt: Sendable {
        var trails: [CuratedTrail]
        var outage: CuratedTrailOutage?
        /// Why ``trails`` may be only part of the area's
        /// (``CuratedListing/gap``).
        var gap: CuratedTrailOutage?

        /// A pass that was never made, which is not an outage.
        static let notAsked = Self(trails: [], outage: nil)
    }

    /// One half of an answer, as it lands.
    nonisolated private enum Half: Sendable {
        case published(PublishedAttempt)
        case curated(CuratedAttempt)
    }

    /// Asks both halves side by side and hands the first to land with rows to
    /// `firstHalf` while the other is still out, at most once and never with
    /// nothing. The trails go up only while CloudKit is out, since after it the
    /// merge is next.
    ///
    /// A task group, because two `async let`s are awaited in the order they are
    /// written, and either half can be the slow one.
    ///
    /// - Parameters:
    ///   - earlyRows: The rows worth handing up out of the trails that landed.
    ///   - handsUpEarly: Whether anything may go up before the answer.
    func race(
        published askPublished: @escaping @Sendable () async -> PublishedAttempt,
        curated askCurated: @escaping @Sendable () async -> CuratedAttempt,
        early earlyRows: @Sendable ([CuratedTrail]) -> [CommunityListing],
        handsUpEarly: Bool = true,
        firstHalf: @Sendable ([CommunityListing]) async -> Void
    ) async -> (published: PublishedAttempt, curated: CuratedAttempt) {
        await withTaskGroup(of: Half.self) { group in
            group.addTask { .published(await askPublished()) }
            group.addTask { .curated(await askCurated()) }
            var published: PublishedAttempt = ([], nil)
            var curated = CuratedAttempt.notAsked
            var publishedLanded = false
            var handedUp = !handsUpEarly
            for await half in group {
                let early: [CommunityListing]
                switch half {
                case .published(let attempt):
                    published = attempt
                    publishedLanded = true
                    early = attempt.rows
                case .curated(let attempt):
                    curated = attempt
                    early = publishedLanded ? [] : earlyRows(attempt.trails)
                }
                guard !handedUp, !early.isEmpty else { continue }
                handedUp = true
                await firstHalf(early)
            }
            return (published, curated)
        }
    }

    /// Runs `work`, turning a failure into one to report later, so that neither
    /// half ends the other.
    ///
    /// Logged here as well, because ``merge(published:curated:limit:)`` drops
    /// the failure when there are trails to draw. A cancellation is not logged,
    /// and stays a `CancellationError`: ``CommunityBrowser`` drops one, and
    /// would draw `.unavailable` as an outage.
    func attempt(
        _ work: () async throws -> [CommunityListing]
    ) async -> PublishedAttempt {
        do {
            return (try await work(), nil)
        } catch let error where RequestCancellation.covers(error) {
            return ([], CancellationError())
        } catch {
            Self.logger.error(
                "Published hikes unavailable: \(error.localizedDescription, privacy: .public)"
            )
            return ([], CommunityFailure(error))
        }
    }

    /// The two halves as one page, the published half first. The failure is
    /// returned for the caller to throw.
    func merge(
        published: PublishedAttempt,
        curated: [CuratedTrail],
        limit: Int
    ) -> (rows: [CommunityListing], failure: (any Error)?) {
        let room = max(0, limit - published.rows.count)
        let curatedRows = curated.prefix(room).map { trail in
            CommunityListing(curated: trail, editedAt: .now)
        }
        guard !published.rows.isEmpty || !curatedRows.isEmpty else {
            // Nothing from either. With no failure that is a real answer:
            // nothing near there.
            return ([], published.failure)
        }
        return (published.rows + curatedRows, nil)
    }
}
