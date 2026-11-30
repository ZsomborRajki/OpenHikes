//
//  CommunityPublisher.swift
//  OpenHikes
//
//  Turning a hike the hiker owns into a submission somebody may one day
//  review.
//
//  The shape is ``HikeImport``'s, run backwards, and for the same reason: the
//  interesting part is not the happy path but what is left behind when it
//  fails. An upload is the longest piece of work in this app that a hiker
//  waits on — a route, up to ``maximumPhotos`` re-encoded photographs, and a
//  round trip — and it can fail in the middle of any of it. So the temporary
//  directory holding everything the attempt writes to disk — the re-encoded
//  copies and the JSON the transport hands CloudKit as assets — is created
//  here, owned here, and deleted here on every exit, and the only durable
//  trace a submission leaves on the device is written *after* CloudKit has
//  accepted it.
//
//  That ordering is the whole of the contract. ``Hike/communitySubmissionID``
//  is what the share button reads to say a hike has already been sent, and
//  writing it before the upload landed would make a failed share look like a
//  successful one forever — with no way back, since this app cannot query its
//  own submissions to find out.
//
//  The converse holds just as hard, and is what #916 was. An upload is two
//  saves, the submission and then the notice that puts it in a reviewer's
//  queue, and the first can land without the second. The submission's name is
//  written down as soon as it exists, *whether or not the second save
//  worked*: forgetting it because a later request failed is how an upload
//  ended up outside the queue with nothing on the device to say so. What
//  failed is remembered separately, as a device-local note that the queue
//  still has to be told — see ``CommunityUploadQueueing`` — and
//  ``finishQueueing(_:transport:save:)`` sends the one missing write without
//  uploading anything again.
//

import Algorithms
import CoreLocation
import Foundation
import OpenHikesData
import os
import SwiftData

/// Everything about a hike that is read off the `@Model` before any
/// suspension, gathered into one value that can cross to the encoding
/// executor.
///
/// A struct rather than eight arguments because that is what it is: the whole
/// of the hike, lifted off the main actor in one place so there is exactly one
/// line in this file that touches a `@Model`. ``GPXExport/Track`` exists for
/// the same reason, and this is deliberately *not* that type — a GPX track and
/// a published hike are two different subsets that would drift the moment
/// either grew a field.
nonisolated struct SharedHikeDetails: Sendable {
    var hikeID: UUID
    var title: String
    var authorName: String
    var trackDescription: String?
    var hikeDate: Date
    var distanceMeters: Double
    var route: [RouteCoordinate]
    /// Every place marked along the route. Always all of them: a place is
    /// part of the trail, as its name is. Put in walking order off the main
    /// actor, with the rest of what is staged, because that projects every
    /// place onto every segment of the line.
    var places: [TrailPlace] = []
}

/// A draft, and which of the hike's photographs actually went into it.
///
/// The two are returned together because the second cannot be worked out from
/// the first. A draft carries files and pins and no identity at all — by
/// design, since what reaches CloudKit is bytes — while the stamp that stops a
/// picture being offered twice is keyed on ``HikePhoto/id``. Asking the disk a
/// second time afterwards would be a different question with a different
/// answer: the encode is what decides, and it drops a row whose pixels are on
/// another device or whose file will not read.
///
/// ``ContributedPhotoDetails``'s counterpart wraps ``CommunityPhotoDraft`` the
/// same way, and both stay out of the draft types themselves: those are the
/// payload, and every field on one is a field
/// ``CommunityShareDisclosure`` has to account for.
nonisolated struct StagedSubmission: Sendable {
    var draft: CommunitySubmissionDraft
    /// In upload order, and only the pictures a file was written for.
    var photoIDs: [UUID]
}

