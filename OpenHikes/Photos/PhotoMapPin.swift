//
//  PhotoMapPin.swift
//  OpenHikes
//
//  Which places on the trail have photographs of them, and the one photo each
//  of those places answers with.
//
//  A hike's gallery is a list; the map is not. Two pictures taken from the
//  same bend are one place, and drawing them as two pins stacked on the same
//  coordinate would give the user a target they cannot aim at and a second pin
//  they can never see. So the photos are grouped by the point they were
//  anchored to, and a point speaks for itself with its first photo — first in
//  ``Hike/orderedPhotos``, which is the order the strip and the viewer already
//  page through, so "the first one here" means the same thing on the map as it
//  does in the gallery.
//
//  Grouping is on the stored coordinate exactly. That is not a fuzzy
//  proximity test and is deliberately not one: an anchor is written once, by
//  ``PhotoTrailAnchor``, from a position on the elevation graph, and is never
//  re-derived — so two photos pinned to the same point carry bit-identical
//  coordinates, and two pinned to different points are different places even
//  when they are a stride apart.
//

import CoreLocation
import Foundation
import Observation
import OpenHikesData
import OrderedCollections
import SwiftUI

/// One place on the trail that has photographs of it.
nonisolated struct PhotoMapPin: Hashable, Identifiable, Sendable {
    /// The photo this pin previews, and the one the gallery opens at when the
    /// pin is tapped: the first anchored here in gallery order.
    let photo: HikePhoto
    /// Every photo anchored at this point, in gallery order, ``photo`` first.
    ///
    /// What lets the gallery open this pin for the second photograph taken
    /// from the same bend as well as for the first: paging through them with
    /// the map in view should keep the one callout open rather than close it
    /// for a photo that has no pin of its own.
    let photoIDs: [UUID]
    let latitude: Double
    let longitude: Double

    /// How many photos share this point, counting ``photo``. Only ever used to
    /// say so in the callout — the pin still opens the first one.
    var count: Int { photoIDs.count }
    var id: UUID { photo.id }

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    /// Groups a hike's photos into the pins the map draws, in gallery order.
    ///
    /// Unanchored photos are dropped rather than pinned somewhere plausible:
    /// a photo with no place on the trail is still a photo of the walk, and
    /// ``PhotoTrailAnchor`` is where that distinction is argued.
    static func pins(for photos: [HikePhoto]) -> [Self] {
        var grouped: OrderedDictionary<CoordinateKey, Group> = [:]

        for candidate in photos {
            guard let anchor = candidate.coordinate,
                  CLLocationCoordinate2DIsValid(anchor) else { continue }
            let key = CoordinateKey(
                latitude: anchor.latitude,
                longitude: anchor.longitude
            )
            // `candidate` is the seed only when the key is absent, so the
            // first photo anchored here stays the one the pin previews.
            grouped[key, default: Group(photo: candidate)].photoIDs.append(candidate.id)
        }

        return grouped.map { key, group in
            Self(
                photo: group.photo,
                photoIDs: group.photoIDs,
                latitude: key.latitude,
                longitude: key.longitude
            )
        }
    }

    /// A coordinate that can be a dictionary key. `CLLocationCoordinate2D` is
    /// neither `Hashable` nor `Equatable`, which is the same gap
    /// ``RouteHighlight/move(to:)`` compares around by hand.
    private struct CoordinateKey: Hashable {
        let latitude: Double
        let longitude: Double
    }

    /// What one map point has accumulated while ``pins(for:)`` walks the
    /// gallery. Named rather than an anonymous tuple so it matches the other
    /// `OrderedDictionary` values in the app and can grow a field without
    /// every use site changing shape.
    private struct Group {
        let photo: HikePhoto
        var photoIDs: [UUID] = []
    }
}

