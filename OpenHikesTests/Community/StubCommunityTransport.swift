//
//  StubCommunityTransport.swift
//  OpenHikesTests
//
//  What the community suites talk to instead of CloudKit. The real transport
//  writes to a **public** database with no sandbox: a record a suite saved
//  there would reach every user of the app.
//
//  It records what it was handed as well as answering, because half of what
//  these suites assert is the request.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import Synchronization

/// A transport that answers from a script and remembers what it was asked.
/// Behind a `Mutex` and not an actor, because an actor would make every read
/// of ``recording`` in a test a point where the next request can overtake it.
final class StubCommunityTransport: CommunityReading, CommunityPublishing, @unchecked Sendable {
    struct Recording: Sendable {
        var submissions: [CommunitySubmissionDraft] = []
        /// The areas nearby searches asked about, in order.
        var nearbyRequests: [CommunitySearchArea] = []
        /// How many rows each nearby search asked for.
        var nearbyLimits: [Int] = []
        var titleQueries: [String] = []
        /// The area each title search carried, `nil` where the map had
        /// reported none.
        var titleAreas: [CommunitySearchArea?] = []
        var nearbyOverlap = Overlap()
        var titleOverlap = Overlap()
        var detailRequests: [String] = []
        /// The submissions publication checks asked about, by kind.
        var publicationChecks: [CommunityUploadKind: [String]] = [:]
        /// The submissions asked after by name.
        var submissionChecks: [String] = []
        /// The exclusion set each listing request carried.
        var exclusions: [Set<String>] = []
        /// The scope each nearby request carried. The rows are the same either
        /// way, so a wrong one shows only here.
        var nearbyScopes: [CommunityNearbyScope] = []
        /// The listings each outline request covered.
        var outlineRequests: [[String]] = []
        var queueRequests = 0
        /// The submissions previews were opened for.
        var pendingDetailRequests: [String] = []
        /// What was published, held whole: the values the reviewer saw are the
        /// ones that have to go.
        var published: [CommunityPendingSubmission] = []
        /// The route each of ``published`` was sent with.
        var reviewedRoutes: [[RouteCoordinate]] = []
        /// The submissions declined, by kind.
        var declined: [CommunityUploadKind: [String]] = [:]
        var takenDown: [Takedown] = []
        /// Each photo edit a reviewer made: the submission it was about and
        /// the photographs they kept.
        var photoEdits: [(kind: CommunityUploadKind, submissionID: String, kept: [CommunityKeptPhoto])] = []
        /// The contributions uploaded, held whole.
        var photoDrafts: [CommunityPhotoDraft] = []
        /// The listings contributed photographs were asked for, and the
        /// exclusion set each request carried.
        var contributionRequests: [(listingID: String, excluding: Set<String>)] = []
        var publishedPhotos: [CommunityPendingPhotos] = []
        /// The submissions a queue write was made for, by kind: the notice
        /// saved after an upload, and every repair.
        var queueAttempts: [CommunityUploadKind: [String]] = [:]
    }

    /// What one takedown was asked to delete.
    struct Takedown: Equatable, Sendable {
        var kind: CommunityUploadKind
        var publishedID: String
        var submissionID: String
    }

