//
//  CommunityImport.swift
//  OpenHikes
//
//  Turning somebody else's published hike into one of this hiker's own.
//
//  Deliberately the same shape as ``HikeImport``, because it makes the same
//  promise: everything downstream of a successful import acts on the claim
//  that the hike is *kept*, so the commit happens here, before anything is
//  told there is a hike. A refused save comes back as a failure rather than
//  as a `Hike`.
//
//  What is different is that the photographs are somebody else's, and two
//  decisions follow from that and are not negotiable at the call site.
//
//  The imported copies never reach the hiker's photo library. The library
//  mirror is an opt-in for photographs the hiker *took*
//  (``SettingsSwitch/savePhotosToLibrary``), and honouring it here would quietly
//  file a stranger's pictures into a library somebody curates by hand — a
//  thing they did not ask for and would have to undo one at a time. So the
//  writer is passed `false` unconditionally rather than read from defaults.
//
//  The pictures other hikers contributed come too, and they are the reason the
//  paragraph above has to be said twice. A contribution is a *different
//  person's* photograph on the same trail — see ``CommunityPhotoContribution``
//  — so a copy of one is stamped with the listing like any other import, and
//  additionally with the name its contributor asked to be credited under. That
//  per-photograph credit is the whole of what this needed and did not have:
//  the hike's ``Hike/importedAuthorName`` names whoever published the walk,
//  which for a contributed picture is the wrong person.
//
//  A curated route's Wikimedia Commons photographs come too, and they are the
//  same argument a third time: the strip showed them, so the saved hike holds
//  them — credited, under the licence each came with, and stamped so that no
//  form ever offers one for publishing. See ``CommonsPhoto``.
//
//  This used to copy only the author's own submission, and that was wrong in
//  the one way a hiker could see. The trail's preview draws the two sets
//  merged, deliberately — a hiker looking at a trail is looking at pictures of
//  a place, whoever took them — so saving a hike from a preview showing eight
//  photographs produced a hike holding three, with no account of where the
//  other five went. It is also how a hiker lost *their own* contributed
//  photograph: the way to add a picture to a trail somebody else published is
//  to contribute it, and a hike deleted and saved again came back without it.
//
//  And the distance is recomputed from the route rather than copied from the
//  listing. The listing's figure is the submission's, carried across when a
//  reviewer publishes it, and the submission's is a number the submitting app
//  wrote in a field of its own beside the route rather than one derived from
//  it; the route is what was actually uploaded. Where the two disagree the
//  route is the one that drew the line on the map, and a hike whose stated
//  length disagreed with its own polyline would be wrong in the one place the
//  hiker could see it.
//

import CoreLocation
import Foundation
import OpenHikesData
import os
import SwiftData

/// What one attempt to import a published hike did.
enum CommunityImportOutcome {
    /// Already in the library, from an earlier import. The existing hike is
    /// handed back so the caller can open it rather than reporting an error
    /// for something that is not one.
    case alreadyImported(Hike)
    /// Kept, with what became of its photographs — which may be less than
    /// all of them. See ``CommunityPhotoCopy``.
    case imported(Hike, photos: CommunityPhotoCopy)
    case refused(CommunityFailure)

    var hike: Hike? {
        switch self {
        case .alreadyImported(let hike), .imported(let hike, _): hike
        case .refused: nil
        }
    }
}

