//
//  CloudKitCommunityTransport.swift
//  OpenHikes
//
//  Where the app talks to the public database, as raw `CKRecord`s: SwiftData
//  mirrors only the private one, and nothing here touches its store.
//
//  The container is built inside each call and not held. The first
//  `CKContainer(identifier:)` in a process loads CloudKit and shakes hands with
//  its daemon synchronously, seconds on a fresh install, so it has to happen
//  off the main thread, where every method runs. CloudKit hands back the same
//  instance after that.
//

import CloudKit
import CoreLocation
import Foundation
import OpenHikesData
import os

nonisolated struct CloudKitCommunityTransport: CommunityTransporting {
    static let logger = Logger(subsystem: "OpenHikes", category: "Community")

    /// The container the mirrored store uses too. Its public database is
    /// another database, not another container.
    let containerIdentifier: String

    /// What an upload's two saves go through. A suite names a scripted one
    /// through the initializer in `CloudKitCommunityTransport+Queueing.swift`.
    let writer: any CommunityRecordWriting

    init(containerIdentifier: String = CloudSyncCoordinator.containerIdentifier) {
        self.containerIdentifier = containerIdentifier
        writer = CloudKitRecordWriter(containerIdentifier: containerIdentifier)
    }

    var database: CKDatabase {
        CKContainer(identifier: containerIdentifier).publicCloudDatabase
    }

    // MARK: - Submitting

    /// Uploads a hike and queues it for review, in that order, as two saves
    /// (see `CommunityQueueing.swift`).
    @concurrent
    func submit(_ draft: CommunitySubmissionDraft) async throws -> String {
        guard !draft.route.isEmpty else { throw CommunityFailure.nothingToShare }
        try await requireAccount()

        let record = CKRecord(recordType: CommunitySchema.submissionType)
        record[CommunitySchema.Submission.title] = draft.title
        record[CommunitySchema.Submission.authorName] = draft.authorName
        record[CommunitySchema.Submission.trackDescription] = draft.trackDescription
        record[CommunitySchema.Submission.hikeDate] = draft.hikeDate
        record[CommunitySchema.Submission.distanceMeters] = draft.distanceMeters
        if let start = draft.startCoordinate {
            record[CommunitySchema.Submission.startLocation] = CLLocation(
                latitude: start.latitude,
                longitude: start.longitude
            )
        }

        // A `CKAsset` is a file, so the JSON goes beside the photographs in the
        // directory the caller deletes however the attempt ends.
        let assets: StagedAssets
        do {
            assets = try Self.stage(draft)
        } catch {
            throw Self.thrown(from: error, while: "staging a hike")
        }
        record[CommunitySchema.Submission.route] = CKAsset(fileURL: assets.route)
        // Derived here and not a field on the draft, whose fields the share
        // form's disclosure is held to: it is the route the hiker was told
        // about, thinned, without its heights and times.
        record[CommunitySchema.Submission.routeOutline] = CommunityRouteOutline.encoded(draft.route)

        if let photoPins = assets.photoPins {
            record[CommunitySchema.Submission.photoPins] = CKAsset(fileURL: photoPins)
            record[CommunitySchema.Submission.photos] = draft.photoFileURLs.map(CKAsset.init(fileURL:))
        }

        let submissionID: String
        do {
            let saved = try await writer.save(record)
            submissionID = saved.recordID.recordName
        } catch {
            if RequestCancellation.covers(error) { throw CancellationError() }
            throw Self.hikerWriteFailure(from: error, while: "submitting a hike")
        }

        // Thrown with the submission's name, or a retry uploads everything
        // again (``queueUploaded(_:through:)``).
        try await queueUploaded(submissionID, through: queueForReview)
        return submissionID
    }

    // MARK: - Browsing

    /// One source, so the scope and the visible rectangle are not read and
    /// `firstHalf` is never called. This asks about the area's circle.
    @concurrent
    func listings(
        near area: CommunitySearchArea,
        limit: Int,
        excluding: Set<String>,
        scope _: CommunityNearbyScope,
        firstHalf _: @Sendable ([CommunityListing]) async -> Void
    ) async throws -> CommunityNearbyAnswer {
        let origin = CLLocation(latitude: area.latitude, longitude: area.longitude)
        // CloudKit's one distance operator, in meters. The server resolves it
        // to about ten kilometers, which is why
        // ``CommunityQueryPolicy/minimumRadiusMeters`` is no smaller. It leans
        // on ``CommunitySchema/Listing/location`` being QUERYABLE and SORTABLE.
        let predicate = NSPredicate(
            format: "distanceToLocation:fromLocation:(%K, %@) < %f",
            CommunitySchema.Listing.location,
            origin,
            area.radiusMeters
        )
        let query = CKQuery(recordType: CommunitySchema.listingType, predicate: predicate)
        query.sortDescriptors = [
            CKLocationSortDescriptor(
                key: CommunitySchema.Listing.location,
                relativeLocation: origin
            ),
        ]
        return CommunityNearbyAnswer(
            listings: try await run(
                query,
                limit: limit,
                excluding: excluding,
                reason: "a nearby search"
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
        guard !trimmed.isEmpty else { return CommunityNearbyAnswer(listings: []) }
        // Full text and not `BEGINSWITH`, which is anchored and case-sensitive:
        // "ridge" would miss "Pilis Ridge". It leans on
        // ``CommunitySchema/Listing/title`` being SEARCHABLE.
        let predicate = NSPredicate(format: "self contains %@", trimmed)
        let ckQuery = CKQuery(recordType: CommunitySchema.listingType, predicate: predicate)
        ckQuery.sortDescriptors = [
            NSSortDescriptor(key: CommunitySchema.Listing.publishedAt, ascending: false),
        ]
        return CommunityNearbyAnswer(
            listings: try await run(
                ckQuery,
                limit: limit,
                excluding: excluding,
                reason: "a title search"
            )
        )
    }

    /// Whether a submission of this hiker's has been published yet. No
    /// exclusion set: a hiker who has blocked themselves still wants to know.
    ///
    /// CloudKit matches a reference field only against a reference. It leans on
    /// ``CommunitySchema/Listing/submission`` being QUERYABLE.
    @concurrent
    func publication(of submissionID: String) async throws -> CommunityListing? {
        let reference = CKRecord.Reference(
            recordID: CKRecord.ID(recordName: submissionID),
            action: .none
        )
        let predicate = NSPredicate(
            format: "%K == %@",
            CommunitySchema.Listing.submission,
            reference
        )
        let query = CKQuery(recordType: CommunitySchema.listingType, predicate: predicate)
        do {
            let (matches, _) = try await database.records(
                matching: query,
                resultsLimit: 1
            )
            guard let record = try matches.first?.1.get() else { return nil }
            return CommunityListing(record: record)
        } catch {
            throw Self.thrown(from: error, while: "checking whether a hike is published")
        }
    }

    /// Runs a browse query through
    /// ``collect(_:limit:excluding:in:reason:decoding:)``, which has the cursor
    /// and so applies the exclusions.
    private func run(
        _ query: CKQuery,
        limit: Int,
        excluding: Set<String>,
        reason: String
    ) async throws -> [CommunityListing] {
        do {
            return try await Self.collect(
                query,
                limit: limit,
                excluding: excluding,
                in: CloudKitReviewDatabase(containerIdentifier: containerIdentifier),
                reason: reason,
                decoding: CommunityListing.init(record:)
            )
        } catch {
            throw Self.thrown(from: error, while: reason)
        }
    }

    // MARK: - Opening

    @concurrent
    func detail(
        for listing: CommunityListing,
        downloadingInto directory: URL
    ) async throws -> CommunityHikeDetail {
        try await contents(of: listing, downloadingInto: directory)
    }

    /// What opening a listing and opening a submission under review
    /// (``detail(ofPending:downloadingInto:)``) both do.
    @concurrent
    func contents(
        of listing: CommunityListing,
        downloadingInto directory: URL
    ) async throws -> CommunityHikeDetail {
        let record: CKRecord
        do {
            // By record name and never a query: an upload has no index, so that
            // nobody can list them (``CommunitySchema``). A listing with no
            // submission is a curated route, which ``MergedCommunityTransport``
            // never sends here.
            guard let submissionID = listing.submissionID else {
                throw CommunityFailure.noLongerAvailable
            }
            record = try await database.record(
                for: CKRecord.ID(recordName: submissionID)
            )
        } catch {
            throw Self.thrown(from: error, while: "opening a community hike")
        }

        // The caller deletes `directory` when its screen goes, and cancelling
        // is how it says so. Writing after that would make the directory again
        // and leave a stranger's photographs in it for good.
        try Task.checkCancellation()

        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )

        // A stranger's geometry enters the app here. ``CommunityRoutePayload``
        // checks and bounds it before it is drawn, measured or saved.
        guard let routeAsset = record[CommunitySchema.Submission.route] as? CKAsset,
              let routeURL = routeAsset.fileURL
        else { throw CommunityFailure.noLongerAvailable }
        let contents = CommunityRoutePayload.contents(atAssetURL: routeURL)
        let route = contents.route
        // Empty is every way the file can fail to be a route worth opening.
        guard !route.isEmpty else { throw CommunityFailure.noLongerAvailable }

        let pins = Self.decodePins(in: record)
        let assets = record[CommunitySchema.Submission.photos] as? [CKAsset] ?? []
        // Again before the photographs: a copy started after the screen has
        // gone is a file nobody will collect.
        try Task.checkCancellation()
        let downloaded = Self.copyPhotos(assets, into: directory)
        if downloaded.count != assets.count {
            Self.logger.error(
                """
                Shared hike \(listing.id, privacy: .private) kept \
                \(downloaded.count) of \(assets.count) photos.
                """
            )
        }
        if pins.count != assets.count {
            Self.logger.error(
                """
                Shared hike \(listing.id, privacy: .private) has \
                \(pins.count) pins for \(assets.count) photos; dropping the pins.
                """
            )
        }

        return CommunityHikeDetail(
            listing: listing,
            route: route,
            places: contents.places,
            // Any client with an Apple Account can write a submission, and this
            // text is drawn and saved, so it is bounded.
            trackDescription: BoundedText.bounded(
                record[CommunitySchema.Submission.trackDescription] as? String,
                to: .notes
            ),
            photoPins: Self.pins(
                pins,
                for: downloaded,
                of: assets.count,
                takenOn: listing.hikeDate ?? .distantPast
            ),
            photoFileURLs: downloaded.map(\.url),
            // The record's count and not the survivors'
            // (``CommunityHikeDetail/photosOnRecord``).
            photosOnRecord: assets.count
        )
    }

    /// The pins belonging to the photographs that arrived.
    ///
    /// Pins and assets describe each other by index, so a photograph that would
    /// not download costs its own pin and no other. When the two lists disagree
    /// in length, as after an edit of one by hand, the index means nothing and
    /// every pin is dropped: nothing later could notice a photograph at
    /// another's coordinate.
    static func pins(
        _ pins: [CommunityPhotoPin],
        for downloaded: [(index: Int, url: URL)],
        of assetCount: Int,
        takenOn hikeDate: Date
    ) -> [CommunityPhotoPin] {
        guard pins.count == assetCount else {
            return downloaded.map { _ in
                CommunityPhotoPin(capturedAt: hikeDate, coordinate: nil)
            }
        }
        return downloaded.map { pins[$0.index] }
    }

    /// The pins a submission carries, or none. A submission from before
    /// photographs carried pins has no asset, which is not an error.
    ///
    /// - Parameter field: ``CommunitySchema/PhotoSubmission/photoPins`` holds
    ///   the same payload on the other record type.
    static func decodePins(
        in record: CKRecord,
        field: String = CommunitySchema.Submission.photoPins
    ) -> [CommunityPhotoPin] {
        guard let asset = record[field] as? CKAsset,
              let url = asset.fileURL,
              let data = try? Data(contentsOf: url),
              let pins = try? JSONDecoder().decode([CommunityPhotoPin].self, from: data)
        else { return [] }
        return pins
    }

    /// Copies the downloaded assets into `directory`, because CloudKit may
    /// delete the file behind an asset's URL whenever it likes.
    ///
    /// Each file keeps the index of the asset it came from, which is what pairs
    /// it with its pin when one before it would not copy.
    static func copyPhotos(
        _ assets: [CKAsset],
        into directory: URL
    ) -> [(index: Int, url: URL)] {
        assets.enumerated().compactMap { index, asset in
            guard let source = asset.fileURL else { return nil }
            let destination = directory.appendingPathComponent(
                "photo-\(index).jpeg",
                isDirectory: false
            )
            do {
                try? FileManager.default.removeItem(at: destination)
                try FileManager.default.copyItem(at: source, to: destination)
                return (index, destination)
            } catch {
                logger.error(
                    "Could not keep a downloaded photo: \(error.publicLogText, privacy: .public)"
                )
                return nil
            }
        }
    }
}

// MARK: - Reading a listing

nonisolated extension CommunityListing {
    /// Builds a listing from a published record, or `nil` when the record lacks
    /// something the row cannot do without.
    ///
    /// An empty ``CommunitySchema/Listing/authorID`` drops it too, though no
    /// row shows one: App Store Guideline 1.2 wants every author blockable, and
    /// a block keyed on an empty string would hide every other listing without
    /// the field.
    init?(record: CKRecord) {
        guard let reference = record[CommunitySchema.Listing.submission] as? CKRecord.Reference,
              let title = record[CommunitySchema.Listing.title] as? String,
              let location = record[CommunitySchema.Listing.location] as? CLLocation,
              let authorID = (record[CommunitySchema.Listing.authorID] as? String)
              .map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) }),
              !authorID.isEmpty,
              // A record name shaped like a curated route's would impersonate
              // one: ``Hike/importedFromListingID`` and the *Saved* badge key
              // on this one id. The app publishes under no such name, but a
              // reviewer can type one in the Console.
              !CommunityIdentity.isCurated(record.recordID.recordName)
        else { return nil }

        id = record.recordID.recordName
        origin = .published(
            submissionID: reference.recordID.recordName,
            authorID: authorID
        )
        // Bounded because a stranger wrote it and a row's title wraps: one long
        // title could push every other row off the screen.
        self.title = BoundedText.boundedOrEmpty(title, to: .title)
        authorName = BoundedText.boundedOrEmpty(
            record[CommunitySchema.Listing.authorName] as? String,
            to: .credit
        )
        // A date and not `nil`, which means that nobody walked this. That is
        // only ever true of a curated route.
        hikeDate = record[CommunitySchema.Listing.hikeDate] as? Date ?? .distantPast
        distanceMeters = record[CommunitySchema.Listing.distanceMeters] as? Double ?? 0
        photoCount = Int(record[CommunitySchema.Listing.photoCount] as? Int64 ?? 0)
        latitude = location.coordinate.latitude
        longitude = location.coordinate.longitude
        publishedAt = record[CommunitySchema.Listing.publishedAt] as? Date
            ?? record.creationDate
            ?? .distantPast
    }
}

