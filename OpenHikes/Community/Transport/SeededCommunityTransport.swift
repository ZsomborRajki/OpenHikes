//
//  SeededCommunityTransport.swift
//  OpenHikes
//
//  A public database for UI launches, with hikes in it that nobody published. A
//  launch gets one only by name, `--ui-test-community=<scenario>`. Every other
//  test launch has no transport at all (*Rules that hold it up* in
//  `AGENTS.md`).
//
//  Only the database is faked: the browser, the payload checks, the import, the
//  block list and the forms are the shipping code, and the photographs are real
//  JPEGs.
//
//  Three listings by two authors: Anna published the first and the third, so
//  blocking her leaves one row, which an emptied list would not. Only the first
//  has photographs. Every route starts within a few kilometers of the trailhead
//  scenarios start the map at (`--ui-test-map-start`).
//

import CoreLocation
import Foundation
import OpenHikesData

#if DEBUG

/// A stand-in for the public database, seeded from the launch argument.
nonisolated struct SeededCommunityTransport: CommunityTransporting {
    /// Which shape of database this launch wants.
    enum Scenario: String, CaseIterable {
        /// ``curated``, plus photographs from Wikimedia Commons along its
        /// OpenStreetMap routes (``SeededCommonsPhotoSource``). Apart from
        /// ``curated``, so that a test for a contributed photograph cannot pass
        /// on a Commons one.
        case commons = "commons"
        /// ``seeded``, plus curated routes from OpenStreetMap: the mixed list
        /// the shipping app draws.
        case curated = "curated"
        /// The curated routes with nothing published beside them.
        case curatedAlone = "curatedAlone"
        /// ``curatedAlone`` for one search, and then no signal: every search
        /// after the first fails over the routes it found.
        case curatedThenUnreachable = "curatedThenUnreachable"
        /// ``seeded``, and a reviewer who has said no: what this launch uploads
        /// is gone when it is asked about.
        case declined = "declined"
        /// Nothing published anywhere near here.
        case empty = "empty"
        /// Every read fails.
        case failing = "failing"
        /// ``seeded``, and a reviewer who has said yes: `publication(of:)`
        /// answers with a listing, which is the one way a hike becomes
        /// published.
        case published = "published"
        /// ``seeded``, plus a review queue with something in it: the stand-in
        /// for an account in the role.
        case reviewing = "reviewing"
        /// ``reviewing``, and a connection lost between the two deletes of the
        /// first photo takedown: the photographs are unlisted, and their
        /// submission is still there.
        case reviewingCutShort = "reviewingCutShort"
        /// Three published hikes, one of them with photographs.
        case seeded = "seeded"
        /// Two published walks and two waymarked routes around the Königssee,
        /// for the App Store frame of the nearby list
        /// (`SeededCommunityShowcase.swift`).
        case showcase = "showcase"
        /// ``published`` once, and gone every time after: a hike this device
        /// believed was live and then found taken down.
        ///
        /// One yes is enough, because `refresh` stops asking once
        /// ``Hike/communityListingID`` is set, so the second call is the
        /// hiker's own tap.
        case takenDown = "takenDown"

        /// The scenario a launch argument names, or `nil` for a launch that did
        /// not ask, which gets no transport.
        init?(argument: String?) {
            guard let argument, let named = Self(rawValue: argument) else { return nil }
            self = named
        }
    }

    let scenario: Scenario
    /// The one yes of ``Scenario/takenDown``.
    private let onlyYes = SeededOnce()
    /// The one takedown ``Scenario/reviewingCutShort`` cuts short.
    private let cutTakedown = SeededOnce()

    // MARK: - Reading

    /// One source, so the scope is not read and `firstHalf` is never called. A
    /// `curated` launch's routes are ``SeededCuratedTrailSource``'s, behind the
    /// real ``MergedCommunityTransport``.
    @concurrent
    func listings(
        near _: CommunitySearchArea,
        limit: Int,
        excluding: Set<String>,
        scope _: CommunityNearbyScope,
        firstHalf _: @Sendable ([CommunityListing]) async -> Void
    ) async throws -> CommunityNearbyAnswer {
        // The area is not read, or where the simulator's map settled could
        // empty the list.
        CommunityNearbyAnswer(
            listings: try answer(
                Self.listings(servedBy: scenario).filter { !$0.isHidden(by: excluding) }
            )
        )
    }

    /// One source, so `firstHalf` is never called.
    @concurrent
    func listings(
        matching query: String,
        near area: CommunitySearchArea?,
        limit: Int,
        excluding: Set<String>,
        firstHalf _: @Sendable ([CommunityListing]) async -> Void
    ) async throws -> CommunityNearbyAnswer {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = Self.listings(servedBy: scenario).filter { listing in
            !listing.isHidden(by: excluding)
                && listing.title.localizedCaseInsensitiveContains(trimmed)
        }
        return CommunityNearbyAnswer(listings: try answer(matches))
    }

    @concurrent
    func outlines(for listings: [CommunityListing]) async throws -> [String: [RouteCoordinate]] {
        guard scenario != .failing else { throw CommunityFailure.unreachable }
        guard scenario.servesListings else { return [:] }
        // Through the real encoder and decoder, so that an outline that does
        // not survive them fails here too.
        var outlines: [String: [RouteCoordinate]] = [:]
        for listing in listings {
            guard let encoded = CommunityRouteOutline.encoded(Self.route(of: listing)) else {
                continue
            }
            outlines[listing.id] = CommunityRouteOutline.decodedRoute(encoded)
        }
        return outlines
    }

    @concurrent
    func detail(
        for listing: CommunityListing,
        downloadingInto directory: URL
    ) async throws -> CommunityHikeDetail {
        guard scenario.servesListings else { throw CommunityFailure.noLongerAvailable }
        // As the real transport does: a screen that has gone has deleted the
        // directory.
        try Task.checkCancellation()
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )

        let route = Self.route(of: listing)
        let photos = await Self.writePhotos(count: listing.photoCount, into: directory)
        return CommunityHikeDetail(
            listing: listing,
            route: route,
            trackDescription: Self.description(of: listing),
            // From the files that were written, so the pins and the photographs
            // pair.
            photoPins: photos.map { _ in
                CommunityPhotoPin(
                    // The date is `nil` only for a curated route.
                    capturedAt: listing.hikeDate ?? Self.hikeDate,
                    coordinate: route.first?.clCoordinate
                )
            },
            photoFileURLs: photos,
            photosOnRecord: photos.count
        )
    }

    // MARK: - Writing

    @concurrent
    func submit(_ draft: CommunitySubmissionDraft) async throws -> String {
        guard !draft.route.isEmpty else { throw CommunityFailure.nothingToShare }
        guard scenario != .failing else { throw CommunityFailure.notSignedIn }
        return "seeded-submission-\(draft.hikeID.uuidString)"
    }

    // MARK: - Reviewing

    @concurrent
    func reviewQueue() async throws -> CommunityReviewBatch {
        guard scenario != .failing else { throw CommunityFailure.unreachable }
        // A refusal, as the server gives. An empty queue that was allowed means
        // a reviewer, and would put *Take Down* on every published hike here
        // (``CommunityReviewQueue/isReviewer``).
        guard scenario.servesQueue else { throw CommunityFailure.notPermitted }
        return CommunityReviewBatch(
            hikes: Self.queuedSubmissions,
            photographs: Self.queuedPhotos
        )
    }

    @concurrent
    func detail(
        ofPending pending: CommunityPendingSubmission,
        downloadingInto directory: URL
    ) async throws -> CommunityHikeDetail {
        guard scenario != .failing else { throw CommunityFailure.unreachable }
        try Task.checkCancellation()
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )

        // The description is the hiker's own, because reviewing it is most of
        // the job, and the photographs are counted here, because a queue entry
        // does not know how many it has.
        let route = Self.route(of: pending.prospectiveListing)
        let photoCount = pending.title == Self.queuedPhotographedTitle
            ? Self.photographedCount
            : 0
        let photos = await Self.writePhotos(count: photoCount, into: directory)
        return CommunityHikeDetail(
            listing: pending.prospectiveListing,
            route: route,
            trackDescription: pending.trackDescription.isEmpty ? nil : pending.trackDescription,
            photoPins: photos.map { _ in
                CommunityPhotoPin(capturedAt: pending.hikeDate, coordinate: route.first?.clCoordinate)
            },
            photoFileURLs: photos,
            photosOnRecord: photos.count
        )
    }

    // `.unreachable` and not `.notPermitted`, which sends a reviewer to the
    // CloudKit Console over a lost signal.
    @concurrent
    func keepOnlyPhotos(
        _ kept: [CommunityKeptPhoto],
        of pending: CommunityPendingSubmission,
        staging: URL
    ) async throws {
        guard scenario != .failing else { throw CommunityFailure.unreachable }
        // There is no record to rewrite: what a test can see is the review
        // screen's own state.
    }

    @concurrent
    func publish(_ pending: CommunityPendingSubmission) async throws -> CommunityListing {
        guard scenario != .failing else { throw CommunityFailure.unreachable }
        // The one with photographs to upload is still on its way when a test
        // ends, so that its row can be seen waiting.
        if pending.title == Self.queuedPhotographedTitle { try await Task.sleep(for: .seconds(3600)) }
        return Self.publishedListing(of: pending.submissionID)
    }

    @concurrent
    func decline(_ pending: CommunityPendingSubmission) async throws {
        guard scenario != .failing else { throw CommunityFailure.unreachable }
    }

    @concurrent
    func takeDown(_ listing: CommunityListing) async throws -> CommunityTakedownOutcome {
        guard scenario != .failing else { throw CommunityFailure.unreachable }
        return .complete
    }

    // MARK: - Contributed photographs

    @concurrent
    func submitPhotos(_ draft: CommunityPhotoDraft) async throws -> String {
        guard !draft.photoFileURLs.isEmpty else { throw CommunityFailure.noPhotosToShare }
        guard scenario != .failing else { throw CommunityFailure.notSignedIn }
        return "seeded-photo-submission-\(draft.hikeID.uuidString)"
    }

    @concurrent
    func contribution(of photoSubmissionID: String) async throws -> String? {
        guard scenario != .failing else { throw CommunityFailure.unreachable }
        // Not published, so that the button can be seen waiting.
        guard scenario == .published else { return nil }
        return "seeded-contribution-\(photoSubmissionID)"
    }

    @concurrent
    func contributedPhotos(
        for listingID: String,
        excluding: Set<String>,
        downloadingInto directory: URL
    ) async throws -> [CommunityPhotoContribution] {
        guard scenario != .failing else { throw CommunityFailure.unreachable }
        // One published hike and one curated route carry them, and everything
        // else has none.
        let targets = [Self.contributedToListingID, Self.contributedToCuratedID]
        guard scenario.servesListings, targets.contains(listingID) else { return [] }
        guard !excluding.contains(Self.contributorAuthorID) else { return [] }
        try Task.checkCancellation()
        let set = directory.appending(
            path: "contributed-\(Self.contributionID)",
            directoryHint: .isDirectory
        )
        try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
        let photos = await Self.writePhotos(count: Self.contributedCount, into: set)
        return [Self.contribution(files: photos)]
    }

    @concurrent
    func photos(
        ofPending pending: CommunityPendingPhotos,
        downloadingInto directory: URL
    ) async throws -> CommunityPhotoContribution {
        guard scenario != .failing else { throw CommunityFailure.unreachable }
        try Task.checkCancellation()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let photos = await Self.writePhotos(count: Self.contributedCount, into: directory)
        return CommunityPhotoContribution(
            id: pending.id,
            photoSubmissionID: pending.photoSubmissionID,
            authorName: pending.authorName,
            authorID: pending.authorID,
            publishedAt: pending.noticedAt,
            photoPins: photos.map { _ in
                CommunityPhotoPin(capturedAt: pending.takenOn, coordinate: Self.photoCoordinate)
            },
            photoFileURLs: photos,
            photosOnRecord: photos.count
        )
    }

    @concurrent
    func keepOnlyPhotos(
        _ kept: [CommunityKeptPhoto],
        ofPending pending: CommunityPendingPhotos,
        staging: URL
    ) async throws {
        guard scenario != .failing else { throw CommunityFailure.unreachable }
        // There is no record to rewrite here either.
    }

    @concurrent
    func publishPhotos(
        _ pending: CommunityPendingPhotos
    ) async throws -> CommunityPhotoContribution {
        guard scenario != .failing else { throw CommunityFailure.unreachable }
        return CommunityPhotoContribution(
            id: "seeded-contribution-\(pending.photoSubmissionID)",
            photoSubmissionID: pending.photoSubmissionID,
            authorName: pending.authorName,
            authorID: pending.authorID,
            publishedAt: Self.publishedDate,
            photoPins: [],
            photoFileURLs: [],
            photosOnRecord: pending.photoCount
        )
    }

    @concurrent
    func declinePhotos(_ pending: CommunityPendingPhotos) async throws {
        guard scenario != .failing else { throw CommunityFailure.unreachable }
    }

    @concurrent
    func takeDownPhotos(_ contribution: CommunityPhotoAttribution) async throws -> CommunityTakedownOutcome {
        guard scenario != .failing else { throw CommunityFailure.unreachable }
        if scenario == .reviewingCutShort, cutTakedown.take() {
            return .unlisted(cleanupFailure: .unreachable)
        }
        return .complete
    }

    @concurrent
    func publication(of submissionID: String) async throws -> CommunityListing? {
        guard scenario != .failing else { throw CommunityFailure.unreachable }
        if scenario == .takenDown {
            return onlyYes.take() ? Self.publishedListing(of: submissionID) : nil
        }
        // Not published: a hike waiting for a reviewer looks the same as one
        // that was declined.
        guard scenario == .published else { return nil }
        // A listing of this submission's own and not one of the seeded rows, or
        // a withdrawal request would name another hike's record.
        return Self.publishedListing(of: submissionID)
    }

    /// The listing a reviewer would have created from `submissionID`. Its id is
    /// what matters: a withdrawal request names it.
    private static func publishedListing(of submissionID: String) -> CommunityListing {
        CommunityListing(
            id: "seeded-listing-\(submissionID)",
            submissionID: submissionID,
            title: "Published by a reviewer",
            authorName: "",
            authorID: "seeded-reviewer",
            hikeDate: Self.hikeDate,
            distanceMeters: 0,
            photoCount: 0,
            latitude: Self.startLatitude,
            longitude: Self.startLongitude,
            publishedAt: Self.publishedDate
        )
    }

    /// One read's worth of answer, or the failure the scenario promises.
    private func answer(_ listings: [CommunityListing]) throws -> [CommunityListing] {
        switch scenario {
        case .seeded, .published, .curated, .declined, .takenDown, .showcase, .commons: listings
        case .reviewing, .reviewingCutShort: listings
        case .empty, .curatedAlone: []
        // The merge draws the routes over this failure for as long as there are
        // any.
        case .failing, .curatedThenUnreachable: throw CommunityFailure.unreachable
        }
    }
}