    /// What each call answers. Set before the call.
    var submissionResult: Result<String, CommunityFailure> = .success("submission-1")
    /// What each queue write answers, in order: `nil` is a notice that saved.
    /// The first entry is the notice after an upload, which throws
    /// ``CommunityQueueingFailure`` as the real transport does, and each later
    /// one a repair. Past the end of the script, or with none, every write
    /// saves.
    var queueingScript: [CommunityFailure?] = []
    var listingsResult: Result<[CommunityListing], CommunityFailure> = .success([])
    /// Every listing question throws `CancellationError`, as the real
    /// transport does for a search a newer one superseded.
    var listingsCancelled = false
    /// What the curated half reports, to a
    /// ``CommunityNearbyScope/withCuratedTrails`` question only. `nil`, the
    /// default, is a half whose trails arrived.
    var curatedNotice: CuratedTrailNotice?
    var detailResult: Result<CommunityHikeDetail, CommunityFailure>?
    /// What a publication check answers, by kind: the published record's name.
    /// A kind left out is not published yet.
    var publicationResults: [CommunityUploadKind: Result<String?, CommunityFailure>] = [:]
    /// Whether a submission is still there. An `any Error`, so that a suite can
    /// script a cancellation.
    var holdsSubmissionResult: Result<Bool, any Error> = .success(true)
    /// The listing of each of these submissions, and the submissions that are
    /// gone, for a hike with two copies. One named in neither answers as above.
    var listingsBySubmission: [String: String] = [:]
    var goneSubmissions: Set<String> = []
    /// The map's lines, by listing. None by default.
    var outlinesResult: Result<[String: [RouteCoordinate]], CommunityFailure> = .success([:])
    /// What the review queue answers. Empty by default.
    var pendingResult: Result<CommunityReviewBatch, CommunityFailure> = .success(
        CommunityReviewBatch()
    )
    /// A hike's contributed photographs. None by default.
    var contributedPhotosResult: Result<[CommunityPhotoContribution], CommunityFailure> =
        .success([])
    /// What a contributed set's own fetch answers, for the review screen.
    var pendingPhotosResult: Result<CommunityPhotoContribution, CommunityFailure>?
    /// The detail a pending preview loads, or ``detailResult`` when unset.
    var pendingDetailResult: Result<CommunityHikeDetail, CommunityFailure>?
    /// What publishing answers, of either kind.
    var publishResult: Result<Void, CommunityFailure> = .success(())
    var declineResult: Result<Void, CommunityFailure> = .success(())
    /// What editing a submission's photographs answers.
    var keepPhotosResult: Result<Void, CommunityFailure> = .success(())
    /// What a takedown answers, of either kind: how far it got.
    var takeDownResult: Result<CommunityTakedownOutcome, CommunityFailure> = .success(.complete)
    /// Holds a listing answer, so that two requests can overlap.
    var beforeListingsReturn: (@Sendable () async -> Void)?
    /// Holds a submission, and is handed the draft, whose staging directory
    /// exists only while the upload is in flight.
    var beforeSubmissionReturns: (@Sendable (CommunitySubmissionDraft) async -> Void)?
    /// The same for a contribution.
    var beforePhotoSubmissionReturns: (@Sendable (CommunityPhotoDraft) async -> Void)?
    /// A slower OpenStreetMap half: the scripted rows go up through
    /// `firstHalf` at once, and the answer waits on `gate` and adds `rows`.
    /// `nil`, the default, answers in one piece.
    var curatedHalf: (rows: [CommunityListing], gate: TestGate)?
    /// The lines a nearby answer brings with its rows, by listing. None by
    /// default.
    var broughtOutlines: [String: [RouteCoordinate]] = [:]
    /// What a title search hands up through `firstHalf` before its answer,
    /// which waits on `gate`. `nil`, the default, answers in one piece.
    var titleFirstHalf: (rows: [CommunityListing], gate: TestGate)?
    /// What a title search says of the routes' squares: `.incomplete` for one
    /// that missed a square, `nil` for one that read them all.
    var titleNotice: CuratedTrailNotice?
    /// Holds the outline answer, which lands after the rows it belongs to.
    var beforeOutlinesReturn: (@Sendable () async -> Void)?
    /// Holds the detail, so that a load can be cancelled past the real
    /// transport's last cancellation check, where it returns a detail and does
    /// not throw.
    var beforeDetailReturns: (@Sendable () async -> Void)?
    /// Holds a publication check, so that the upload can be sent again while it
    /// waits.
    var beforePublicationReturns: (@Sendable () async -> Void)?
    /// Holds the answer about a submission, so that the hike can change while
    /// it waits.
    var beforeHoldsSubmissionReturns: (@Sendable () async -> Void)?
    /// Holds the review queue.
    var beforeQueueReturns: (@Sendable () async -> Void)?
    /// Holds a publish, so that its review can be left while it is out.
    var beforePublishReturns: (@Sendable () async -> Void)?
    /// Holds a decline, of either kind.
    var beforeDeclineReturns: (@Sendable () async -> Void)?
    /// Holds a takedown, of either kind.
    var beforeTakeDownReturns: (@Sendable () async -> Void)?
    /// Holds a hike's contributed photographs, so that they land after a
    /// curated route's first Commons photographs and move those along the
    /// gallery.
    var beforeContributionsReturn: (@Sendable () async -> Void)?

    /// Internal for `StubCommunityTransport+Queueing.swift`.
    let state = Mutex(Recording())
    /// How far into ``queueingScript`` the next queue write is.
    let queueingCursor = Mutex(0)

    var recording: Recording { state.withLock { $0 } }

