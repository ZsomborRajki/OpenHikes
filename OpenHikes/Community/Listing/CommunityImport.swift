//
//  CommunityImport.swift
//  OpenHikes
//
//  Turning somebody else's published hike into one of this hiker's own. The
//  commit happens here, as in ``HikeImport``, before anything is told there is
//  a hike.
//
//  The photographs copied are the ones the preview drew: the author's, the
//  contributed ones and a curated route's from Wikimedia Commons. Each is
//  stamped with the listing, and a contributed or Commons one with its own
//  credit too, because ``Hike/importedAuthorName`` names whoever published the
//  walk.
//
//  None of them ever reaches the hiker's photo library. That mirror
//  (``SettingsSwitch/savePhotosToLibrary``) is for photographs the hiker took.
//
//  The distance is the route's own length and not the listing's, which is a
//  number the submitting app wrote beside the route.
//

import CoreLocation
import Foundation
import OpenHikesData
import os
import SwiftData

/// What one attempt to import a published hike did.
enum CommunityImportOutcome {
    /// Already in the library, from an earlier import. The caller opens it.
    case alreadyImported(Hike)
    /// Kept, with what became of its photographs. See ``CommunityPhotoCopy``.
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
    /// - Parameter saveDate: The day a curated route is filed under.
    /// - Parameter alreadyImported: Handed in because nothing makes a
    ///   `ModelContext` throw on demand, and without it no test could reach the
    ///   refusal below.
    /// - Parameter save: The commit, as in ``HikeImport``.
    @MainActor
    static func importHike(
        _ detail: CommunityHikeDetail,
        into context: ModelContext,
        store: HikePhotoStore = .shared,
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
            // A store that cannot answer has not said no. Read as "not
            // imported", it would put two rows in the library for one listing.
            logger.error(
                "A community hike was not imported: the library could not be asked whether it already has it."
            )
            return .refused(.unavailable(error.localizedDescription))
        }

        let listing = detail.listing
        let hike = Hike(
            title: listing.title,
            distanceMeters: detail.route.lengthMeters,
            // Nobody walked a curated route, so it is filed under the day it
            // was saved. The list is sorted by date, and a distant-past value
            // would put it at the bottom.
            date: listing.hikeDate ?? saveDate,
            route: detail.route,
            trackDescription: detail.trackDescription
        )
        hike.importedFromListingID = listing.id
        // The color its row, pin, line and chart have had on screen, rather
        // than the default green. See ``CommunityListing/tint``.
        hike.tintHex = listing.tintHex
        // Left `nil` for a curated route, which is how
        // ``CommunityPublishingEligibility`` tells one from a stranger's hike.
        // See ``CommunityPublishingEligibility/Reason/savedFromOpenStreetMap``.
        hike.importedAuthorName = listing.authorName.isEmpty ? nil : listing.authorName
        context.insert(hike)
        // The places the author marked, each under a new id, because the same
        // trail saved twice would put two rows under one. The old ids are kept
        // only to file the author's photographs under the right copies.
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
            // The row never committed, and the downloaded files are the
            // caller's to delete.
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
            save: save
        )
        return .imported(hike, photos: photos)
    }

    /// The copy of this listing in the library, if there is one. By listing,
    /// because two hikers can publish the same ridge under one name.
    ///
    /// Throws when the fetch fails: that is not a *no*, and a caller that would
    /// insert a row must not read it as one.
    @MainActor
    static func existingImport(of listingID: String, in context: ModelContext) throws -> Hike? {
        var descriptor = FetchDescriptor<Hike>(
            predicate: #Predicate { $0.importedFromListingID == listingID }
        )
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    /// The hiker's own copies of published hikes, keyed by the listing each one
    /// came from. For lists that hold every hike already, where
    /// ``existingImport(of:in:)`` would be a fetch per row.
    ///
    /// A mirrored store can deliver a second copy made on another device. The
    /// first wins, which in a list sorted newest first is the latest.
    @MainActor
    static func importedByListing(in hikes: [Hike]) -> [String: Hike] {
        Dictionary(
            hikes.compactMap { hike in hike.importedFromListingID.map { ($0, hike) } },
            uniquingKeysWith: { first, _ in first }
        )
    }

    /// Copies the downloaded photographs into this hiker's own store: the
    /// author's, then the contributed ones, then Wikimedia Commons'. `detail`
    /// has been filtered for this hiker: see ``CommunityHikeView/visible(_:)``.
    ///
    /// **A failure costs its own picture**, because the hike is already
    /// committed.
    ///
    /// **The hike is checked again around every read.** It can be deleted while
    /// this runs, and a file written for a detached row is one nothing claims.
    ///
    /// **Also the retry**, which tries only what is not in
    /// ``CommunityPhotoCopy/copied``: nothing is copied twice, and one the
    /// hiker has since removed stays removed. `detail` has to be the one
    /// `previous` was read from.
    ///
    /// - Returns: `previous`, with what this attempt copied in
    ///   ``CommunityPhotoCopy/copied`` and what it could not in
    ///   ``CommunityPhotoCopy/failed``.
    @MainActor
    static func copyPhotos(
        of detail: CommunityHikeDetail,
        onto hike: Hike,
        after previous: CommunityPhotoCopy,
        store: HikePhotoStore = .shared,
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
                capturedAt: photo.pin.capturedAt,
                matchEvidence: stamp.evidence,
                // On every copy, whichever set it is from: it keeps somebody
                // else's picture out of what this hiker offers for sharing. See
                // ``HikePhoto/isOwn``.
                importedFromListingID: detail.listing.id,
                importedAuthorName: stamp.authorName,
                license: stamp.license,
                placeID: stamp.placeID,
                store: store,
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
        /// `nil` for the author's own photographs, whose credit is
        /// ``Hike/importedAuthorName``, and for one whose author is not named.
        var authorName: String?
        /// The saved hike's copy of the place the photograph is filed under.
        var placeID: UUID?
        /// The open license a Wikimedia Commons photograph came under, and
        /// `nil` for everything published on this app.
        var license: HikePhotoLicense?
        /// How the pin was arrived at, for a photograph whose pin this app
        /// worked out.
        var evidence: PhotoMatchEvidence?
    }

    /// The photographs of `detail` still to be copied, in order, each with its
    /// stamp.
    ///
    /// Pins and files are paired *by index*, and `zip` truncates without saying
    /// so. A set whose two arrays disagree is left out, because nothing later
    /// could notice a photograph pinned to another's place. Each set is asked
    /// on its own, so a bad one costs nobody else's.
    private static func pending(
        of detail: CommunityHikeDetail,
        in copy: CommunityPhotoCopy
    ) -> [(photo: CommunityPhotoCopy.Pending, stamp: Stamp)] {
        var photos: [(photo: CommunityPhotoCopy.Pending, stamp: Stamp)] = []
        if detail.isConsistent {
            // The only photographs filed under a place: the places are the
            // author's.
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

    /// Reads a downloaded file off the main actor. `@concurrent`, because a
    /// bare `nonisolated async` function runs on its caller's executor.
    @concurrent
    private static func readFile(at url: URL) async -> Data? {
        try? Data(contentsOf: url, options: .mappedIfSafe)
    }
}