// MARK: - The hikes

nonisolated extension SeededCommunityTransport {
    /// Anna, who published two of the three.
    static let blockableAuthorID = "seeded-author-anna"
    static let blockableAuthorName = "Anna"
    /// The one row that survives blocking Anna.
    static let otherAuthorID = "seeded-author-bern"

    /// Titles share no word with each other, or a typed search would match them
    /// all.
    static let ridgeTitle = "Thumsee Ridge Traverse"
    static let lakeTitle = "Lakeside Circuit"
    static let scrambleTitle = "Ostwand Scramble"

    static let seededListings: [CommunityListing] = [
        listing(
            id: "seeded-listing-ridge",
            title: ridgeTitle,
            authorID: blockableAuthorID,
            authorName: blockableAuthorName,
            photoCount: photographedCount,
            distanceMeters: ridgeDistanceMeters
        ),
        listing(
            id: "seeded-listing-lake",
            title: lakeTitle,
            authorID: otherAuthorID,
            authorName: "Bern",
            photoCount: 0,
            distanceMeters: lakeDistanceMeters
        ),
        listing(
            id: "seeded-listing-scramble",
            title: scrambleTitle,
            authorID: blockableAuthorID,
            authorName: blockableAuthorName,
            photoCount: 0,
            distanceMeters: scrambleDistanceMeters
        ),
    ]

    /// Titles for the queue, sharing no word with the published three, so that
    /// a row in the wrong list shows.
    static let queuedTitle = "Karwendel Hut Approach"
    static let queuedPhotographedTitle = "Steinerne Rinne"

    /// What a reviewer's queue holds under ``Scenario/reviewing``: one with a
    /// description and photographs, and one with neither.
    ///
    /// ``CommunityPendingSubmission/photoCount`` is zero on both, as the real
    /// transport returns it: the count comes with the photographs.
    static let queuedSubmissions: [CommunityPendingSubmission] = [
        queued(
            id: "seeded-notice-hut",
            title: queuedTitle,
            authorName: "Chris",
            trackDescription: "",
            distanceMeters: queuedDistanceMeters
        ),
        queued(
            id: "seeded-notice-rinne",
            title: queuedPhotographedTitle,
            authorName: blockableAuthorName,
            trackDescription: """
                A long approach on forest road, then the gully proper. \
                Wet rock after rain and the chains are old.
                """,
            distanceMeters: queuedPhotographedDistanceMeters
        ),
    ]

    private static let queuedDistanceMeters = 6700.0
    private static let queuedPhotographedDistanceMeters = 9300.0

    private static func queued(
        id: String,
        title: String,
        authorName: String,
        trackDescription: String,
        distanceMeters: Double
    ) -> CommunityPendingSubmission {
        CommunityPendingSubmission(
            id: id,
            submissionID: "\(id)-submission",
            title: title,
            authorName: authorName,
            // Opaque, as the id CloudKit stamps on an upload is.
            authorID: "seeded-author-\(id)",
            trackDescription: trackDescription,
            hikeDate: hikeDate,
            distanceMeters: distanceMeters,
            photoCount: 0,
            latitude: startLatitude,
            longitude: startLongitude,
            noticedAt: hikeDate
        )
    }

    /// The two trails other hikers have added photographs to: one with a
    /// record, the lake, and one without, the OpenStreetMap loop. Neither has
    /// any of its own.
    ///
    /// The ridge is left alone, because `CommunityUITests` pins its gallery's
    /// size. How a merged gallery is numbered is
    /// `CommunityContributedGalleryTests`'.
    static let contributedToListingID = "seeded-listing-lake"
    static let contributedToCuratedID = CommunityIdentity.curated(
        relationID: SeededCuratedTrailSource.loopRelationID
    )
    /// A third person, so that blocking a hike's author and blocking the
    /// contributor come to different things.
    static let contributorAuthorID = "seeded-author-cass"
    static let contributorName = "Cass"
    static let contributionID = "seeded-contribution-lake"
    /// Three, so that a set counted from the start and not from its place
    /// shows.
    static let contributedCount = 3

    /// Where a queued contribution's photographs stand: the trailhead.
    static let photoCoordinate = CLLocationCoordinate2D(
        latitude: startLatitude,
        longitude: startLongitude
    )

    /// Where the lake hike's contributed photographs stand: the lake's own
    /// start, which `SeededCommunitySpread.swift` moved off the trailhead. A
    /// pin left there would stand half a kilometer from its line.
    static let contributedPhotoCoordinate = CLLocationCoordinate2D(
        latitude: startLatitude + spreadLatitude(of: lakeTitle),
        longitude: startLongitude + spreadLongitude(of: lakeTitle)
    )

    /// The published set the lake hike carries, around the files drawn for this
    /// open.
    static func contribution(files: [URL]) -> CommunityPhotoContribution {
        CommunityPhotoContribution(
            id: contributionID,
            photoSubmissionID: "\(contributionID)-submission",
            authorName: contributorName,
            authorID: contributorAuthorID,
            publishedAt: publishedDate,
            photoPins: files.map { _ in
                CommunityPhotoPin(capturedAt: hikeDate, coordinate: contributedPhotoCoordinate)
            },
            photoFileURLs: files,
            photosOnRecord: files.count
        )
    }

    /// Contributed photographs in the queue under ``Scenario/reviewing``: one
    /// set for a published hike and one for an OpenStreetMap trail, which draw
    /// different subtitles and headers.
    static let queuedPhotos: [CommunityPendingPhotos] = [
        queuedPhotos(
            id: "seeded-photo-notice-lake",
            listingID: contributedToListingID,
            authorName: contributorName
        ),
        queuedPhotos(
            id: "seeded-photo-notice-osm",
            listingID: contributedToCuratedID,
            authorName: ""
        ),
    ]

    private static func queuedPhotos(
        id: String,
        listingID: String,
        authorName: String
    ) -> CommunityPendingPhotos {
        CommunityPendingPhotos(
            id: id,
            photoSubmissionID: "\(id)-submission",
            listingID: listingID,
            authorName: authorName,
            // Opaque, as the id CloudKit stamps on an upload is.
            authorID: "seeded-author-\(id)",
            takenOn: hikeDate,
            // Zero, as the real transport returns it.
            photoCount: 0,
            latitude: startLatitude,
            longitude: startLongitude,
            noticedAt: hikeDate
        )
    }

    /// Enough for a gallery, and few enough that a test need not wait on the
    /// encoding.
    static let photographedCount = 2

    /// Three different lengths, so that a row showing another hike's distance
    /// can be seen.
    private static let ridgeDistanceMeters = 8400.0
    private static let lakeDistanceMeters = 5200.0
    private static let scrambleDistanceMeters = 11_900.0

    private static func listing(
        id: String,
        title: String,
        authorID: String,
        authorName: String,
        photoCount: Int,
        distanceMeters: Double
    ) -> CommunityListing {
        CommunityListing(
            id: id,
            submissionID: "\(id)-submission",
            title: title,
            authorName: authorName,
            authorID: authorID,
            hikeDate: hikeDate,
            distanceMeters: distanceMeters,
            photoCount: photoCount,
            latitude: startLatitude + spreadLatitude(of: title),
            longitude: startLongitude + spreadLongitude(of: title),
            publishedAt: publishedDate
        )
    }

    /// Fixed, so that two runs of one scenario draw the same row.
    private static let hikeInterval: TimeInterval = 1_750_000_000
    private static let publishedInterval: TimeInterval = 1_750_100_000
    static let hikeDate = Date(timeIntervalSince1970: hikeInterval)
    static let publishedDate = Date(timeIntervalSince1970: publishedInterval)
    /// `UITestFixture.trailheadCoordinate`, spelled out because this target
    /// cannot import the UI test bundle.
    static let startLatitude = 47.718420
    static let startLongitude = 12.831774
}

