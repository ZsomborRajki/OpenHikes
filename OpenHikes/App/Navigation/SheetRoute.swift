//
//  SheetRoute.swift
//  OpenHikes
//

import Foundation
import OpenHikesData
import SwiftData

enum SheetRoute: Hashable {
    /// A Wikimedia Commons photograph the *Community* tab found, on its own
    /// screen. See ``CommonsPhotoView``.
    case commonsPhoto(CommonsPhoto)
    /// Commons photographs standing too close together on the *Community*
    /// tab's map to draw apart, as a grid, newest first. See
    /// ``CommonsPhotoGroupView``.
    case commonsPhotos([CommonsPhoto])
    /// A published hike, before it is imported. Carries the listing, because
    /// there is no `Hike` yet and a value cannot be invalidated by a store.
    case communityHike(CommunityListing)
    case hike(Hike)
    /// A place about to be added to a hike from the map's pill, at the spot
    /// the pill resolved when it was tapped. Nothing is on the hike until the
    /// hiker says *Add*. See ``HikePlaceAdder``.
    case newPlace(Hike, HikePlaceSpot)
    case offlineCountries
    /// Photographs waiting for review, which open a different screen from
    /// ``pendingSubmission(_:)`` and publish a different record type.
    case pendingPhotos(CommunityPendingPhotos)
    /// A submission waiting for review. Reachable only from a queue that came
    /// back non-empty, which the server decides. See ``CommunityReviewQueue``.
    case pendingSubmission(CommunityPendingSubmission)
    /// One of a hike's places, on its own screen. Carries the place's id
    /// rather than the ``TrailPoint``, so that a place removed from inside its
    /// screen does not invalidate the route showing it. See ``HikePlaceView``.
    case place(Hike, UUID)
    /// *Places Around Trail*: what OpenStreetMap has around a hike's line. See
    /// ``HikePlacesAroundView``.
    case placesAround(Hike)
    /// *Places Nearby*: what OpenStreetMap has around a walk being recorded.
    /// See ``HikePlacesNearbyView``.
    case placesNearby(Hike)
    case recording
    /// *Edit Route*. See ``RouteTrimView``.
    case routeEdit(Hike)
    /// How a hike's line is drawn. See ``RouteStyleView``.
    case routeStyle(Hike)
    /// How far the hiker has walked, summed across the library. See
    /// ``LibraryTotalsView``.
    case totals
    /// The trail maker, whose draft lives in ``TrailDraftController``.
    case trailDraft
    /// A finished walk's summary.
    case walk(HikeWalk)

    static func reopenRecording(in path: inout [Self]) {
        path = [.recording]
    }

    /// Selects the recording's hike, when there is one, and returns the path
    /// that shows its screen.
    ///
    /// Returned rather than taken `inout` beside the selection: two `inout`s
    /// are written back in an order the caller cannot choose, and the path has
    /// to be written after the selection. See ``SheetPresentation/path``.
    static func openRecording(hike: Hike?, selectedHike: inout Hike?) -> [Self] {
        if let hike {
            selectedHike = hike
        }
        var path: [Self] = []
        reopenRecording(in: &path)
        return path
    }

    /// The hike whose screen this is, or whose screens it belongs under.
    var hikeID: UUID? {
        switch self {
        case let .hike(hike), let .newPlace(hike, _), let .place(hike, _), let .placesAround(hike),
            let .placesNearby(hike), let .routeEdit(hike), let .routeStyle(hike):
            hike.id
        case let .walk(walk): walk.hikeID
        // None of them shows a `Hike`, so none is popped by one being deleted.
        case .commonsPhoto, .commonsPhotos, .communityHike, .pendingPhotos, .pendingSubmission, .recording,
            .offlineCountries, .totals, .trailDraft:
            nil
        }
    }

    func shows(hikeID: UUID) -> Bool {
        self.hikeID == hikeID
    }