// MARK: - Staging

/// Where a submission's assets are written, and what they are. Apart from
/// ``CloudKitCommunityTransport/submit(_:)``, so that `CommunityStagingTests`
/// can hold every file to the directory the draft names.
nonisolated extension CloudKitCommunityTransport {
    /// A submission's JSON assets, on disk and ready to attach.
    struct StagedAssets: Sendable {
        /// The full route, with its elevations and timestamps.
        var route: URL
        /// The pins, absent when no photograph is going.
        var photoPins: URL?
    }

    /// Writes `draft`'s JSON payloads into the staging directory it names.
    static func stage(_ draft: CommunitySubmissionDraft) throws -> StagedAssets {
        let route = try writeJSON(
            CommunityRouteDocument(route: draft.route, places: draft.places),
            named: "route.json",
            in: draft.stagingDirectory
        )
        guard !draft.photoFileURLs.isEmpty else { return StagedAssets(route: route) }
        let photoPins = try writeJSON(
            draft.photoPins,
            named: "photoPins.json",
            in: draft.stagingDirectory
        )
        return StagedAssets(route: route, photoPins: photoPins)
    }
}

// MARK: - Plumbing

nonisolated extension CloudKitCommunityTransport {
    /// Throws unless the iCloud account may save. Asked before a draft is
    /// staged, because a write needs an account and browsing does not.
    func requireAccount() async throws {
        do {
            if let refusal = try await writer.accountStatus().refusal { throw refusal }
        } catch {
            if RequestCancellation.covers(error) { throw CancellationError() }
            throw Self.hikerWriteFailure(from: error, while: "asking for the account")
        }
    }

    static func writeJSON(
        _ value: some Encodable,
        named name: String,
        in directory: URL
    ) throws -> URL {
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )
        let url = directory.appendingPathComponent(name, isDirectory: false)
        try JSONEncoder().encode(value).write(to: url, options: .atomic)
        return url
    }

    /// What a request's `catch` throws for `error`: a cancellation as a
    /// `CancellationError`, and anything else as ``failure(from:while:)``,
    /// which would log a superseded search as an error and turn it into
    /// `unavailable`.
    static func thrown(from error: any Error, while reason: String) -> any Error {
        if RequestCancellation.covers(error) { return CancellationError() }
        return failure(from: error, while: reason)
    }

    /// Turns whatever CloudKit threw into a ``CommunityFailure``, keeping the
    /// real diagnostic in the log. Its sentence is private because it can name
    /// the hike that was opened.
    static func failure(from error: any Error, while reason: String) -> CommunityFailure {
        if let failure = error as? CommunityFailure { return failure }
        logger.error(
            """
            Community request failed while \(reason, privacy: .public): \
            \(error.publicLogText, privacy: .public). \(error.localizedDescription, privacy: .private)
            """
        )
        guard let ckError = error as? CKError else { return .unavailable(error.localizedDescription) }
        // The conditions that all mean *try again later* to a hiker.
        let retryable: Set<CKError.Code> = [
            .networkFailure,
            .networkUnavailable,
            .requestRateLimited,
            .serviceUnavailable,
            .zoneBusy,
        ]
        if retryable.contains(ckError.code) { return .unreachable }
        return switch ckError.code {
        case .notAuthenticated, .managedAccountRestricted: .notSignedIn
        // A notice that names a submission which is not there: declined, or
        // removed by hand. That the server answers with a reference violation
        // is assumed and not yet observed (*Rules that hold it up* in
        // `AGENTS.md`).
        case .unknownItem, .referenceViolation: .noLongerAvailable
        // The server saying no to the review queue's read or a reviewer's
        // action. A hiker's own saves map a refusal through
        // ``hikerWriteFailure(from:while:)`` instead, so this never reaches the
        // share form.
        case .permissionFailure: .notPermitted
        default: .unavailable(ckError.localizedDescription)
        }
    }
}