    @concurrent
    func submit(_ draft: CommunitySubmissionDraft) async throws -> String {
        state.withLock { $0.submissions.append(draft) }
        await beforeSubmissionReturns?(draft)
        let submissionID = try submissionResult.get()
        state.withLock { $0.queueAttempts[.route, default: []].append(submissionID) }
        if let failure = nextQueueingFailure() {
            throw CommunityQueueingFailure(submissionID: submissionID, failure: failure)
        }
        return submissionID
    }

    /// With ``curatedHalf`` set, a slow Overpass; otherwise the answer in one
    /// piece, with `firstHalf` never called.
    @concurrent
    func listings(
        near area: CommunitySearchArea,
        limit: Int,
        excluding: Set<String>,
        scope: CommunityNearbyScope,
        firstHalf: @Sendable (CommunityNearbyAnswer) async -> Void
    ) async throws -> CommunityNearbyAnswer {
        state.withLock { recording in
            recording.nearbyRequests.append(area)
            recording.nearbyLimits.append(limit)
            recording.exclusions.append(excluding)
            recording.nearbyScopes.append(scope)
            recording.nearbyOverlap.enter()
        }
        defer { state.withLock { $0.nearbyOverlap.leave() } }
        await beforeListingsReturn?()
        let published = CommunityNearbyAnswer(
            listings: try answer(excluding: excluding),
            outlines: broughtOutlines,
            // Only to a question that asked about OpenStreetMap, as
            // ``MergedCommunityTransport`` reports it.
            curatedNotice: scope == .withCuratedTrails ? curatedNotice : nil
        )
        guard scope == .withCuratedTrails, let curatedHalf else { return published }
        if !published.listings.isEmpty { await firstHalf(published) }
        await curatedHalf.gate.wait()
        try Task.checkCancellation()
        return CommunityNearbyAnswer(
            listings: published.listings + curatedHalf.rows,
            outlines: broughtOutlines,
            curatedNotice: published.curatedNotice
        )
    }

    /// Filtered by the exclusion set, as the real transport filters before it
    /// spends the limit.
    private func answer(excluding: Set<String>) throws -> [CommunityListing] {
        if listingsCancelled { throw CancellationError() }
        let listings = try listingsResult.get()
        guard !excluding.isEmpty else { return listings }
        return listings.filter { !$0.isHidden(by: excluding) }
    }

    /// Answers from ``outlinesResult``. A listing left out of it has no
    /// outline, as in a real answer.
    @concurrent
    func outlines(
        for listings: [CommunityListing]
    ) async throws -> [String: [RouteCoordinate]] {
        state.withLock { $0.outlineRequests.append(listings.map(\.id)) }
        await beforeOutlinesReturn?()
        return try outlinesResult.get()
    }

    @concurrent
    func detail(
        for listing: CommunityListing,
        downloadingInto directory: URL
    ) async throws -> CommunityHikeDetail {
        state.withLock { $0.detailRequests.append(listing.id) }
        await beforeDetailReturns?()
        guard let detailResult else { throw CommunityFailure.noLongerAvailable }
        return try detailResult.get()
    }

    // MARK: - Reviewing

    @concurrent
    func reviewQueue() async throws -> CommunityReviewBatch {
        state.withLock { $0.queueRequests += 1 }
        await beforeQueueReturns?()
        return try pendingResult.get()
    }

    @concurrent
    func detail(
        ofPending pending: CommunityPendingSubmission,
        downloadingInto directory: URL
    ) async throws -> CommunityHikeDetail {
        state.withLock { $0.pendingDetailRequests.append(pending.submissionID) }
        await beforeDetailReturns?()
        guard let result = pendingDetailResult ?? detailResult else {
            throw CommunityFailure.noLongerAvailable
        }
        return try result.get()
    }

    @concurrent
    func publish(_ pending: CommunityPendingSubmission, reviewed route: [RouteCoordinate]) async throws {
        state.withLock { $0.published.append(pending) }
        state.withLock { $0.reviewedRoutes.append(route) }
        await beforePublishReturns?()
        try publishResult.get()
    }

    // MARK: - Contributed photographs

    @concurrent
    func submitPhotos(_ draft: CommunityPhotoDraft) async throws -> String {
        state.withLock { $0.photoDrafts.append(draft) }
        await beforePhotoSubmissionReturns?(draft)
        let submissionID = try submissionResult.get()
        state.withLock { $0.queueAttempts[.photos, default: []].append(submissionID) }
        if let failure = nextQueueingFailure() {
            throw CommunityQueueingFailure(submissionID: submissionID, failure: failure)
        }
        return submissionID
    }