nonisolated enum CommunityPublisher {
    private static let logger = Logger(subsystem: "OpenHikes", category: "Community")

    /// Longest edge of a published photograph, in pixels.
    ///
    /// Comfortably sharper than a phone screen and far under a capture. The
    /// number is a quota decision as much as a quality one — see
    /// ``HikePhotoStore/exportCopy(of:maxPixelSize:quality:named:into:)``.
    static let photoMaxPixelSize = 1600
    static let photoQuality = 0.7
    /// How many photographs one shared hike may carry.
    ///
    /// A cap rather than all of them, because the two costs it bounds are both
    /// paid by somebody other than the hiker choosing: the public database's
    /// asset quota, which this app pays for, and the download of anyone who
    /// opens the hike.
    ///
    /// It was a dozen, on the argument that a dozen is a generous account of a
    /// walk and ninety is an album nobody browsing scrolls. The argument about
    /// *reading* still stands and is not what the number is set by — the
    /// gallery pages one picture at a time and always did. What set it at
    /// twelve was the bill, and the bill is a forecast: nothing is published
    /// yet, so the quota this bounds is being spent by nobody. Raised to
    /// thirty-six while that is true, which is three times the account a walk
    /// needs and still an order of magnitude under a day's camera roll.
    ///
    /// **This is the number to bring back down first** if the public
    /// database's asset quota becomes a real cost, and it is the cheapest
    /// lever there is: it is read in one place on the way up
    /// (``selectedPhotos(from:excluding:onThisDevice:)``) and quoted rather than restated
    /// everywhere else, so lowering it changes what new uploads carry and
    /// nothing about what is already published. At
    /// ``photoMaxPixelSize``/``photoQuality`` a published photograph is a few
    /// hundred kilobytes, so this is the difference between roughly four
    /// megabytes an upload and twelve.
    static let maximumPhotos = 36

    /// Shares `hike`, waiting for CloudKit to accept it.
    ///
    /// A share is two saves — the submission, then the entry that puts it in
    /// front of a reviewer — and only the first is the upload. When the
    /// second is what fails the answer is
    /// ``CommunitySendOutcome/uploadedNotQueued(_:)`` and not a refusal: the
    /// submission is out, its name is kept on the hike and on this device, and
    /// ``finishQueueing(_:transport:save:)`` sends the entry that is missing
    /// without uploading anything again. A refusal therefore means nothing
    /// was uploaded, which is what makes trying again safe.
    ///
    /// - Parameter authorName: What to publish it under. The hiker's own
    ///   words — see ``SettingsKey/communityAuthorName``.
    /// - Parameter save: The commit seam, the same shape ``HikeImport`` and
    ///   ``HikePhotoImport`` take theirs in, so a suite can refuse it.
    ///
    /// Nothing here asks what the hiker has paid for. Publishing sat behind
    /// the Pro subscription once and no longer does, and what that gate was
    /// never doing is worth keeping written down: the thing that keeps an
    /// unreviewed route off other people's screens is the schema — see
    /// ``CommunitySchema`` — which a client-side check of any kind could only
    /// ever have agreed with.
    /// - Parameter excludingPhotos: The photographs the hiker struck off on
    ///   the share form, by id. Applied *before* the cap, deliberately: taking
    ///   a picture out should let the next one in rather than simply shorten
    ///   the upload, which is the difference between choosing a full
    ///   ``maximumPhotos`` and getting one fewer than that.
    /// - Parameter line: `hike`'s line, as the form read it off the main
    ///   actor — see ``ShownLine``. `nil` asks the hike, for a caller with no
    ///   screen's line, which decodes all of it on the main actor.
    @MainActor
    static func share(
        _ hike: Hike,
        authorName: String,
        transport: any CommunityTransporting,
        excludingPhotos excluded: Set<UUID> = [],
        store: HikePhotoStore = .shared,
        line: SelectedLine.Line? = nil,
        save: (ModelContext) throws -> Void = { try $0.save() }
    ) async -> CommunitySendOutcome {
        // The length from the same read as the line: the form's read can have
        // seen a later save of the row than the hike here has.
        let route = line?.route ?? hike.route
        let distanceMeters = line?.distanceMeters ?? hike.distanceMeters
        guard route.count >= 2 else { return .refused(.nothingToShare) }
        // A hike already sent is never sent again, whatever the form showed
        // when it opened: a share mirrored in from another device can land
        // while it is up. See ``CommunityFailure/alreadyShared``.
        guard hike.communitySubmissionID == nil else { return .refused(.alreadyShared) }
        // The two rules that need nothing but this hike, re-checked here for
        // the same reason the point floor above is: the form's Share button
        // holds both, and this is the one function that can actually start an
        // upload. The retread rule is not among them — it needs a fetch, and
        // a publisher that went looking for other hikes would be doing the
        // form's job from inside the send.
        let eligibility = CommunityPublishingEligibility.of(
            importedFromListingID: hike.importedFromListingID,
            importedAuthorName: hike.importedAuthorName,
            distanceMeters: distanceMeters
        )
        if let reason = eligibility.reason { return .refused(.notEligible(reason)) }

        // Everything read off the `@Model` happens here, on the main actor and
        // before any suspension. A `Hike` cannot cross to the executor that
        // does the encoding, and re-reading one after an await is how a row
        // deleted mid-upload turns into a crash rather than a failure.
        let details = SharedHikeDetails(
            hikeID: hike.id,
            title: hike.displayTitle,
            authorName: authorName,
            trackDescription: hike.trackDescription,
            hikeDate: hike.date,
            distanceMeters: distanceMeters,
            route: route,
            places: hike.places
        )
        // Still before the first suspension: this reads the hike's photos
        // synchronously and only then asks the disk.
        let photos = await sendablePhotos(of: hike, excluding: excluded, store: store)

        // One directory per *attempt*, not per hike, and under the parent a
        // sweep can reach — see ``CommunityStaging``. The `defer` below is the
        // ordinary way this directory goes, and the sweep is for the way it
        // does not: being killed mid-upload is how a long share in the
        // background usually ends, and a `defer` is code that has to get to
        // run.
        let workingDirectory = CommunityStaging.shareDirectory(of: details.hikeID)
        CommunityStaging.sweep()
        defer { CommunityStaging.discard(workingDirectory) }

        let staged = await prepare(
            details,
            photos: photos,
            in: workingDirectory,
            store: store
        )

        let submissionID: String
        let queueingFailure: CommunityFailure?
        do {
            submissionID = try await transport.submit(staged.draft)
            queueingFailure = nil
        } catch let unqueued as CommunityQueueingFailure {
            // The submission is in the public database; only the write that
            // puts it in front of a reviewer did not land. Reporting that as a
            // failed share is what lost the upload, because a second try
            // makes a second submission under a second name and leaves this
            // one outside the queue for good. So it is recorded like a
            // success and reported as what it is.
            submissionID = unqueued.submissionID
            queueingFailure = unqueued.failure
            logger.error(
                """
                Shared a hike but could not queue it for review: \
                \(unqueued.failure.localizedDescription, privacy: .public)
                """
            )
        } catch {
            let failure = CommunityFailure(error)
            logger.error(
                "Sharing a hike failed: \(failure.localizedDescription, privacy: .public)"
            )
            return .refused(failure)
        }

        return CommunityUploadQueueing.record(
            .route,
            submissionID: submissionID,
            photoIDs: staged.photoIDs,
            queueingFailure: queueingFailure,
            on: hike,
            save: save
        )
    }

    /// Which of `hike`'s photographs a send from this device carries, in
    /// upload order.
    ///
    /// The list both publishers send, asked of the disk rather than of the
    /// rows. Photo *rows* mirror between a hiker's devices and photo *files*
    /// do not — see ``HikePhotoStore/hasImage(for:)`` and *Settled decisions*
    /// in the repository instructions — so a walk recorded on a phone has a
    /// full strip of pictures on the iPad and nothing behind any of them.
    /// Those are dropped *before* the cap (#1031): a row with no file here
    /// sends nothing, so letting it hold a place under the cap only left
    /// behind a picture that could have gone.
    ///
    /// Reads the hike before it suspends, so a caller that has read
    /// everything else off the `@Model` first keeps that promise.
    @MainActor
    static func sendablePhotos(
        of hike: Hike,
        excluding excluded: Set<UUID> = [],
        store: HikePhotoStore = .shared
    ) async -> [HikePhoto] {
        let offered = shareablePhotos(of: hike)
        let here = await photosOnThisDevice(among: offered, store: store)
        return selectedPhotos(from: offered, excluding: excluded, onThisDevice: here)
    }

    /// Which of `photos` this device holds the pixels of, by id.
    ///
    /// What a send form asks when it opens and again whenever the photographs
    /// it offers change, and what ``sendablePhotos(of:excluding:store:)`` asks
    /// again on the way out. The answer is about files, not about the choice,
    /// so striking a picture off does not change it and the form does not ask
    /// again for that.
    ///
    /// `@concurrent` for the reason ``prepare(_:photos:in:store:)`` is, and
    /// for one more: ``HikePhotoStore/hasImage(for:)`` asserts it is off the
    /// main thread, because it touches the file system once per photograph.
    @concurrent
    static func photosOnThisDevice(
        among photos: [HikePhoto],
        store: HikePhotoStore
    ) async -> Set<UUID> {
        Set(photos.lazy.filter { store.hasImage(for: $0) }.map(\.id))
    }

    /// Which of a hike's photographs go, and in what order.
    ///
    /// `offered` is the strip's list — ``shareablePhotos(of:)``, which is
    /// where the order is decided — and this only removes from it: the ones
    /// struck off, the ones with no file on this device, and then whatever
    /// is past the cap. Read rather than ordered a second time, so the tiles
    /// the form draws first are the ones that fit by construction rather than
    /// by two functions agreeing (#1001).
    ///
    /// Struck-off pictures are dropped *before* the cap, which is what makes
    /// the share form's strip a choice rather than a subtraction: a hiker with
    /// more photographs than ``maximumPhotos`` who strikes off the first gets
    /// the first one past the cap in its place, where filtering afterwards
    /// would simply have sent one fewer. Pictures with no file here are
    /// dropped before it for the same reason (#1031).
    ///
    /// A photograph that came with somebody else's hike is not here at all,
    /// and that exclusion is nearer a safety rail than a rule about order —
    /// see ``ownPhotos(of:)``.
    ///
    /// Pure, so the strip can draw which tiles the cap holds back from the
    /// same rule the upload applies — see ``CommunitySharePhotoChoices``.
    static func selectedPhotos(
        from offered: [HikePhoto],
        excluding excluded: Set<UUID>,
        onThisDevice: Set<UUID>
    ) -> [HikePhoto] {
        Array(
            offered.lazy
                .filter { !excluded.contains($0.id) && onThisDevice.contains($0.id) }
                .prefix(maximumPhotos)
        )
    }

    /// The pictures a form must open with struck off: the ones a copy of
    /// which is already up there.
    ///
    /// Here rather than inside the form for the reason ``selectedPhotos(from:excluding:onThisDevice:)``
    /// is here: what goes and what stays is the publisher's rule, and a screen
    /// that worked it out for itself would eventually disagree with the send
    /// it is describing. It is also the half of that rule a suite can reach —
    /// a `View`'s `init` is not.
    @MainActor
    static func alreadySentPhotoIDs(of hike: Hike) -> Set<UUID> {
        // Over ``ownPhotos(of:)`` rather than over every row, so this set and
        // the strip are two readings of one list. A photograph that came with
        // somebody else's hike can never have been sent from here anyway —
        // that gate is in front of both senders — so the filter changes no
        // answer today. It is here because the day it does change one, the
        // form would be striking off a tile it is not drawing.
        Set(ownPhotos(of: hike).filter(\.hasBeenSentToCommunity).map(\.id))
    }

    /// Writes down that these pictures are now in the public database.
    ///
    /// Called by both senders — the hike share and the photo contribution —
    /// because a copy is a copy however it got there, and the forms that offer
    /// photographs ask only whether one already went. It does not save; the
    /// caller does, in the same commit as the record names it is writing
    /// beside, so a hike can never be seen remembering a submission it has no
    /// stamps for or stamps for a submission it has forgotten.
    ///
    /// Idempotent in the way that matters: a picture sent twice keeps the
    /// *first* stamp, because what the forms read is whether one exists at
    /// all, and moving it would be a claim nobody makes use of.
    @MainActor
    static func markSent(_ photoIDs: [UUID], on hike: Hike, at date: Date = .now) {
        guard !photoIDs.isEmpty else { return }
        let sent = Set(photoIDs)
        // Read out, stamped, and written back once. Mutating through
        // ``Hike/photos`` in place would send every element assignment
        // through the model's accessor and copy the whole array again for
        // each one, which is up to ``maximumPhotos`` rewrites of a blob to
        // change as many dates in it.
        var photos = hike.photos
        var stampedAny = false
        for index in photos.indices
        where sent.contains(photos[index].id) && !photos[index].hasBeenSentToCommunity {
            photos[index].sentToCommunityAt = date
            stampedAny = true
        }
        guard stampedAny else { return }
        hike.photos = photos
    }

    /// Every photograph the form offers, in the order the upload would take
    /// them — including the ones struck off, which still have to be drawn so
    /// they can be put back.
    ///
    /// Anchored ones first, because a photograph with no place on the route is
    /// the one least worth somebody else's download: the whole point of
    /// carrying pictures with a shared trail is that they sit on the map where
    /// they were taken. Within that, chronological — the order the walk
    /// produced them in, which is the order the gallery pages through.
    ///
    /// The one place that order is written. ``selectedPhotos(from:excluding:onThisDevice:)``
    /// takes this list and only removes from it, so the strip and the upload
    /// cannot come to disagree about which pictures fit under the cap. A
    /// screen that built its own order would eventually disagree with both.
    ///
    /// That makes this list the upload's too, and so a statement of what may
    /// be published, not only of what is drawn. It draws from
    /// ``ownPhotos(of:)`` and from nothing wider: a strip that also drew
    /// somebody else's pictures, if only to say they are not the hiker's,
    /// would hand them to both senders.
    @MainActor
    static func shareablePhotos(of hike: Hike) -> [HikePhoto] {
        // `partitioned(by:)` answers (does not satisfy, satisfies), and each
        // half keeps the hike's order.
        let (unanchored, anchored) = ownPhotos(of: hike).partitioned(by: \.isAnchored)
        return anchored + unanchored
    }

    /// A hike's photographs minus the ones that came with somebody else's
    /// listing, in the hike's own order.
    ///
    /// The single gate both paths above go through, so *what may be published*
    /// is decided in one place rather than agreed on by two.
    ///
    /// It matters most on the path that looks least like publishing. A hike
    /// saved from the community carries a copy of its author's pictures — see
    /// ``CommunityImport`` — and is precisely the hike the contribution form
    /// then offers to add photographs to, aimed at the trail those pictures
    /// came from. Drawing them there would put somebody else's work in a strip
    /// that is pre-selected and one tap from being sent back under a different
    /// credit. On the hike-share path it can never fire, because an imported
    /// hike is refused a listing of its own — which is a reason to keep the
    /// gate here rather than to put it on the caller that needs it: the two
    /// forms must not be able to disagree about this.
    @MainActor
    static func ownPhotos(of hike: Hike) -> [HikePhoto] {
        // `recordsPlaceOnly` is a second thing this gate refuses, and it is
        // refused here for the same reason: there is no picture behind such a
        // row at all — it is a `<wpt>` read out of an imported `.gpx` — so
        // offering it would put a tile in the form that can never upload
        // anything. The encode drops it downstream regardless; what this
        // prevents is the hiker selecting it and being told nothing went.
        hike.orderedPhotos.filter { $0.isOwn && !$0.recordsPlaceOnly }
    }

    /// Re-encodes the photographs and assembles the draft, entirely off the
    /// main actor.
    ///
    /// `@concurrent` rather than a bare `nonisolated async`: with
    /// `SWIFT_APPROACHABLE_CONCURRENCY` the latter runs on its caller's
    /// executor, and the caller here is the main actor — which would put as
    /// many as ``maximumPhotos`` JPEG encodes on the thread drawing the
    /// progress view that is reporting them.
    @concurrent
    private static func prepare(
        _ details: SharedHikeDetails,
        photos: [HikePhoto],
        in directory: URL,
        store: HikePhotoStore
    ) async -> StagedSubmission {
        let places = TrailPlaceOrder.ordered(details.places, along: details.route).map { CommunityPlace($0.place) }
        // A photograph says which place it is of only when that place is in
        // this share — a link to one removed on another device would name
        // nothing at the other end.
        let staged = CommunityStaging.stagePhotos(
            photos,
            into: directory,
            store: store,
            places: Set(places.map(\.id))
        )
        let draft = CommunitySubmissionDraft(
            hikeID: details.hikeID,
            title: details.title,
            authorName: details.authorName,
            trackDescription: details.trackDescription,
            hikeDate: details.hikeDate,
            distanceMeters: details.distanceMeters,
            route: details.route,
            places: places,
            photoPins: staged.pins,
            photoFileURLs: staged.fileURLs,
            stagingDirectory: directory
        )
        return StagedSubmission(draft: draft, photoIDs: staged.photoIDs)
    }
}