// MARK: - What is behind one

nonisolated private extension SeededCommunityTransport {
    /// How far apart consecutive points are, in degrees of latitude: about 22
    /// m.
    static let stepLatitude = 0.0002
    static let stepLongitude = 0.00012
    static let pointCount = 24
    static let baseElevation = 535.0
    static let elevationStep = 4.0
    static let secondsPerPoint: TimeInterval = 20

    /// A route per listing, offset so that no two draw the same line, with the
    /// times and heights the stat tiles and the chart come from. The showcase's
    /// walks follow mapped lines (``showcaseRoute(of:)``).
    static func route(of listing: CommunityListing) -> [RouteCoordinate] {
        guard showcaseRoute(of: listing).isEmpty else { return showcaseRoute(of: listing) }
        let index = Double(spreadIndex(title: listing.title))
        let offset = index * listingSpreadLatitude
        let longitudeOffset = index.truncatingRemainder(dividingBy: 2) * listingSpreadLongitude
        // Hoisted out of the closure below, where the whole expression stopped
        // type-checking in reasonable time.
        let start: Date = listing.hikeDate ?? hikeDate
        return (0..<pointCount).map { step in
            let elapsed = Double(step)
            return RouteCoordinate(
                latitude: startLatitude + offset + elapsed * stepLatitude,
                longitude: startLongitude + longitudeOffset + elapsed * stepLongitude,
                elevation: baseElevation + elapsed * elevationStep,
                timestamp: start.addingTimeInterval(elapsed * secondsPerPoint)
            )
        }
    }

    static func description(of listing: CommunityListing) -> String {
        """
        \(listing.title): a seeded hike for automation. Steady climb out of the \
        valley, then a ridge with the lake on your left the whole way back.
        """
    }

    /// Real JPEGs, in the directory the preview owns and deletes. Smaller than
    /// ``SeededPhotoFixture``'s own twelve megapixels, because they are encoded
    /// every time a preview opens.
    static func writePhotos(count: Int, into directory: URL) async -> [URL] {
        var written: [URL] = []
        for index in 0..<count {
            guard let data = await SeededPhotoFixture.encodedImage(
                index: index,
                size: photoPixelSize
            ) else { continue }
            let url = directory.appendingPathComponent("seeded-photo-\(index).jpeg")
            guard (try? data.write(to: url)) != nil else { continue }
            written.append(url)
        }
        return written
    }

    /// A quarter of the fixture's own frame in each dimension.
    static let photoPixelWidth = 1008.0
    static let photoPixelHeight = 756.0
    static let photoPixelSize = CGSize(width: photoPixelWidth, height: photoPixelHeight)
}

#endif