    @concurrent
    func contributedPhotos(
        for listingID: String,
        excluding: Set<String>,
        downloadingInto directory: URL
    ) async throws -> [CommunityPhotoContribution] {
        state.withLock { recording in
            recording.contributionRequests.append(
                (listingID: listingID, excluding: excluding)
            )
        }
        // Filtered, as the real transport does before any download.
        await beforeContributionsReturn?()
        let contributions = try contributedPhotosResult.get()
        guard !excluding.isEmpty else { return contributions }
        return contributions.filter { !excluding.contains($0.authorID) }
    }

    @concurrent
    func photos(
        ofPending pending: CommunityPendingPhotos,
        downloadingInto directory: URL
    ) async throws -> CommunityPhotoContribution {
        state.withLock { $0.pendingDetailRequests.append(pending.photoSubmissionID) }
        await beforeDetailReturns?()
        guard let pendingPhotosResult else { throw CommunityFailure.noLongerAvailable }
        return try pendingPhotosResult.get()
    }

    @concurrent
    func publishPhotos(_ pending: CommunityPendingPhotos) async throws {
        state.withLock { $0.publishedPhotos.append(pending) }
        await beforePublishReturns?()
        try publishResult.get()
    }
}

extension CommunityPendingSubmission {
    /// Fixed moments, so that two of these compare equal.
    private enum StubDate {
        static let walkedInterval: TimeInterval = 1_750_000_000
        static let noticedInterval: TimeInterval = 1_750_050_000
        static let walked = Date(timeIntervalSince1970: walkedInterval)
        static let noticed = Date(timeIntervalSince1970: noticedInterval)
    }

    /// A queue entry with everything filled in but
    /// ``CommunityPendingSubmission/photoCount``, which is zero from the real
    /// transport too: the count comes with the photographs. A suite that
    /// asserts on a published count sets it from a loaded detail.
    static func stub(
        id: String = "notice-1",
        submissionID: String = "submission-1",
        title: String = "Pilis Ridge",
        authorName: String = "Anna",
        authorID: String = "author-1",
        trackDescription: String = "",
        distanceMeters: Double = 8000,
        photoCount: Int = 0,
        latitude: Double = 47.63,
        longitude: Double = 12.86
    ) -> Self {
        Self(
            id: id,
            submissionID: submissionID,
            title: title,
            authorName: authorName,
            authorID: authorID,
            trackDescription: trackDescription,
            hikeDate: StubDate.walked,
            distanceMeters: distanceMeters,
            photoCount: photoCount,
            latitude: latitude,
            longitude: longitude,
            noticedAt: StubDate.noticed
        )
    }
}

extension CommunityPendingPhotos {
    /// Fixed moments, so that two of these compare equal.
    private enum StubDate {
        static let takenInterval: TimeInterval = 1_750_000_000
        static let noticedInterval: TimeInterval = 1_750_050_000
        static let taken = Date(timeIntervalSince1970: takenInterval)
        static let noticed = Date(timeIntervalSince1970: noticedInterval)
    }

    /// A queued set of contributed photographs. Its
    /// ``CommunityPendingPhotos/photoCount`` is zero for the reason a queued
    /// hike's is.
    static func stub(
        id: String = "photo-notice-1",
        listingID: String = "listing-1",
        latitude: Double = 47.63,
        longitude: Double = 12.86
    ) -> Self {
        Self(
            id: id,
            photoSubmissionID: "photo-submission-1",
            listingID: listingID,
            authorName: "Aino",
            authorID: "author-1",
            takenOn: StubDate.taken,
            photoCount: 0,
            latitude: latitude,
            longitude: longitude,
            noticedAt: StubDate.noticed
        )
    }
}

extension CommunityListing {
    /// Fixed moments, so that two of these compare equal.
    private enum StubDate {
        static let walkedInterval: TimeInterval = 1_750_000_000
        static let publishedInterval: TimeInterval = 1_750_100_000
        static let walked = Date(timeIntervalSince1970: walkedInterval)
        static let published = Date(timeIntervalSince1970: publishedInterval)
    }

    /// A listing with everything filled in.
    static func stub(
        id: String = "listing-1",
        submissionID: String = "submission-1",
        title: String = "Pilis Ridge",
        authorName: String = "Anna",
        authorID: String = "author-1",
        distanceMeters: Double = 8000,
        photoCount: Int = 2,
        latitude: Double = 47.63,
        longitude: Double = 12.86
    ) -> Self {
        Self(
            id: id,
            submissionID: submissionID,
            title: title,
            authorName: authorName,
            authorID: authorID,
            hikeDate: StubDate.walked,
            distanceMeters: distanceMeters,
            photoCount: photoCount,
            latitude: latitude,
            longitude: longitude,
            publishedAt: StubDate.published
        )
    }