    /// Takes a deleted hike out of the sheet's selection and navigation stack.
    /// The path is cleared whatever is selected, because a widget deep link
    /// can push a trail that is not.
    ///
    /// - Returns: `true` when the deleted hike was the selected one, so the
    ///   caller knows to clear the map highlight with it.
    @discardableResult static func removeHike(
        _ hikeID: UUID,
        selectedHike: inout Hike?,
        from path: inout [Self]
    ) -> Bool {
        let wasSelected = selectedHike?.id == hikeID
        if wasSelected { selectedHike = nil }
        path.removeAll { $0.shows(hikeID: hikeID) }
        return wasSelected
    }

    /// Takes a discarded recording's screen out of the navigation stack, and
    /// every screen about its draft with it: the map's capsule can stop a
    /// recording with one of its photographs or places open.
    ///
    /// - Parameter hikeID: The draft, or `nil` for a recording that never had
    ///   one, which only its own screen was about.
    /// - Returns: `true` when the draft was the selected hike, so the caller
    ///   knows to clear the map highlight with it.
    @discardableResult static func removeDiscardedRecording(
        _ hikeID: UUID?,
        selectedHike: inout Hike?,
        from path: inout [Self]
    ) -> Bool {
        path.removeAll { $0 == .recording }
        guard let hikeID else { return false }
        return removeHike(hikeID, selectedHike: &selectedHike, from: &path)
    }

    /// Whether this route is a preview opened from a pin on the *Community*
    /// tab's map. ``SheetPresentation/showCommunityHike(_:)`` clears these, so
    /// one preview replaces the last rather than stacking onto it.
    var isCommunityPreview: Bool {
        switch self {
        case .commonsPhoto, .commonsPhotos, .communityHike: true
        case .hike, .newPlace, .pendingPhotos, .pendingSubmission, .place, .placesAround, .placesNearby,
            .recording, .routeEdit, .routeStyle, .offlineCountries, .totals, .trailDraft, .walk:
            false
        }
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.identity == rhs.identity
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(identity)
    }
}

private extension SheetRoute {
    /// What makes two routes the same screen. A listing or a queue entry
    /// counts by its record name and a photograph by its Commons page: the
    /// rest of each is a copy that can change while the screen is up.
    ///
    /// A hike counts as the object it is, and a walk by its row, which two
    /// contexts can each hold an object of. Neither counts by a column:
    /// `NavigationStack` compares and hashes this while it pops a deleted
    /// hike's screens, and one SwiftData decodes traps off a detached row.
    enum Identity: Hashable {
        case commonsPhoto(URL)
        case commonsPhotos([URL])
        case communityHike(String)
        case hike(Hike)
        case newPlace(Hike, HikePlaceSpot)
        case offlineCountries
        case pendingPhotos(String)
        case pendingSubmission(String)
        case place(Hike, UUID)
        case placesAround(Hike)
        case placesNearby(Hike)
        case recording
        case routeEdit(Hike)
        case routeStyle(Hike)
        case totals
        case trailDraft
        case walk(PersistentIdentifier)
    }

    var identity: Identity {
        switch self {
        case let .commonsPhoto(photo): .commonsPhoto(photo.credit.license.sourceURL)
        case let .commonsPhotos(photos): .commonsPhotos(photos.map(\.credit.license.sourceURL))
        case let .communityHike(listing): .communityHike(listing.id)
        case let .hike(hike): .hike(hike)
        case let .newPlace(hike, spot): .newPlace(hike, spot)
        case .offlineCountries: .offlineCountries
        case let .pendingPhotos(pending): .pendingPhotos(pending.id)
        case let .pendingSubmission(pending): .pendingSubmission(pending.id)
        case let .place(hike, placeID): .place(hike, placeID)
        case let .placesAround(hike): .placesAround(hike)
        case let .placesNearby(hike): .placesNearby(hike)
        case .recording: .recording
        case let .routeEdit(hike): .routeEdit(hike)
        case let .routeStyle(hike): .routeStyle(hike)
        case .totals: .totals
        case .trailDraft: .trailDraft
        case let .walk(walk): .walk(walk.persistentModelID)
        }
    }
}
