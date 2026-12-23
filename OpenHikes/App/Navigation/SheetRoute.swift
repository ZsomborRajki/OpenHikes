//
//  SheetRoute.swift
//  OpenHikes
//

import Foundation
import OpenHikesData
import SwiftData

enum SheetRoute: Hashable {
    /// A Wikimedia Commons photograph the *Community* tab found, on its own
    /// screen: the picture, its credit, where it was taken, and *Plan a Trail
    /// Here*. Carries the photograph for the reason ``communityHike(_:)``
    /// carries a listing — it is a value with no store behind it. See
    /// ``CommonsPhotoView``.
    case commonsPhoto(CommonsPhoto)
    /// Commons photographs standing too close together on the *Community*
    /// tab's map to draw apart, as a grid whose tiles open the screen above.
    /// Newest first, the order the map drew the group by. See
    /// ``CommonsPhotoGroupView``.
    case commonsPhotos([CommonsPhoto])
    /// A published hike, before it is imported. Carries the listing rather
    /// than a `Hike` because there is no `Hike` yet — that is the whole
    /// question the screen is asking — and the listing is a `Sendable` value
    /// with no model context behind it, so nothing here can be invalidated by
    /// a store the way a pushed `Hike` can.
    case communityHike(CommunityListing)
    case hike(Hike)
    /// A place about to be added to a hike from the map's pill, at the spot
    /// the pill resolved when it was tapped. Carries the spot rather than a
    /// ``TrailPlace`` because nothing is on the hike until the hiker says
    /// *Add* — see ``HikePlaceAdder``.
    case newPlace(Hike, HikePlaceSpot)
    case offlineCountries
    /// Photographs waiting for review. Its own case rather than a payload on
    /// ``pendingSubmission(_:)``, because the two open different screens and
    /// publish different record types — the split ``CommunityReviewBatch``
    /// makes, carried through to navigation.
    case pendingPhotos(CommunityPendingPhotos)
    /// A submission waiting for review. Carries the queue entry for the reason
    /// ``communityHike(_:)`` carries a listing — there is no `Hike` and no
    /// listing either, and the value is `Sendable` with no store behind it.
    ///
    /// Reachable only from a queue that came back non-empty, which is a thing
    /// the server decides. See ``CommunityReviewQueue``.
    case pendingSubmission(CommunityPendingSubmission)
    /// One of a hike's places, on its own screen: what OpenStreetMap says
    /// about it and the photographs filed under it. Carries the hike and the
    /// place's id rather than the ``TrailPoint``, so a place removed from
    /// inside its screen doesn't invalidate the route showing it. See
    /// ``HikePlaceView``.
    case place(Hike, UUID)
    /// *Places Around Trail*: what OpenStreetMap has on and around a hike's
    /// line, on the map and in a list, to add to it. See
    /// ``HikePlacesAroundView``.
    case placesAround(Hike)
    /// *Places Nearby*: what OpenStreetMap has around a walk being recorded,
    /// in the area the map shows, to add to it. See ``HikePlacesNearbyView``.
    case placesNearby(Hike)
    case recording
    /// *Edit Route* — see ``RouteTrimView``. Pushed over the hike's own
    /// screen, and popped with it when the hike is deleted.
    case routeEdit(Hike)
    /// How a hike's line is drawn — see ``RouteStyleView``. Pushed over the
    /// hike's own screen, and popped with it when the hike is deleted.
    case routeStyle(Hike)
    /// How far the hiker has walked, summed across the library — see
    /// ``LibraryTotalsView``. Carries nothing: it is worked out on open.
    case totals
    /// The trail maker. Carries nothing: the draft it is about lives in
    /// ``TrailDraftController``, which the map writes into and this screen
    /// reads, exactly as the recording screen carries no recording.
    case trailDraft
    /// A finished walk's summary. Carries the walk, whose `hikeID` says which
    /// hike's screens it belongs under — so deleting the hike pops its
    /// summaries with it.
    case walk(HikeWalk)

    static func reopenRecording(in path: inout [Self]) {
        path = [.recording]
    }

    /// Selects the recording's hike, when there is one, and returns the path
    /// that shows its screen.
    ///
    /// Returns the path rather than taking it `inout` beside the selection:
    /// two `inout`s are written back when the call returns, in an order the
    /// caller cannot choose, and the path has to be written after the
    /// selection — see ``SheetPresentation/path``.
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
        // None of them shows a `Hike`, so none is popped by one being
        // deleted. A community preview is about a hike that is not in the
        // library at all, which is exactly the state a deletion puts one back
        // into.
        case .commonsPhoto, .commonsPhotos, .communityHike, .pendingPhotos, .pendingSubmission, .recording,
            .offlineCountries, .totals, .trailDraft:
            nil
        }
    }

    /// Whether this route is showing the given hike, or something of it.
    func shows(hikeID: UUID) -> Bool {
        self.hikeID == hikeID
    }

    /// Takes a deleted hike out of the sheet's selection and navigation stack,
    /// reporting whether the selection was the one deleted.
    ///
    /// Extracted from `MapSheet.delete(_:among:)` so a test can call the rule
    /// rather than restate it. While it lived inside that private view method
    /// the only way to cover it was to re-implement it in the test, which pins
    /// the reasoning but cannot fail when the call site drifts away from it —
    /// and the call site is the half that has a deleted hike in front of it.
    ///
    /// The path is cleared unconditionally where the selection is not: a
    /// widget deep link pushes a trail directly, so "pushed" and "selected"
    /// are not guaranteed to be the same hike.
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
    /// every screen about its draft with it, as a deleted hike's go — see
    /// ``removeHike(_:selectedHike:from:)``. The map's capsule can stop a
    /// recording with one of the walk's photographs or places open over its
    /// screen, and a screen left showing the deleted draft is a stale one.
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

    /// Whether this route is a stranger's preview, which is what
    /// ``SheetPresentation/showCommunityHike(_:)`` clears when a
    /// different trail is tapped, so one preview replaces the last rather
    /// than stacking onto it.
    ///
    /// A Commons photograph's screen counts too, and a group's grid: each is
    /// the same kind of jump from a pin on the same map, so a hike tapped over
    /// a photograph replaces it, and a photograph tapped over a hike's preview
    /// replaces that.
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

    // swiftlint:disable:next cyclomatic_complexity - one line a screen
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
