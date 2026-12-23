//
//  PhotoCaptureController.swift
//  OpenHikes
//
//  What a photo taken right now would be attached to, and the requests the
//  map's camera pill raises.
//
//  The pill is on the map and the hike it photographs is in the sheet's
//  navigation stack. So the screens attach themselves here and the map observes
//  only what it draws, and the root view depends on neither.
//
//  The anchor is a closure, read once per photo. Published as a value it would
//  put a scrub, or every accepted fix, through whatever observes this object.
//

import CoreLocation
import Foundation
import Observation
import OpenHikesData

@Observable
final class PhotoCaptureController {
    /// Nonisolated, because a release off the main actor would trap — see
    /// ``LocationManager``'s deinit.
    nonisolated deinit { /* intentionally empty */ }

    /// Where on the trail a photo goes, given the moment the camera says its
    /// shutter fired, or `nil` when it said nothing readable or the photo came
    /// from the picker.
    ///
    /// The recording screen needs that moment: the walk goes on while the
    /// camera's review screen is up, so where the hiker is at the hand-over is
    /// not where the picture was taken. A place's screen and a hike's ignore
    /// it. The place is what the photo is of, and an elevation graph keeps no
    /// history to look the shutter up in.
    typealias Anchor = (_ shutter: Date?) -> CLLocationCoordinate2D?

    /// The screen a photo taken now would be filed under, and where on the
    /// trail it would be pinned.
    struct Subject {
        let hike: Hike
        /// The place a photo taken now is *of*, while that place's own screen
        /// offers the pill — see ``HikePhoto/placeID``. `nil` files it under
        /// the walk as a whole.
        let placeID: UUID?
        /// `nil` means the photo joins the gallery without a place on the map.
        let anchor: Anchor
        /// Where a place added from the pill would stand. `nil` for a screen
        /// that does not offer one, as a place's own does not. See
        /// ``HikePlaceAdder``.
        let placeAnchor: (() -> CLLocationCoordinate2D?)?
        /// What the pill's *Add Place* does instead, for the recording screen,
        /// which asks what is mapped where the hiker stands first — see
        /// ``RecordingPlaceSheet``.
        var placeRequest: (() -> Void)?
    }

    /// Where the pill's *Add Place* would put a place, resolved at the tap.
    struct PlaceSpot {
        let hike: Hike
        let coordinate: CLLocationCoordinate2D
    }

    struct Filing {
        let hike: Hike
        let coordinate: CLLocationCoordinate2D?
        let placeID: UUID?
    }

    /// Whether the camera pill belongs on the map. Observed directly by
    /// ``MapView/Coordinator``, so it never re-renders a SwiftUI view.
    private(set) var isAvailable = false
    /// Whether the pill also offers *Add Place*: see ``Subject/placeAnchor``
    /// and ``Subject/placeRequest``.
    private(set) var canAddPlace = false

    /// One-shot requests: a token whose *change* is the message.
    private(set) var cameraRequest = 0
    private(set) var libraryRequest = 0
    /// *Add Place* pushes a screen, so it is a feed rather than a token
    /// observed with `onChange`, for the reason ``EventFeed`` gives.
    private let placeFeed = EventFeed<Void>()

    /// Every screen's claim, the deepest in force — see ``ScreenClaims``.
    @ObservationIgnored private var claims = ScreenClaims<Subject>()
    var subject: Subject? { claims.active?.payload }
    /// The one library import in flight, held so it can be cancelled.
    @ObservationIgnored private var importTask: Task<Void, Never>?
    @ObservationIgnored private var importToken = 0
    /// Whether the sheet still has a screen pushed that a photo could be filed
    /// under. See ``setHostScreenPresent(_:)``.
    @ObservationIgnored private var hasHostScreen = true

    /// Offers the camera pill for `hike` from a screen `depth` screens into the
    /// sheet's stack, and returns the token that withdraws it. A token rather
    /// than the hike, because SwiftUI presents the incoming screen before it
    /// tears the outgoing one down, and the two can be about one hike: stopping
    /// a recording lands on its detail screen.
    @discardableResult func attach(
        to hike: Hike,
        place placeID: UUID? = nil,
        placeAnchor: (() -> CLLocationCoordinate2D?)? = nil,
        placeRequest: (() -> Void)? = nil,
        depth: Int = 0,
        anchor: @escaping Anchor
    ) -> Int {
        let token = claims.attach(
            Subject(
                hike: hike,
                placeID: placeID,
                anchor: anchor,
                placeAnchor: placeAnchor,
                placeRequest: placeRequest
            ),
            depth: depth
        )
        refreshAvailability()
        return token
    }