    /// The same, for a route out of OpenStreetMap.
    static func curatedStub(id: String) -> Self {
        var listing = stub(id: id)
        listing.origin = .openStreetMap(relationID: 1, facts: CuratedTrailFacts())
        return listing
    }
}

/// A block list with defaults of its own. In `.standard` a block would outlive
/// the suite and hide hikes from every later one.
extension CommunityBlockList {
    static func scratch() -> CommunityBlockList {
        CommunityBlockList(defaults: Scratch.defaults())
    }
}

/// Stands in for `MKReverseGeocodingRequest`, which reaches the network and
/// answers by where the machine is.
@MainActor
final class StubAreaNames: CommunityAreaNaming {
    /// `nil`, as with no network or no result, is an area with no name and not
    /// an error.
    var answer: String?
    /// Holds the name, which lands after the rows it heads.
    var beforeNameReturns: (@Sendable () async -> Void)?
    /// The areas asked about, in order.
    private(set) var asked: [CommunitySearchArea] = []

    init(answer: String? = nil) {
        self.answer = answer
    }

    func name(for area: CommunitySearchArea) async -> String? {
        await Task.yield()
        asked.append(area)
        await beforeNameReturns?()
        return answer
    }
}

// MARK: - Writing a queue down

extension CommunityReviewBatch {
    /// A queue of hikes and no contributions.
    static func hikes(_ hikes: [CommunityPendingSubmission]) -> Self {
        Self(hikes: hikes)
    }
}

// An extension rather than more of the class, which is at its length limit.
extension StubCommunityTransport {
    /// How many searches of one kind were out at once. A count of requests
    /// cannot say it: a second one can start before the first has returned and
    /// still be counted after it.
    struct Overlap: Sendable {
        private var out = 0
        private(set) var most = 0

        mutating func enter() {
            out += 1
            most = max(most, out)
        }

        mutating func leave() { out -= 1 }
    }

    /// The scripted rows with ``titleNotice`` beside them, after handing up
    /// ``titleFirstHalf`` when a suite has armed it.
    @concurrent
    func listings(
        matching query: String,
        near area: CommunitySearchArea?,
        limit: Int,
        excluding: Set<String>,
        firstHalf: @Sendable ([CommunityListing]) async -> Void
    ) async throws -> CommunityNearbyAnswer {
        state.withLock { recording in
            recording.titleQueries.append(query)
            recording.titleAreas.append(area)
            recording.exclusions.append(excluding)
            recording.titleOverlap.enter()
        }
        defer { state.withLock { $0.titleOverlap.leave() } }
        await beforeListingsReturn?()
        let rows = try answer(excluding: excluding)
        if let titleFirstHalf {
            await firstHalf(titleFirstHalf.rows)
            await titleFirstHalf.gate.wait()
            try Task.checkCancellation()
        }
        return CommunityNearbyAnswer(listings: rows, curatedNotice: titleNotice)
    }
}

// MARK: - Asking without listening on the way

/// The community's questions for a suite that wants the whole answer and
/// nothing before it.
nonisolated extension CommunityReading {
    @concurrent
    func listings(
        near area: CommunitySearchArea,
        limit: Int,
        excluding: Set<String>,
        scope: CommunityNearbyScope
    ) async throws -> CommunityNearbyAnswer {
        try await listings(
            near: area,
            limit: limit,
            excluding: excluding,
            scope: scope,
            firstHalf: { _ in /* not watched */ }
        )
    }

    @concurrent
    func listings(
        matching query: String,
        near area: CommunitySearchArea?,
        limit: Int,
        excluding: Set<String>
    ) async throws -> [CommunityListing] {
        try await listings(
            matching: query,
            near: area,
            limit: limit,
            excluding: excluding,
            firstHalf: { _ in /* not watched */ }
        ).listings
    }

    @concurrent
    func commonsPhotos(
        for listing: CommunityListing,
        along route: [RouteCoordinate],
        downloadingInto directory: URL
    ) async throws -> [CommonsPhoto] {
        try await commonsPhotos(for: listing, along: route, downloadingInto: directory) { _ in /* not watched */ }
    }
}

nonisolated extension CommonsPhotoSourcing {
    @concurrent
    func photos(along route: [RouteCoordinate], downloadingInto directory: URL) async throws -> [CommonsPhoto] {
        try await photos(along: route, downloadingInto: directory) { _ in /* not watched */ }
    }
}
