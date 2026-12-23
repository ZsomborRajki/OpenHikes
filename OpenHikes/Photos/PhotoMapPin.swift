//
//  PhotoMapPin.swift
//  OpenHikes
//
//  Which places on the trail have photographs of them, and the one photo each
//  of those places answers with.
//
//  Photos are grouped by the point they were anchored to, because two pins on
//  one coordinate leave one nobody can tap. The comparison is exact, not by
//  distance: ``PhotoTrailAnchor`` writes an anchor once, so two photos of one
//  point carry identical coordinates, and two points a stride apart are two
//  places.
//

import CoreLocation
import Foundation
import Observation
import OpenHikesData
import OrderedCollections
import SwiftUI

/// One place on the trail that has photographs of it.
nonisolated struct PhotoMapPin: Hashable, Identifiable, Sendable {
    /// The photo this pin previews, and the gallery opens at: the first
    /// anchored here in gallery order.
    let photo: HikePhoto
    /// Every photo anchored at this point, in gallery order, ``photo`` first,
    /// so paging the gallery to the second one keeps this pin's callout open.
    let photoIDs: [UUID]
    let latitude: Double
    let longitude: Double

    /// How many photos share this point, which the callout says.
    var count: Int { photoIDs.count }
    var id: UUID { photo.id }

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    /// Groups a hike's photos into the pins the map draws, in gallery order.
    /// Unanchored photos are dropped rather than pinned somewhere plausible.
    static func pins(for photos: [HikePhoto]) -> [Self] {
        var grouped: OrderedDictionary<CoordinateKey, Group> = [:]

        for candidate in photos {
            guard let anchor = candidate.coordinate,
                  CLLocationCoordinate2DIsValid(anchor) else { continue }
            let key = CoordinateKey(
                latitude: anchor.latitude,
                longitude: anchor.longitude
            )
            // Used only when the key is absent, so the first photo here stays
            // the one the pin previews.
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

    /// A coordinate that can be a dictionary key: `CLLocationCoordinate2D` is
    /// neither `Hashable` nor `Equatable`.
    private struct CoordinateKey: Hashable {
        let latitude: Double
        let longitude: Double
    }

    /// What one map point has accumulated while ``pins(for:)`` walks the
    /// gallery.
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
    /// The ones its gallery pages through, where those are more than its own: a
    /// place's gallery turns to the whole hike's. One of the others is pinned
    /// only when *Show on Map* asks for it — see
    /// ``PhotoMapPinController/select(_:)``.
    var gallery: [HikePhoto] = []

    /// Every photograph of a hike.
    static func hike(_ photos: [HikePhoto]) -> Self { Self(own: photos) }

    /// One place's photographs, among the rest of its hike's.
    static func place(_ id: UUID, _ photos: [HikePhoto], of hike: Hike) -> Self {
        Self(subject: .place(id), own: photos, gallery: hike.photos)
    }
}

/// A request that the map open one pin's callout. Tokened, because asking twice
/// for the same photograph is two requests, and the map would take the second
/// for one it has answered.
nonisolated struct PinSelection: Equatable, Sendable {
    /// The photo whose pin should open.
    let photoID: UUID
    let token: Int
}

/// The photo pins currently drawn on the map, and the way back from one of them
/// into the gallery it came from.
///
/// The map observes this directly, so a photo added or removed redraws MapKit's
/// annotations and no SwiftUI view. A screen claims the pins on appear and
/// hands the claim back on disappear, and the deepest claim is the one drawn —
/// see ``ScreenClaims``.
@Observable
final class PhotoMapPinController {
    /// Nonisolated, because a release off the main actor would trap — see
    /// ``LocationManager``'s deinit.
    nonisolated deinit { /* intentionally empty */ }

    private(set) var pins: [PhotoMapPin] = []

    /// Which pin the map should open the callout on, if any.
    private(set) var selection: PinSelection?

    /// Where the previews are decoded from. Injectable for a test.
    @ObservationIgnored let store: HikePhotoStore

    /// Where the callouts' pictures are known to the full-screen gallery, so a
    /// photograph opened from one flies out of it. Handed over by the map
    /// screen.
    @ObservationIgnored var gallerySources: PhotoGallerySources?

    /// What one screen's claim says: what it pins, and where a tap goes.
    private struct Claim {
        var photos: PhotoMapPinPhotos
        /// The pins of its own photographs, kept here so a screen being left
        /// can have them taken off the map and put back without deriving them
        /// again.
        var pins: [PhotoMapPin]
        let openPhoto: (UUID) -> Void

        init(_ photos: PhotoMapPinPhotos, openPhoto: @escaping (UUID) -> Void) {
            self.photos = photos
            pins = PhotoMapPin.pins(for: photos.own)
            self.openPhoto = openPhoto
        }
    }

    /// A photograph *Show on Map* has asked for, and what the screen it was
    /// asked from is about: `nil` until a screen claims the map, because a
    /// phone rotated under the gallery leaves no claim standing for a moment.
    private struct Shown {
        let photoID: UUID
        var subject: PhotoMapPinPhotos.Subject?
    }

    /// Every screen's claim, the deepest in force.
    @ObservationIgnored private var claims = ScreenClaims<Claim>()
    @ObservationIgnored private var shown: Shown?
    @ObservationIgnored private var nextSelectionToken = 0
    /// See ``setHostScreenPresent(_:)``.
    @ObservationIgnored private var hasHostScreen = true

    init(store: HikePhotoStore = .shared) {
        self.store = store
    }

    /// Claims the map's photo pins for a screen `depth` screens into the
    /// sheet's stack, returning the token that withdraws them. SwiftUI presents
    /// the incoming screen before it tears the outgoing one down, so a release
    /// without a token would withdraw the wrong one.
    @discardableResult func attach(
        _ photos: PhotoMapPinPhotos,
        depth: Int = 0,
        onOpen: @escaping (UUID) -> Void
    ) -> Int {
        let token = claims.attach(Claim(photos, openPhoto: onOpen), depth: depth)
        publish()
        return token
    }

    /// Redraws the pins of a screen that holds a claim, when a photo is added
    /// or deleted while it is up.
    func update(_ photos: PhotoMapPinPhotos, token: Int) {
        guard claims.update(token, { $0 = Claim(photos, openPhoto: $0.openPhoto) }) else { return }
        publish()
    }

    /// Withdraws a screen's pins, handing the map to the claim beneath, if any.
    func detach(token: Int) {
        claims.detach(token)
        publish()
    }

    /// Opens the gallery at the tapped pin's photo. A tap that arrives after
    /// the claim was handed back is dropped.
    func open(_ photoID: UUID) {
        guard hasHostScreen else { return }
        claims.active?.payload.openPhoto(photoID)
    }

    /// Asks the map to open a photo's pin.
    ///
    /// Not guarded on ``hasHostScreen``, and not cleared by ``detach(token:)``:
    /// the request can come before its pins are on the map, which holds it
    /// until one matches.
    ///
    /// A photograph the screen does not pin, but whose gallery turned to it, is
    /// pinned for as long as the screen in force is about the same thing.
    func select(_ photoID: UUID) {
        nextSelectionToken += 1
        shown = Shown(photoID: photoID, subject: claims.active?.payload.photos.subject)
        publish()
        selection = PinSelection(photoID: photoID, token: nextSelectionToken)
    }

    /// Takes the pins off the map while the sheet has no screen pushed that
    /// they could belong to. A pop's animation runs before the leaving screen's
    /// `onDisappear`, and its pins would stay tappable for all of it.
    func setHostScreenPresent(_ present: Bool) {
        guard hasHostScreen != present else { return }
        hasHostScreen = present
        publish()
    }

    /// Publishes only a genuine change, so the same pins never wake the map.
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

    /// `claim`'s own pins, and that of the photograph *Show on Map* asked for
    /// past them. Looked up in the hike's photographs as they are now, so one
    /// deleted since has no pin.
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
    ///   - controller: `nil` draws nothing.
    ///   - photos: The screen's photos. Unanchored ones get no pin.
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

/// A hike's photos as pins on the map, claimed by a whole screen: the saved
/// hike's and the recording's alike. Not by the gallery strip, which a flip to
/// *History* takes away, pins and all.
///
/// Its own zero-sized view, reading ``Hike/orderedPhotos`` in its own body:
/// that sorts, and `hike.photos` notifies on *every* write to it, so read from
/// the screen's body it would run that body for each photograph taken.
struct HikePhotoPinClaim: View {
    let hike: Hike
    var controller: PhotoMapPinController?
    var onOpen: (HikePhoto) -> Void

    /// The hike's photographs in order, sorted again only when they change,
    /// because every pass of the screen claiming the pins is a pass of this.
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
            // `onAppear` rather than a `.task`: coming back from a screen
            // pushed over this one re-appears without re-running a keyed task,
            // and the pins have to be back on the map when it does.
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
        // A screen SwiftUI appears twice without a disappear between holds one
        // claim, not two — see ``ScreenClaims``.
        if let token { controller.detach(token: token) }
        token = controller.attach(photos, depth: depth, onOpen: onOpen)
    }

    private func release() {
        guard let controller, let token else { return }
        controller.detach(token: token)
        self.token = nil
    }
}
