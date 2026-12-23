//
//  HikePlaceAdderSessionTests.swift
//  OpenHikesTests
//
//  What *Add Place*'s form holds, kept apart from the view a turn of the
//  phone replaces: a frame off the camera waits in it until *Add*, can be
//  taken back out, and reaches the form whichever host is drawing it.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import Testing
#if canImport(UIKit)
import UIKit
#endif

@MainActor
@Suite("Add Place's held form")
struct HikePlaceAdderSessionTests {
    /// A frame the way the camera hands one over, landscape like the one in
    /// the report. `nil` off UIKit, where there is no camera path to test.
    nonisolated private static func frame() -> CapturedFrame? {
        #if canImport(UIKit)
        let size = CGSize(width: 64, height: 48)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
        return CapturedFrame(image: image)
        #else
        return nil
        #endif
    }

    /// The same picture as a picker hands one over: encoded bytes.
    nonisolated private static func jpeg() -> Data? {
        #if canImport(UIKit)
        frame()?.image.jpegData(compressionQuality: 0.8)
        #else
        nil
        #endif
    }

    @Test("a frame off the camera is held with its thumbnail, and Add waits while it is read")
    func capturedFrameIsHeld() async throws {
        let frame = try #require(Self.frame())
        let session = HikePlaceAdderSession()

        let staging = session.stage(frame)
        #expect(session.stagingCount == 1, "Add waits for a frame still being read")
        await staging.value

        #expect(session.stagingCount == 0)
        #expect(session.photos.count == 1)
        let held = try #require(session.photos.first)
        #expect(held.thumbnail != nil)
        guard case .captured = held.source else {
            Issue.record("a frame off the camera is held as a capture, to be filed as one")
            return
        }
    }

    @Test("a picked picture is held with its library identity, and one that cannot be read is reported")
    func pickedPicturesAreHeldOrReported() async throws {
        let jpeg = try #require(Self.jpeg())
        let session = HikePlaceAdderSession()

        await session.stage(picks: [
            .init(assetLocalIdentifier: "asset-7") { jpeg },
            .init(assetLocalIdentifier: "asset-8") { nil },
        ]).value

        #expect(session.stagingCount == 0)
        #expect(session.capture.failure == .importFailed, "the picture that could not be read is said")
        #expect(session.photos.count == 1, "and the one that could is held")
        let held = try #require(session.photos.first)
        #expect(held.thumbnail != nil)
        guard case let .picked(data, identifier) = held.source else {
            Issue.record("a picked picture is held as a pick, to be filed as one")
            return
        }
        #expect(data == jpeg)
        #expect(identifier == "asset-7")
    }

    @Test("a held photograph is taken back out, and the rest keep their order")
    func heldPhotographIsRemoved() async throws {
        let frame = try #require(Self.frame())
        let session = HikePlaceAdderSession()
        for _ in 0..<3 {
            await session.stage(frame).value
        }
        let held = session.photos.map(\.id)

        session.remove(held[1])

        #expect(session.photos.map(\.id) == [held[0], held[2]])
    }

    /// A turn replaces the form while the camera it presented is up. Whatever
    /// that camera hands back reaches the form the new host draws, because
    /// both forms are handed the same session — and the new form presents
    /// the camera again.
    @Test("a picture from a camera opened before a turn reaches the form the new host draws")
    func pictureOutlivesTheFormThatOpenedTheCamera() async throws {
        let frame = try #require(Self.frame())
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let route = SheetRoute.newPlace(hike, HikePlaceSpot(CLLocationCoordinate2D(latitude: 47.6, longitude: 12.9)))
        let presentation = SheetPresentation()
        presentation.path = [.recording, route]
        let opener = presentation.session(for: route) { HikePlaceAdderSession() }
        opener.draft.name = "Lookout"
        opener.capture.showCamera = true

        presentation.layout = .sidePanel
        let shown = presentation.session(for: route) { HikePlaceAdderSession() }
        #expect(shown.capture.showCamera, "the new form presents the camera again")
        await opener.stage(frame).value

        #expect(shown.photos.count == 1, "the picture is in the strip the new form draws")
        #expect(shown.draft.name == "Lookout")
    }
}