/// The photographs a screen puts on the map.
nonisolated struct PhotoMapPinPhotos: Equatable, Sendable {
    /// What a screen's photographs are of.
    enum Subject: Equatable, Sendable {
        case hike
        case place(UUID)
    }

    var subject = Subject.hike
    /// The ones pinned for as long as the screen is up, in gallery order.
    var own: [HikePhoto]
    /// The ones its gallery pages through, where those are more than its own:
    /// a place's opens on the place's photographs and turns to the whole
    /// hike's. One of the others is pinned only when *Show on Map* asks for
    /// it — see ``PhotoMapPinController/select(_:)``.
    var gallery: [HikePhoto] = []

    /// Every photograph of a hike.
    static func hike(_ photos: [HikePhoto]) -> Self { Self(own: photos) }

    /// One place's photographs, among the rest of its hike's.
    static func place(_ id: UUID, _ photos: [HikePhoto], of hike: Hike) -> Self {
        Self(subject: .place(id), own: photos, gallery: hike.photos)
    }
}

/// A request that the map open one pin's callout.
///
/// Tokened rather than compared by photo: asking twice for the same photograph
/// is two requests, and without the token the second would look to the map like
/// the one it has already answered — which is exactly the case a hiker hits by
/// pressing *Show on map*, dismissing the callout and pressing it again.
nonisolated struct PinSelection: Equatable, Sendable {
    /// The photo whose pin should open.
    let photoID: UUID
    let token: Int
}

/// The photo pins currently drawn on the map, and the way back from one of
/// them into the gallery it came from.
///
/// A reference type for the reason ``PhotoCaptureController`` is one: the pins
/// are drawn by MapKit, the photos live on a screen two pushes into the sheet,
/// and the map observes this object directly rather than being handed the list
/// through a SwiftUI body. A screen claims the pins on appear and hands the
/// claim back on disappear, so there is never a set of pins pointing at a hike
/// that is no longer open.
@Observable
final class PhotoMapPinController {
    /// Non-isolated so releasing the last reference never requires proving
    /// we're on the main actor — see ``LocationManager``'s deinit for why.
    nonisolated deinit { /* intentionally empty */ }

    /// Observed directly by ``MapView/Coordinator``, so adding or removing a
    /// photo redraws MapKit's annotations and no SwiftUI view.
    private(set) var pins: [PhotoMapPin] = []

    /// Which pin the map should open the callout on, or `nil` if nothing has
    /// asked. Observed alongside ``pins``.
    private(set) var selection: PinSelection?

    /// Where the previews are decoded from. Injectable so a test can point the
    /// pins at its own sandbox rather than at the app's photo directory.
    @ObservationIgnored let store: HikePhotoStore

    /// Where the callouts' pictures are known to the full-screen gallery, so a
    /// photograph opened from one flies out of it. Handed over by the map
    /// screen, which holds the gallery; `nil` without one.
    @ObservationIgnored var gallerySources: PhotoGallerySources?

    /// What one screen's claim says: what it pins, and where a tap goes.
    private struct Claim {
        var photos: PhotoMapPinPhotos
        /// The pins of its own photographs, kept apart from
        /// ``PhotoMapPinController/pins`` so a screen that is being navigated
        /// away from can have them taken off the map and put back without
        /// re-deriving them.
        var pins: [PhotoMapPin]
        let openPhoto: (UUID) -> Void

        init(_ photos: PhotoMapPinPhotos, openPhoto: @escaping (UUID) -> Void) {
            self.photos = photos
            pins = PhotoMapPin.pins(for: photos.own)
            self.openPhoto = openPhoto
        }
    }

    /// A photograph *Show on Map* has asked for, and what the screen it was
    /// asked from is about: `nil` until a screen claims the map, when a phone
    /// turned under the gallery has left no claim standing for a moment.
    private struct Shown {
        let photoID: UUID
        var subject: PhotoMapPinPhotos.Subject?
    }

    /// Every screen's claim, the deepest in force — see ``ScreenClaims``.
    @ObservationIgnored private var claims = ScreenClaims<Claim>()
    @ObservationIgnored private var shown: Shown?
    @ObservationIgnored private var nextSelectionToken = 0
    /// See ``setHostScreenPresent(_:)``.
    @ObservationIgnored private var hasHostScreen = true

    init(store: HikePhotoStore = .shared) {
        self.store = store
    }

