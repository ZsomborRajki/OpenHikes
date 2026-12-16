//
//  PhotoMapPinPlaceTests.swift
//  OpenHikesTests
//
//  *Show on Map* from a place, whose gallery pages through the whole hike
//  while its screen pins only the place's own photographs. The one that was
//  asked for has to have a pin there and then, and neither it nor the request
//  may turn up later, on a screen nobody asked from.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import Testing

@MainActor
@Suite("Photo map pins of a place")
struct PhotoMapPinPlaceTests {
    private static let start = Date(timeIntervalSince1970: 1_700_000_000)
    private static let place = UUID()

    private static let own = photo(latitude: 47.63, offset: 60)
    private static let earlier = photo(latitude: 47.64, offset: 0)
    private static let later = photo(latitude: 47.65, offset: 120)

    private let controller = PhotoMapPinController()

    @Test("a place pins its own photographs, and not the others its gallery turns to")
    func pinsItsOwn() {
        claim()
        #expect(controller.pins.map(\.id) == [Self.own.id])
    }

    @Test("a photograph taken elsewhere has its pin as soon as the map is asked for it")
    func pinsTheOneAskedFor() {
        claim()

        controller.select(Self.later.id)

        #expect(controller.pins.map(\.id) == [Self.own.id, Self.later.id])
        #expect(controller.selection?.photoID == Self.later.id)

        controller.select(Self.earlier.id)
        #expect(controller.pins.map(\.id) == [Self.earlier.id, Self.own.id], "one at a time, in gallery order")

        controller.select(Self.own.id)
        #expect(controller.pins.map(\.id) == [Self.own.id])
    }

    @Test("a tap on that pin opens the gallery the place's screen does")
    func opensTheOneAskedFor() {
        var opened: [UUID] = []
        controller.attach(Self.photos()) { opened.append($0) }
        controller.select(Self.later.id)

        controller.open(Self.later.id)

        #expect(opened == [Self.later.id])
    }

    @Test("a photograph deleted from the hike leaves the map with it")
    func leavesWhenDeleted() {
        let token = claim()
        controller.select(Self.later.id)

        controller.update(Self.photos(gallery: [Self.earlier, Self.own]), token: token)

        #expect(controller.pins.map(\.id) == [Self.own.id])
    }

    @Test("going back to the hike, or on to another place, forgets what was asked")
    func forgotByAnotherScreen() {
        let hike = controller.attach(.hike([Self.earlier, Self.own]), depth: 1) { _ in /* unused */ }
        let token = claim(depth: 2)
        controller.select(Self.later.id)

        controller.detach(token: token)

        #expect(controller.pins.map(\.id) == [Self.earlier.id, Self.own.id])
        #expect(controller.selection == nil, "the request would open a pin nobody asked for here")

        controller.detach(token: hike)
        claim(depth: 2)
        #expect(controller.pins.map(\.id) == [Self.own.id], "nor is it there on coming back to the place")
    }

    /// The card over *Places Around Trail* moves from one place to the next
    /// without a claim of its own for each.
    @Test("a card moved on to another place forgets what was asked")
    func forgotByTheCardMovingOn() {
        let token = claim()
        controller.select(Self.later.id)

        controller.update(Self.photos(of: UUID(), own: []), token: token)

        #expect(controller.pins.isEmpty)
        #expect(controller.selection == nil)
    }

    /// A phone turned builds the screen again in the other host, and either
    /// one may say its piece first.
    @Test("a phone turned keeps the pin that was asked for", arguments: [true, false])
    func survivesATurn(newHostFirst: Bool) {
        let old = claim()
        controller.select(Self.later.id)

        if !newHostFirst { controller.detach(token: old) }
        claim()
        if newHostFirst { controller.detach(token: old) }

        #expect(controller.pins.map(\.id) == [Self.own.id, Self.later.id])
        #expect(controller.selection?.photoID == Self.later.id)
    }

    /// The button can be pressed in the moment between the two.
    @Test("a photograph asked for with no screen claiming the map belongs to the next that does")
    func askedForBetweenHosts() {
        let old = claim()
        controller.detach(token: old)
        controller.select(Self.later.id)

        let token = claim()
        #expect(controller.pins.map(\.id) == [Self.own.id, Self.later.id])

        controller.update(Self.photos(of: UUID(), own: []), token: token)
        #expect(controller.pins.isEmpty)
    }

    // MARK: - Support

    @discardableResult private func claim(depth: Int = 0) -> Int {
        controller.attach(Self.photos(), depth: depth) { _ in /* unused */ }
    }

    private static func photos(
        of place: UUID = place,
        own: [HikePhoto] = [own],
        gallery: [HikePhoto] = [later, own, earlier]
    ) -> PhotoMapPinPhotos {
        PhotoMapPinPhotos(subject: .place(place), own: own, gallery: gallery)
    }

    private static func photo(latitude: Double, offset: TimeInterval) -> HikePhoto {
        HikePhoto(
            capturedAt: start.addingTimeInterval(offset),
            coordinate: CLLocationCoordinate2D(latitude: latitude, longitude: 12.88)
        )
    }
}