nonisolated enum CommunityImport {
    private static let logger = Logger(subsystem: "OpenHikes", category: "Community")

    /// Adds `detail` to the library, committing before it reports success.
    ///
    /// - Parameter saveDate: The clock, handed in so the date a curated route
    ///   is filed under can be pinned by a test.
    /// - Parameter alreadyImported: The has-it-already read, handed in so the
    ///   branch below can be reached at all. Closure-driven for the reason
    ///   ``StoredTileDeletionPlan/init(doomedClaim:survivingClaims:)`` is:
    ///   nothing makes a `ModelContext` throw on demand — a fetch against a
    ///   schema it does not know comes back empty rather than failing — so
    ///   without the seam the refusal could be rewritten as `try?` and every
    ///   test in the bundle would still pass, while a store under stress grew
    ///   a second row for one listing.
    /// - Parameter save: The commit seam, the same shape ``HikeImport`` takes
    ///   its own in.
    @MainActor
    static func importHike(
        _ detail: CommunityHikeDetail,
        into context: ModelContext,
        store: HikePhotoStore = .shared,
        libraryWriter: any PhotoLibraryWriting = PhotoLibraryWriter(),
        saveDate: Date = .now,
        alreadyImported: (String, ModelContext) throws -> Hike? = { try existingImport(of: $0, in: $1) },
        save: (ModelContext) throws -> Void = { try $0.save() }
    ) async -> CommunityImportOutcome {
        guard detail.route.count >= 2 else { return .refused(.nothingToShare) }
        do {
            if let existing = try alreadyImported(detail.listing.id, context) {
                return .alreadyImported(existing)
            }
        } catch {
            // A store that cannot answer *is this already here* is not a store
            // that says no. Reading the failure as "not imported" is how one
            // listing ends up with two rows claiming it — the invariant this
            // fetch exists to hold — and a store under stress is exactly when
            // that costs most: the Saved badge and the open-destination then
            // disagree with each other for good. ``HikeImport/imported(_:into:)``
            // refuses the same way for the same reason.
            logger.error(
                "A community hike was not imported: the library could not be asked whether it already has it."
            )
            return .refused(.unavailable(error.localizedDescription))
        }

        let listing = detail.listing
        let hike = Hike(
            title: listing.title,
            // The route's own length, measured as ``GPXImport`` measures an
            // imported file's — see this file's header for why the listing's
            // figure is not trusted.
            distanceMeters: detail.route.lengthMeters,
            // A curated route carries no date, because nobody walked it. The
            // day it was saved is the only honest value: ``Hike/date`` means
            // *when this walk happened*, and the hikes list is sorted by it, so
            // a distant-past sentinel would file a trail the hiker just added
            // at the bottom of everything they have ever done.
            date: listing.hikeDate ?? saveDate,
            route: detail.route,
            trackDescription: detail.trackDescription
        )
        hike.importedFromListingID = listing.id
        // The colour the hiker has been looking at, rather than the green
        // ``Hike`` defaults to.
        //
        // A file import picks at random for this reason — a library of
        // identical lines tells a hiker nothing — and a community import had
        // been landing every trail in the default green instead. It need not
        // pick at random, because this hike has been on screen for a while
        // already: it was a coloured row, a pin, a line on the map and the
        // graph on the screen the hiker pressed *Add to My Hikes* on. Keeping
        // that colour is what makes the hike that appears in the library the
        // one they were just deciding about. See ``CommunityListing/tint``,
        // which is derived from the same id ``importedFromListingID`` holds,
        // so the two agree by construction.
        //
        // Theirs to change from here, like any other hike's.
        hike.tintHex = listing.tintHex
        // Left `nil` for a curated route, which nobody shared. It is what
        // ``CommunityPublishingEligibility`` reads to tell a stranger's hike
        // from a trail OpenStreetMap already had — see
        // ``CommunityPublishingEligibility/Reason/savedFromOpenStreetMap``.
        hike.importedAuthorName = listing.authorName.isEmpty ? nil : listing.authorName
        context.insert(hike)
        // The places the author marked, each under a new id of this device's
        // own. The author's ids are theirs — the same trail saved twice, or
        // an author saving their own listing back, would otherwise put two
        // rows under one id — and they are remembered only long enough to
        // file the author's photographs under the right copies below.
        let placeIDs = Dictionary(detail.places.map { ($0.id, UUID()) }) { first, _ in first }
        hike.replacePlaces(
            with: detail.places.map { place in
                TrailPlace(
                    latitude: place.latitude,
                    longitude: place.longitude,
                    name: place.name,
                    symbol: place.symbol,
                    note: place.note,
                    osm: place.osm,
                    id: placeIDs[place.id] ?? UUID()
                )
            },
            in: context,
            now: saveDate
        )

        do {
            try save(context)
        } catch {
            // Nothing is left behind: the row never committed, and the
            // downloaded files belong to the caller's directory, which it
            // deletes either way.
            logger.error(
                "Could not keep an imported community hike: \(error.localizedDescription, privacy: .public)"
            )
            context.delete(hike)
            return .refused(.unavailable(error.localizedDescription))
        }

        let photos = await copyPhotos(
            of: detail,
            onto: hike,
            after: CommunityPhotoCopy(places: placeIDs),
            store: store,
            libraryWriter: libraryWriter,
            save: save
        )
        return .imported(hike, photos: photos)
    }

    /// Whether this listing is already in the library.
    ///
    /// By listing rather than by title: two different hikers can publish the
    /// same ridge under the same name, and they are two hikes.
    ///
    /// Throws rather than answering `nil` when the fetch itself fails, because
    /// the two answers are not interchangeable for every caller: *no* means go
    /// ahead and insert one, and a migration, a corrupt store or a mirror
    /// conflict must not be read as that. A caller for which the distinction
    /// does not matter — a badge, a destination — writes `try?` and gets the
    /// old behaviour, visibly.
    @MainActor
    static func existingImport(of listingID: String, in context: ModelContext) throws -> Hike? {
        var descriptor = FetchDescriptor<Hike>(
            predicate: #Predicate { $0.importedFromListingID == listingID }
        )
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    /// The hiker's own copies of published hikes, keyed by the listing each
    /// one came from.
    ///
    /// For the sheet's lists, which hold every hike in a `@Query` already:
    /// asking ``existingImport(of:in:)`` per row would be a fetch per row
    /// against a store those rows are drawn from. One pass answers both
    /// questions a community row asks — whether it says *Saved*, and which
    /// screen tapping it opens — so the badge and the destination are the
    /// same fact rather than two readings of it.
    ///
    /// Two hikes carrying one listing id is a state the import refuses to
    /// create — see ``importHike(_:into:store:libraryWriter:saveDate:alreadyImported:save:)`` — but a
    /// mirrored store can deliver one from another device, so the first wins
    /// rather than the last. The lists are sorted newest first, which makes
    /// that the copy the hiker made most recently.
    @MainActor
    static func importedByListing(in hikes: [Hike]) -> [String: Hike] {
        Dictionary(
            hikes.compactMap { hike in hike.importedFromListingID.map { ($0, hike) } },
            uniquingKeysWith: { first, _ in first }
        )
    }

    /// Copies the downloaded photographs into this hiker's own store: the
    /// hike author's, then everybody else's, then a curated route's Wikimedia
    /// Commons photographs.
    ///
    /// **What the saved hike holds is what the preview drew**, whoever took
    /// it. It is a snapshot: a contribution published tomorrow does not appear
    /// in a hike saved today, and one taken down tomorrow does not leave it.
    /// What arrives here has already been filtered for this hiker, so a
    /// blocked contributor's photographs never reach it — see
    /// ``CommunityHikeView/visible(_:)``.
    ///
    /// **A failure costs its own picture.** The hike is already committed and
    /// already useful, and one photograph that would not decode is not a
    /// reason to refuse a walk.
    ///
    /// **The hike is checked again around every read.** It can be swiped away
    /// while its photographs are being copied, and writing to a detached row
    /// persists nothing, leaving files nothing claims. What is left then is
    /// counted as missed without a file being read for it.
    ///
    /// **Also the retry**, which is why it is not private. The import calls it
    /// once with nothing copied yet; the preview calls it again with what that
    /// came to, and it tries only what is not already on the hike — see
    /// ``CommunityPhotoCopy/copied``. So a retry cannot put a second copy of a
    /// photograph on the hike, and a hiker who has since removed one does not
    /// get it back. `detail` has to be the one `previous` was read from, which
    /// the preview holds for as long as it can offer the retry.
    ///
    /// - Returns: `previous`, with every photograph this attempt copied moved
    ///   into ``CommunityPhotoCopy/copied`` and every one it could not in
    ///   ``CommunityPhotoCopy/failed``.
    @MainActor
    static func copyPhotos(
        of detail: CommunityHikeDetail,
        onto hike: Hike,
        after previous: CommunityPhotoCopy,
        store: HikePhotoStore = .shared,
        libraryWriter: any PhotoLibraryWriting = PhotoLibraryWriter(),
        save: (ModelContext) throws -> Void = { try $0.save() }
    ) async -> CommunityPhotoCopy {
        var copy = previous.retrying()
        let pending = pending(of: detail, in: copy)
        var landed: Set<CommunityPhotoCopy.Source> = []
        for (photo, stamp) in pending {
            guard hike.isAttached,
                  let data = await readFile(at: photo.url),
                  hike.isAttached
            else { continue }
            let added = await HikePhotoImport.add(
                data,
                to: hike,
                coordinate: photo.pin.coordinate,
                // Never the hiker's setting — see this file's header.
                savesToPhotoLibrary: false,
                capturedAt: photo.pin.capturedAt,
                matchEvidence: stamp.evidence,
                // On every copy, whichever set it is from: it is what keeps
                // somebody else's picture out of a contribution this hiker
                // sends back to the same trail. See ``HikePhoto/isOwn``.
                importedFromListingID: detail.listing.id,
                importedAuthorName: stamp.authorName,
                license: stamp.license,
                placeID: stamp.placeID,
                store: store,
                libraryWriter: libraryWriter,
                save: save
            )
            if added != nil {
                landed.insert(photo.source)
            }
        }
        copy.attempted(pending.map(\.photo), landed: landed)
        if !copy.isComplete {
            logger.error(
                "Copied \(detail.listing.id, privacy: .public) without \(copy.failed.count) of its photos."
            )
        }
        return copy
    }

    /// What a copied photograph says about itself beyond its pin and the
    /// listing it came from.
    private struct Stamp {
        /// `nil` for the walk's own photographs, whose credit is the hike's
        /// ``Hike/importedAuthorName``, and for one whose author is not named.
        var authorName: String?
        /// The saved hike's copy of the place the photograph is filed under.
        var placeID: UUID?
        /// The open licence a Wikimedia Commons photograph came under, and
        /// `nil` for everything published on this app.
        var license: HikePhotoLicense?
        /// How the pin was arrived at, for a photograph whose pin this app
        /// worked out — `nil` for the ones that arrived with their own.
        var evidence: PhotoMatchEvidence?
    }

    /// The photographs of `detail` still to be copied, in the order they are
    /// copied, each with its stamp.
    ///
    /// Pins and files describe each other *by index*, and `zip` truncates to
    /// the shorter without saying so, so a set whose two arrays disagree is
    /// left out: a photograph pinned to another one's coordinate is the one
    /// failure nothing downstream could notice. Each set is asked on its own,
    /// so a bad one costs nobody else's pictures.
    private static func pending(
        of detail: CommunityHikeDetail,
        in copy: CommunityPhotoCopy
    ) -> [(photo: CommunityPhotoCopy.Pending, stamp: Stamp)] {
        var photos: [(photo: CommunityPhotoCopy.Pending, stamp: Stamp)] = []
        if detail.isConsistent {
            // The only photographs filed under a place: the places are the
            // author's, and nobody else's pin may claim one.
            photos += copy.pending(zip(detail.photoPins, detail.photoFileURLs), from: nil)
                .map { ($0, Stamp(placeID: $0.pin.placeID.flatMap { copy.places[$0] })) }
        } else {
            logger.error(
                """
                Imported \(detail.listing.id, privacy: .public) without its photos: \
                \(detail.photoPins.count) pins for \(detail.photoFileURLs.count) files.
                """
            )
        }
        for contribution in detail.contributions {
            guard contribution.isConsistent else {
                logger.error(
                    """
                    Imported \(detail.listing.id, privacy: .public) without a \
                    contributed set: \(contribution.photoPins.count) pins for \
                    \(contribution.photoFileURLs.count) files.
                    """
                )
                continue
            }
            let stamp = Stamp(authorName: contribution.credit)
            photos += copy.pending(
                zip(contribution.photoPins, contribution.photoFileURLs),
                from: contribution.id
            )
            .map { ($0, stamp) }
        }
        let commons = detail.commonsPhotos
        photos += copy.pending(commons.map { ($0.pin, $0.fileURL) }, from: CommunityPhotoCopy.commonsSet)
            .map { photo in
                // By its recorded position: what is still pending is not
                // numbered from zero on a retry.
                let credit = commons[photo.source.index].credit
                return (photo, Stamp(authorName: credit.author, license: credit.license, evidence: .place))
            }
        return photos
    }

    /// Reads a downloaded file off the main actor.
    ///
    /// `@concurrent` rather than a bare `nonisolated async`, which under
    /// `SWIFT_APPROACHABLE_CONCURRENCY` would run on the main-actor caller's
    /// own executor and put a multi-megabyte read on the thread drawing the
    /// progress view.
    @concurrent
    private static func readFile(at url: URL) async -> Data? {
        try? Data(contentsOf: url, options: .mappedIfSafe)
    }
}