    /// Claims the map's photo pins for a screen, returning the token that has
    /// to be handed back to withdraw them.
    ///
    /// Tokened for the reason ``PhotoCaptureController/attach(to:anchor:)`` is:
    /// SwiftUI presents the incoming screen before it tears the outgoing one
    /// down, so a release checked against anything else would cancel the
    /// screen that had already replaced it.
    ///
    /// `depth` is how deep in the sheet's stack the screen is, and the
    /// deepest claim is the one drawn — see ``ScreenClaims``.
    @discardableResult func attach(
        _ photos: PhotoMapPinPhotos,
        depth: Int = 0,
        onOpen: @escaping (UUID) -> Void
    ) -> Int {
        let token = claims.attach(Claim(photos, openPhoto: onOpen), depth: depth)
        publish()
        return token
    }

    /// Redraws the pins of a screen that holds a claim — a photo taken,
    /// imported or deleted while it is up.
    func update(_ photos: PhotoMapPinPhotos, token: Int) {
        guard claims.update(token, { $0 = Claim(photos, openPhoto: $0.openPhoto) }) else { return }
        publish()
    }

    /// Withdraws a screen's pins, handing the map to the claim beneath, if
    /// any.
    func detach(token: Int) {
        claims.detach(token)
        publish()
    }

    /// Opens the gallery at the tapped pin's photo, if a screen is still
    /// listening. A tap that arrives after the claim was handed back is
    /// dropped rather than pushed onto whatever is on screen now.
    func open(_ photoID: UUID) {
        guard hasHostScreen else { return }
        claims.active?.payload.openPhoto(photoID)
    }

    /// Asks the map to open a photo's pin, so a hiker sent to the map from the
    /// gallery arrives at a callout rather than at a marker they have to find
    /// and tap.
    ///
    /// Deliberately not guarded on ``hasHostScreen``, and deliberately not
    /// cleared by ``detach(token:)``: a request asked for in the moment before
    /// its pins are on the map has to outlive that to be applied when they
    /// arrive. The map holds it until a pin matches, which is what makes the
    /// order of the two safe.
    ///
    /// A photograph the screen does not pin, but whose gallery turned to it,
    /// is pinned for as long as that screen is about the same thing. After
    /// that both the pin and the request go, so neither turns up on a screen
    /// the hiker did not ask from.
    func select(_ photoID: UUID) {
        nextSelectionToken += 1
        shown = Shown(photoID: photoID, subject: claims.active?.payload.photos.subject)
        publish()
        selection = PinSelection(photoID: photoID, token: nextSelectionToken)
    }

    /// Takes the pins off the map for as long as the sheet has no screen
    /// pushed that they could belong to, for the reason
    /// ``PhotoCaptureController/setHostScreenPresent(_:)`` exists: a pop
    /// animation runs before the leaving screen's `onDisappear`, so pins for a
    /// hike the user has navigated out of otherwise stay on the map — and stay
    /// tappable — for the whole of the transition.
    func setHostScreenPresent(_ present: Bool) {
        guard hasHostScreen != present else { return }
        hasHostScreen = present
        publish()
    }

    /// Publishes only a genuine change, so a redraw that produces the same
    /// pins never wakes the map — the same guard, for the same reason, as
    /// ``RouteHighlight/move(to:)``.
    private func publish() {
        let claim = claims.active?.payload
        forgetShown(unlessFrom: claim)
        let visible = hasHostScreen ? claim.map { pins(of: $0) } ?? [] : []
        guard visible != pins else { return }
        pins = visible
    }

    /// Lets go of the photograph shown on the map once the screen in force is
    /// about something other than the one it was asked from.
    private func forgetShown(unlessFrom claim: Claim?) {
        guard let subject = claim?.photos.subject, shown != nil else { return }
        if shown?.subject == nil { shown?.subject = subject }
        guard shown?.subject != subject else { return }
        shown = nil
        selection = nil
    }

    /// `claim`'s own pins, and the one of the photograph *Show on Map* asked
    /// for where its gallery turned past them. Looked up in the hike's
    /// photographs as they are now, so one deleted since has no pin.
    private func pins(of claim: Claim) -> [PhotoMapPin] {
        guard let shown,
              !claim.photos.own.contains(where: { $0.id == shown.photoID }),
              let photo = claim.photos.gallery.first(where: { $0.id == shown.photoID })
        else { return claim.pins }
        return PhotoMapPin.pins(for: (claim.photos.own + [photo]).inGalleryOrder())
    }
}

