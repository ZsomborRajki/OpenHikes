//
//  CommunityMapPreview.swift
//  OpenHikes
//
//  What the map draws for the hike whose preview or review is open: its line,
//  its photographs' pins, and the dot where its chart is pointing.
//
//  ``CommunityBrowser`` holds the one there is. A screen writes it and never
//  reads it, which keeps the screen out of the map's redraws.
//
//  **A call that carries a listing is matched on it.** A screen replaced by
//  another push goes away *after* the new one appears, and a fetch can land
//  after its screen has gone. Unmatched, either would write over the new
//  preview.
//

import CoreLocation
import Foundation
import Observation
import OpenHikesData

@MainActor
@Observable
final class CommunityMapPreview {
    /// The open preview's line, once its route has loaded. `nil` until then,
    /// and the map goes on showing its faded outline.
    private(set) var route: CommunityRouteLine?
    /// The pins for the open preview's photographs, once they have arrived.
    /// Never another listing's: a page of results would be too many pictures to
    /// download.
    ///
    /// They go in the same calls that retire the line, so that no pin outlives
    /// the file behind it. See ``CommunityPreviewPhoto/fileURL``.
    private(set) var photoPins: [CommunityPreviewPhoto] = []
    /// Which photo pin the map should open the callout on, or `nil` if nothing
    /// has asked.
    private(set) var photoPinSelection: CommunityPhotoPinSelection?
    @ObservationIgnored private var nextPhotoPinSelectionToken = 0
    /// What a tap on a photo pin's picture opens, handed the photograph's file.
    @ObservationIgnored private var photoOpener: ((URL) -> Void)?
    /// Where the callouts' pictures are known to the full-screen gallery: see
    /// ``PhotoMapPinController/gallerySources``.
    @ObservationIgnored var gallerySources: PhotoGallerySources?
    /// Where the open preview's elevation chart is pointing on its route. A
    /// ``RouteHighlight``, because a finger drags it at display rate and
    /// nothing else here may wake for it. Its own, because the hike's belongs
    /// to the hiker's selected route.
    private let scrub = RouteHighlight()
    /// Which preview is open, whether or not its route has arrived.
    @ObservationIgnored private var listingID: String?

    /// The dot the map stands where the open preview's chart is pointing, and
    /// the hike whose line it stands on. `nil` until both exist: a dot needs a
    /// line under it.
    var highlight: (listing: CommunityListing, coordinate: CLLocationCoordinate2D)? {
        guard let route, let coordinate = scrub.coordinate else { return nil }
        return (route.listing, coordinate)
    }

    /// A hike's preview is on screen. Called from the screen itself, before its
    /// route has loaded.
    ///
    /// Whatever the last preview had loaded goes here and not only on its
    /// close, which arrives after this and is matched against the new hike.
    /// Otherwise the old line would stay up for good if the new route failed to
    /// load.
    func opened(_ listing: CommunityListing) {
        guard listingID != listing.id else { return }
        clear()
        listingID = listing.id
    }

    /// The open preview has its route.
    func loaded(_ coordinates: [RouteCoordinate], of listing: CommunityListing) {
        guard listingID == listing.id, coordinates.count >= 2 else { return }
        route = CommunityRouteLine(listing: listing, coordinates: coordinates, isPreviewed: true)
    }

    /// The open preview's photographs know where they were taken, and the map
    /// stands a pin on each. Apart from ``loaded(_:of:)``, because these can
    /// change while the route does not.
    /// - Parameter onOpen: What a tap on a pin's picture opens, handed the
    ///   photograph's file, or `nil` from a screen with no gallery behind its
    ///   pins.
    func photosLoaded(
        _ photos: [CommunityPreviewPhoto],
        of listing: CommunityListing,
        onOpen: ((URL) -> Void)?
    ) {
        guard listingID == listing.id else { return }
        photoPins = photos
        photoOpener = onOpen
    }

    /// Opens the preview's gallery at the photograph a pin was tapped on.
    /// Dropped when the screen has gone, or has no gallery
    /// (``CommunityPhotoReviewView``).
    ///
    /// By file, because a photograph's place in the gallery moves when
    /// contributions land ahead of it.
    func openPhoto(_ file: URL) {
        photoOpener?(file)
    }

    /// Asks the map to open a photograph's pin. By file: see
    /// ``CommunityPhotoPinSelection``.
    func selectPhotoPin(_ file: URL) {
        nextPhotoPinSelectionToken += 1
        photoPinSelection = CommunityPhotoPinSelection(file: file, token: nextPhotoPinSelectionToken)
    }

    /// The open preview's elevation chart is pointing at `coordinate`.
    func scrubbed(to coordinate: CLLocationCoordinate2D?, of listing: CommunityListing) {
        guard listingID == listing.id else { return }
        scrub.move(to: coordinate)
    }

    func closed(_ listing: CommunityListing) {
        guard listingID == listing.id else { return }
        clear()
    }

    /// Takes everything off the map: the pins point at files the screen that
    /// is leaving deletes, and a dot left behind would move onto the next
    /// hike's line.
    private func clear() {
        listingID = nil
        route = nil
        photoPins = []
        photoOpener = nil
        scrub.move(to: nil)
    }
}