    /// Withdraws a screen's claim, handing the pill to the claim beneath, if
    /// any.
    func detach(token: Int) {
        claims.detach(token)
        refreshAvailability()
    }

    /// Withdraws the pill while the sheet has no screen pushed that could
    /// receive a photo. The claim comes too late for that: SwiftUI calls the
    /// leaving screen's `onDisappear` after the pop's animation, and a picker
    /// opened from the pill meanwhile has nothing to file into.
    ///
    /// Written by ``MapSheet`` as a function of its navigation path, not as a
    /// pop event, so an abandoned back-swipe puts the pill back.
    func setHostScreenPresent(_ present: Bool) {
        guard hasHostScreen != present else { return }
        hasHostScreen = present
        if !present { cancelLibraryImport() }
        refreshAvailability()
    }

    /// Runs a library import as *the* import, cancelling whichever one was
    /// still working: two loops appending to one hike interleave their photos,
    /// and a second pick is the newer answer.
    ///
    /// Held here rather than in the root view's `@State`, where writing the
    /// handle would run that view's body.
    func runLibraryImport(_ body: @escaping @MainActor () async -> Void) {
        importTask?.cancel()
        importToken &+= 1
        let token = importToken
        importTask = Task { [weak self] in
            await body()
            guard let self, importToken == token else { return }
            importTask = nil
        }
    }

    /// Stops an import that no longer has anywhere to land. Driven by
    /// ``setHostScreenPresent(_:)`` and not by ``detach(token:)``, because a
    /// detach is routinely transient: pushing the photo viewer over a hike
    /// releases and re-claims the same walk.
    func cancelLibraryImport() {
        importTask?.cancel()
        importTask = nil
    }

    /// Both requests are refused when the pill isn't available, so a tap that
    /// races its withdrawal cannot open a picker with nothing behind it.
    func requestCamera() {
        guard isAvailable else { return }
        cameraRequest &+= 1
    }

    func requestLibrary() {
        guard isAvailable else { return }
        libraryRequest &+= 1
    }

    /// Refused like the two above, and also while the screen has nowhere to put
    /// a place. Handed to a screen that adds places its own way, and otherwise
    /// to the root view.
    func requestPlace() {
        guard canAddPlace else { return }
        if let placeRequest = subject?.placeRequest {
            placeRequest()
        } else {
            placeFeed.send(())
        }
    }

    /// The *Add Place* requests made from now on, for one reader.
    func placeRequests() -> AsyncStream<Void> {
        placeFeed.events()
    }

    /// The same requests, for a reader of several feeds — see
    /// ``EventFeed/events(into:as:)``.
    func placeRequests<Merged: Sendable>(
        into continuation: AsyncStream<Merged>.Continuation,
        as request: Merged
    ) -> @Sendable () -> Void {
        placeFeed.events(into: continuation) { _ in request }
    }

    private func refreshAvailability() {
        let available = subject != nil && hasHostScreen
        if isAvailable != available { isAvailable = available }
        let addsPlaces = available && (subject?.placeAnchor != nil || subject?.placeRequest != nil)
        if canAddPlace != addsPlaces { canAddPlace = addsPlaces }
    }

    /// The hike a place added now belongs to, and where it would stand, read
    /// once at the tap. `nil` when the pill offers no *Add Place*, or the
    /// screen cannot say where yet.
    func placeSpot() -> PlaceSpot? {
        guard canAddPlace, let subject, let coordinate = subject.placeAnchor?() else { return nil }
        return PlaceSpot(hike: subject.hike, coordinate: coordinate)
    }

    /// The hike a photo taken now belongs to, and where to pin it. Resolved
    /// together, or a photo could be pinned to a trail it isn't of.
    ///
    /// - Parameter shutter: When the camera says the picture was taken. `nil`
    ///   for a library pick, whose own time and position
    ///   ``PickedPhotoPlacement`` weighs, with this anchor only as its
    ///   fallback.
    func currentSubject(shutter: Date? = nil) -> Filing? {
        guard let subject else { return nil }
        return Filing(hike: subject.hike, coordinate: subject.anchor(shutter), placeID: subject.placeID)
    }
}
