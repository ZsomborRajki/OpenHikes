//
//  SheetPhotoGalleryTests.swift
//  OpenHikesTests
//
//  The full-screen gallery and the sheet under it. The gallery used to be a
//  screen of the sheet's own, which raised it, stacked two more *Back*s on it
//  and left it somewhere else; now opening one moves nothing underneath, and
//  it goes when the screen it was opened from does. See ``PhotoGallery`` and
//  ``SheetPresentation/photoGallery``.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftUI
import Testing

@MainActor
@Suite("Sheet and photo gallery")
struct SheetPhotoGalleryTests {
    @Test(
        "opening a photograph and closing it wakes nothing that reads the sheet",
        arguments: [SheetLayout.bottomSheet, .sidePanel]
    )
    func theSheetStaysWhereItIs(layout: SheetLayout) async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let presentation = SheetPresentation(detent: .medium)
        presentation.layout = layout
        presentation.path = [.hike(hike)]
        let counter = ObservationCounter {
            _ = presentation.path
            _ = presentation.detent
            _ = presentation.hasPushedScreen
            _ = presentation.presentedHikeID
        }
        await counter.settle()

        presentation.photoGallery.open(at: .hike(UUID())) { EmptyView() }
        presentation.photoGallery.close()
        await counter.settle()

        #expect(counter.count == 0)
        #expect(presentation.path == [.hike(hike)])
        #expect(presentation.detent == .medium)
    }

    /// A hike deleted on another device, or a shared hike opened by a link
    /// over the one whose downloads are on screen.
    @Test("a screen that goes takes the photograph opened from it")
    func theGalleryGoesWithItsScreen() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let presentation = SheetPresentation(detent: .medium)
        presentation.path = [.hike(hike)]
        presentation.photoGallery.open(at: .hike(UUID())) { EmptyView() }

        presentation.path = [.hike(hike)]
        #expect(presentation.photoGallery.isOpen, "the same screens again take nothing away")

        presentation.path = []
        #expect(!presentation.photoGallery.isOpen)
    }

    @Test("a screen pushed under a photograph is the one the hiker sees")
    func aPushClosesTheGallery() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let presentation = SheetPresentation(detent: .medium)
        presentation.path = [.hike(hike)]
        presentation.photoGallery.open(at: .hike(UUID())) { EmptyView() }

        presentation.path.append(.recording)

        #expect(!presentation.photoGallery.isOpen)
    }
}
