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
final class StubCommunityTransport: CommunityTransporting, @unchecked Sendable {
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
        /// The submission ids publication checks asked about.
        var publicationChecks: [String] = []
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
        var declined: [CommunityPendingSubmission] = []
        var takenDown: [String] = []
        /// Each photo edit a reviewer made: the submission it was about and
        /// the photographs they kept.
        var photoEdits: [(submissionID: String, kept: [CommunityKeptPhoto])] = []
        /// The contributions uploaded, held whole.
        var photoDrafts: [CommunityPhotoDraft] = []
        /// The photo submissions publication checks asked about.
        var contributionChecks: [String] = []
        /// The listings contributed photographs were asked for, and the
        /// exclusion set each request carried.
        var contributionRequests: [(listingID: String, excluding: Set<String>)] = []
        var publishedPhotos: [CommunityPendingPhotos] = []
        var declinedPhotos: [CommunityPendingPhotos] = []
        var takenDownPhotos: [CommunityPhotoAttribution] = []
        /// Each photo edit a reviewer made to a *contribution*.
        var contributionPhotoEdits: [(submissionID: String, kept: [CommunityKeptPhoto])] = []
        /// The submissions a queue write was made for: the notice
        /// ``submit(_:)`` saves after an upload, and every repair.
        var queueAttempts: [String] = []
        /// The same, for a contributed set of photographs.
        var photoQueueAttempts: [String] = []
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
    /// ``CommunityNearbyScope/withCuratedTrails`` question only. One trail by
    /// default, because a count of zero captions the pill.
    var curatedOutcome: CuratedTrailOutcome = .trails(1)
    var detailResult: Result<CommunityHikeDetail, CommunityFailure>?
    /// What a publication check answers. `nil`, the default, is not published
    /// yet.
    var publicationResult: Result<CommunityListing?, CommunityFailure> = .success(nil)
    /// Whether a submission is still there. An `any Error`, so that a suite can
    /// script a cancellation.
    var holdsSubmissionResult: Result<Bool, any Error> = .success(true)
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
    /// The record a photo submission was published as. `nil`, the default, is
    /// not published yet.
    var contributionResult: Result<String?, CommunityFailure> = .success(nil)
    var publishPhotosResult: Result<CommunityPhotoContribution, CommunityFailure>?
    /// The detail a pending preview loads, or ``detailResult`` when unset.
    var pendingDetailResult: Result<CommunityHikeDetail, CommunityFailure>?
    /// What publishing answers. Unset, a listing built from what was handed
    /// in.
    var publishResult: Result<CommunityListing, CommunityFailure>?
    var declineResult: Result<Void, CommunityFailure> = .success(())
    /// What editing a submission's photographs answers.
    var keepPhotosResult: Result<Void, CommunityFailure> = .success(())
    /// What taking a hike down answers: how far it got.
    var takeDownResult: Result<CommunityTakedownOutcome, CommunityFailure> = .success(.complete)
    /// The same for a contribution's photographs, so that a suite can fail one
    /// alone.
    var takeDownPhotosResult: Result<CommunityTakedownOutcome, CommunityFailure> = .success(.complete)
    /// Holds a listing answer, so that two requests can overlap.
    var beforeListingsReturn: (@Sendable () async -> Void)?
    /// Holds a submission, and is handed the draft, whose staging directory
    /// exists only while the upload is in flight.
    var beforeSubmissionReturns: (@Sendable (CommunitySubmissionDraft) async -> Void)?
    /// The same for a contribution.
    var beforePhotoSubmissionReturns: (@Sendable (CommunityPhotoDraft) async -> Void)?
    /// Holds the check on a contribution, so that a second set can be sent
    /// while it waits.
    var beforeContributionReturns: (@Sendable () async -> Void)?
    /// A slower OpenStreetMap half: the scripted rows go up through
    /// `firstHalf` at once, and the answer waits on `gate` and adds `rows`.
    /// `nil`, the default, answers in one piece.
    var curatedHalf: (rows: [CommunityListing], gate: AsyncGate)?
    /// What a title search hands up through `firstHalf` before its answer,
    /// which waits on `gate`. `nil`, the default, answers in one piece.
    var titleFirstHalf: (rows: [CommunityListing], gate: AsyncGate)?
    /// What a title search says of the routes' squares: `.partial` for one
    /// that missed a square. `.notAsked`, the default, is a transport with one
    /// source.
    var titleOutcome: CuratedTrailOutcome = .notAsked
    /// Holds the outline answer, which lands after the rows it belongs to.
    var beforeOutlinesReturn: (@Sendable () async -> Void)?
    /// Holds the detail, so that a load can be cancelled past the real
    /// transport's last cancellation check, where it returns a detail and does
    /// not throw.
    var beforeDetailReturns: (@Sendable () async -> Void)?
    /// Holds a publication check, so that the hike can be shared again while
    /// it waits.
    var beforePublicationReturns: (@Sendable () async -> Void)?
    /// Holds the answer about a submission, so that the hike can change while
    /// it waits.
    var beforeHoldsSubmissionReturns: (@Sendable () async -> Void)?
    /// Holds the review queue.
    var beforeQueueReturns: (@Sendable () async -> Void)?
    /// Holds a publish, so that its review can be left while it is out.
    var beforePublishReturns: (@Sendable () async -> Void)?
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
        state.withLock { $0.queueAttempts.append(submissionID) }
        if let failure = nextQueueingFailure() {
            throw CommunityQueueingFailure(submissionID: submissionID, failure: failure)
        }
        return submissionID
    }

    @concurrent
    func publication(of submissionID: String) async throws -> CommunityListing? {
        state.withLock { $0.publicationChecks.append(submissionID) }
        await beforePublicationReturns?()
        return try publicationResult.get()
    }

    /// With ``curatedHalf`` set, a slow Overpass; otherwise the answer in one
    /// piece, with `firstHalf` never called.
    @concurrent
    func listings(
        near area: CommunitySearchArea,
        limit: Int,
        excluding: Set<String>,
        scope: CommunityNearbyScope,
        firstHalf: @Sendable ([CommunityListing]) async -> Void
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
            // Only to a question that asked about OpenStreetMap, as
            // ``MergedCommunityTransport`` reports it.
            curated: scope == .withCuratedTrails ? curatedOutcome : .notAsked
        )
        guard scope == .withCuratedTrails, let curatedHalf else { return published }
        if !published.listings.isEmpty { await firstHalf(published.listings) }
        await curatedHalf.gate.wait()
        try Task.checkCancellation()
        return CommunityNearbyAnswer(
            listings: published.listings + curatedHalf.rows,
            curated: published.curated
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
    func keepOnlyPhotos(
        _ kept: [CommunityKeptPhoto],
        of pending: CommunityPendingSubmission,
        staging: URL
    ) async throws {
        state.withLock { $0.photoEdits.append((pending.submissionID, kept)) }
        try keepPhotosResult.get()
    }

    @concurrent
    func publish(_ pending: CommunityPendingSubmission) async throws -> CommunityListing {
        state.withLock { $0.published.append(pending) }
        await beforePublishReturns?()
        if let publishResult { return try publishResult.get() }
        // Built from what went in, as the real transport reads its answer off
        // the record it wrote.
        return CommunityListing(
            id: "listing-for-\(pending.submissionID)",
            submissionID: pending.submissionID,
            title: pending.title,
            authorName: pending.authorName,
            authorID: pending.authorID,
            hikeDate: pending.hikeDate,
            distanceMeters: pending.distanceMeters,
            photoCount: pending.photoCount,
            latitude: pending.latitude,
            longitude: pending.longitude,
            publishedAt: pending.noticedAt
        )
    }

    @concurrent
    func decline(_ pending: CommunityPendingSubmission) async throws {
        state.withLock { $0.declined.append(pending) }
        try declineResult.get()
    }

    @concurrent
    func takeDown(_ listing: CommunityListing) async throws -> CommunityTakedownOutcome {
        state.withLock { $0.takenDown.append(listing.id) }
        await beforeTakeDownReturns?()
        return try takeDownResult.get()
    }

    // MARK: - Contributed photographs

    @concurrent
    func submitPhotos(_ draft: CommunityPhotoDraft) async throws -> String {
        state.withLock { $0.photoDrafts.append(draft) }
        await beforePhotoSubmissionReturns?(draft)
        let submissionID = try submissionResult.get()
        state.withLock { $0.photoQueueAttempts.append(submissionID) }
        if let failure = nextQueueingFailure() {
            throw CommunityQueueingFailure(submissionID: submissionID, failure: failure)
        }
        return submissionID
    }

    @concurrent
    func contribution(of photoSubmissionID: String) async throws -> String? {
        state.withLock { $0.contributionChecks.append(photoSubmissionID) }
        await beforeContributionReturns?()
        return try contributionResult.get()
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
    func keepOnlyPhotos(
        _ kept: [CommunityKeptPhoto],
        ofPending pending: CommunityPendingPhotos,
        staging: URL
    ) async throws {
        state.withLock { recording in
            recording.contributionPhotoEdits.append((pending.photoSubmissionID, kept))
        }
        try keepPhotosResult.get()
    }

    @concurrent
    func publishPhotos(
        _ pending: CommunityPendingPhotos
    ) async throws -> CommunityPhotoContribution {
        state.withLock { $0.publishedPhotos.append(pending) }
        await beforePublishReturns?()
        if let publishPhotosResult { return try publishPhotosResult.get() }
        return CommunityPhotoContribution(
            id: "contribution-for-\(pending.photoSubmissionID)",
            photoSubmissionID: pending.photoSubmissionID,
            authorName: pending.authorName,
            authorID: pending.authorID,
            publishedAt: pending.noticedAt,
            photoPins: [],
            photoFileURLs: [],
            photosOnRecord: pending.photoCount
        )
    }

    @concurrent
    func declinePhotos(_ pending: CommunityPendingPhotos) async throws {
        state.withLock { $0.declinedPhotos.append(pending) }
        try declineResult.get()
    }

    @concurrent
    func takeDownPhotos(_ contribution: CommunityPhotoAttribution) async throws -> CommunityTakedownOutcome {
        state.withLock { $0.takenDownPhotos.append(contribution) }
        await beforeTakeDownReturns?()
        return try takeDownPhotosResult.get()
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

    /// The scripted rows with ``titleOutcome`` beside them, after handing up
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
        return CommunityNearbyAnswer(listings: rows, curated: titleOutcome)
    }
}

// MARK: - Asking without listening on the way

/// The community's questions for a suite that wants the whole answer and
/// nothing before it.
nonisolated extension CommunityTransporting {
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