extension View {
    /// Draws this screen's photos as pins on the map for as long as it is up,
    /// and opens the gallery when one of them is tapped.
    ///
    /// - Parameters:
    ///   - controller: `nil` draws nothing, which is what a preview or a test
    ///     that doesn't care about the map passes.
    ///   - photos: The screen's photos. Unanchored ones are filtered out by
    ///     ``PhotoMapPin/pins(for:)``.
    ///   - onOpen: Handed the id of the photo a tapped pin speaks for.
    func photoMapPins(
        _ controller: PhotoMapPinController?,
        photos: PhotoMapPinPhotos,
        onOpen: @escaping (UUID) -> Void
    ) -> some View {
        modifier(
            PhotoMapPinsModifier(controller: controller, photos: photos, onOpen: onOpen)
        )
    }
}

/// A hike's photos, as pins on the map, claimed by a whole screen — the
/// saved hike's detail and the recording screen alike.
///
/// Not by the gallery strip that shows them. The strip is only drawn on the
/// detail screen's *Details* face, and a claim made from there was withdrawn
/// by flipping to *History*: the pins went with the strip. Hung off the
/// screen's container instead, where the segment switch never reaches.
/// Deleting the last photo still clears its pin: the photos change to none,
/// and ``PhotoMapPinController/update(_:token:)`` publishes that like any
/// other change.
///
/// Its own view, and reading ``Hike/orderedPhotos`` in its own body, because
/// that is a full sort behind a computed property and `hike.photos` is a
/// `@Model` relationship that notifies on *every* write to it. Read from the
/// hosting screen's body instead, both would land there — a sort per body
/// pass, and a body pass per photograph taken, across the whole of a six-hour
/// walk, to produce the same handful of pins every time.
///
/// It is **not** true, and used to be claimed here, that the recording
/// screen's body re-runs on every accepted fix. `HikeRecorder.stats` is a
/// `let` holding a stable ``RecordingStats``, and `@Observable` instruments
/// `var`s only, so reading it registers the reference and nothing in it: the
/// per-fix readers are ``RecordingStatsSection`` and the trail line under the
/// card's title, which are the boundaries, and that screen's own observable
/// inputs are `phase` and `currentHike`, both of which move a handful of
/// times a session. The note is worth keeping as a correction because the
/// wrong version made a per-fix body pass on that screen sound like the
/// expected cost.
///
/// It draws nothing itself. The pins are MapKit annotations published through
/// ``PhotoMapPinController``; this exists only to own the claim, which is why
/// it is a zero-sized background rather than anything on the screen.
struct HikePhotoPinClaim: View {
    let hike: Hike
    var controller: PhotoMapPinController?
    var onOpen: (HikePhoto) -> Void

    /// The hike's photographs in order, sorted again only when they or their
    /// times change: `onOpen` is a closure, so every pass of the screen
    /// claiming the pins is a pass of this — see ``OrderedHikePhotos``.
    @State private var ordering = OrderedHikePhotos()

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .photoMapPins(controller, photos: .hike(ordering.photos(of: hike))) { photoID in
                guard let photo = hike.photos.first(where: { $0.id == photoID }) else { return }
                onOpen(photo)
            }
    }
}

private struct PhotoMapPinsModifier: ViewModifier {
    let controller: PhotoMapPinController?
    let photos: PhotoMapPinPhotos
    let onOpen: (UUID) -> Void

    @State private var token: Int?
    @Environment(\.sheetDepth) private var depth

    func body(content: Content) -> some View {
        content
            // `onAppear`/`onDisappear` rather than a `.task`, and for the same
            // reason ``PhotoCaptureSubject`` uses them: coming back from a
            // screen pushed over this one re-appears without re-running a
            // keyed task, and the pins have to be back on the map when it
            // does.
            .onAppear { claim() }
            .onDisappear { release() }
            .onChange(of: photos) { _, updated in
                guard let controller, let token else {
                    claim()
                    return
                }
                controller.update(updated, token: token)
            }
    }

    private func claim() {
        guard let controller else { return }
        // A screen SwiftUI appears twice without a disappear between holds
        // one claim, not two — see ``ScreenClaims``.
        if let token { controller.detach(token: token) }
        token = controller.attach(photos, depth: depth, onOpen: onOpen)
    }

    private func release() {
        guard let controller, let token else { return }
        controller.detach(token: token)
        self.token = nil
    }
}