// MARK: - The shapes behind a page of listings

nonisolated extension CloudKitCommunityTransport {
    /// One fetch for a whole page's worth of route outlines.
    ///
    /// By record names and never a query, as in
    /// ``contents(of:downloadingInto:)``. `desiredKeys` is what keeps it from
    /// downloading every asset of every submission on screen.
    ///
    /// Several listings can name one submission, so an answer goes to every
    /// listing that asked. A submission that is gone, or has no outline, is a
    /// pin with no line and not a failure.
    @concurrent
    func outlines(
        for listings: [CommunityListing]
    ) async throws -> [String: [RouteCoordinate]] {
        // A listing with no submission is a curated route, which this
        // conformance never sees.
        let listingsBySubmission = Dictionary(
            grouping: listings.compactMap { listing in
                listing.submissionID.map { (submissionID: $0, listing: listing) }
            },
            by: \.submissionID
        )
        .mapValues { $0.map(\.listing) }
        guard !listingsBySubmission.isEmpty else { return [:] }
        let ids = listingsBySubmission.keys.map(CKRecord.ID.init(recordName:))

        let fetched: [CKRecord.ID: Result<CKRecord, any Error>]
        do {
            fetched = try await database.records(
                for: ids,
                desiredKeys: [CommunitySchema.Submission.routeOutline]
            )
        } catch {
            throw Self.thrown(from: error, while: "fetching the shape of published hikes")
        }

        var outlines: [String: [RouteCoordinate]] = [:]
        for (id, result) in fetched {
            guard let record = try? result.get(),
                  let encoded = record[CommunitySchema.Submission.routeOutline] as? String
            else { continue }
            let route = CommunityRouteOutline.decodedRoute(encoded)
            guard route.count >= 2 else { continue }
            for listing in listingsBySubmission[id.recordName] ?? [] {
                outlines[listing.id] = route
            }
        }
        return outlines
    }
}
