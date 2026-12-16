//
//  PhotoGalleryStageTests.swift
//  OpenHikesTests
//
//  The window a full-screen gallery is in: that it comes up over the app's,
//  and that nothing of it is left once it goes. A window left standing over
//  the app takes every touch meant for the screen underneath, and looks like
//  an app that has hung. See ``PhotoGalleryStageController``; how a photograph
//  flies is `PhotoUITests`'.
//

import Foundation
@testable import OpenHikes
import SwiftUI
import Testing
import UIKit

@MainActor
@Suite("Photo gallery stage", .serialized, .timeLimit(.minutes(1)))
struct PhotoGalleryStageTests {
    private static var windows: [UIWindow] {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
    }

    private static var stages: [UIWindow] {
        windows.filter { $0.rootViewController is PhotoGalleryStageController }
    }

    /// A question about the recording under way is asked in the app's own
    /// window, so the gallery over it has to be gone before it is put up, not
    /// on its way.
    @Test("a gallery that gives way is gone at once")
    func givesWayAtOnce() throws {
        let gallery = PhotoGallery.live()
        gallery.open(at: .hike(UUID())) { Color.clear }
        let stage = try #require(Self.stages.first)
        #expect(!stage.isHidden)

        gallery.close(.givingWay)

        #expect(stage.isHidden)
        #expect(Self.stages.isEmpty)
    }

    @Test(
        "a gallery that goes by itself takes no touches on the way, and leaves no window",
        arguments: [PhotoGallery.Ending.returning, .revealingTheMap, .withItsPhotograph]
    )
    func leavesNoWindow(ending: PhotoGallery.Ending) async throws {
        let gallery = PhotoGallery.live()
        gallery.open(at: .hike(UUID())) { Color.clear }
        let stage = try #require(Self.stages.first)

        gallery.close(ending)
        #expect(!stage.isUserInteractionEnabled, "the next tap is the screen's underneath")

        await settleDelegateHop(until: "the gallery to have faded") { Self.stages.isEmpty }
        #expect(stage.isHidden)
    }

    /// Both ways, and the tile is told each time: one that stood empty after
    /// its photograph was back would be a hole in the strip.
    @Test("a photograph flies out of its tile and back into it, and the tile stands empty meanwhile")
    func fliesOutOfItsTileAndBack() async throws {
        let gallery = PhotoGallery.live()
        let source = PhotoGallerySource.hike(UUID())
        let picture = Self.picture()
        let tile = try Self.tile(of: source, drawing: picture, for: gallery)
        defer { tile.removeFromSuperview() }

        gallery.open(at: source) { PhotoZoomPage(source: source, image: picture, label: "Photo") }
        #expect(tile.isEmptied, "its photograph is in the air")
        await settleDelegateHop(until: "the photograph to land on its page") {
            !tile.isEmptied && gallery.pages.view(showing: source)?.picture.isHidden == false
        }

        gallery.close()
        #expect(tile.isEmptied, "on its way back")
        await settleDelegateHop(until: "the photograph to be back in its tile") { Self.stages.isEmpty }
        #expect(!tile.isEmptied)
    }

    /// Its strip has not let go of the tile yet when the gallery hears that
    /// the photograph is deleted, so there is still somewhere to fly to.
    @Test("a photograph that is gone does not fly back into its tile")
    func doesNotReturnWhatIsGone() async throws {
        let gallery = PhotoGallery.live()
        let source = PhotoGallerySource.hike(UUID())
        let picture = Self.picture()
        let tile = try Self.tile(of: source, drawing: picture, for: gallery)
        defer { tile.removeFromSuperview() }
        gallery.open(at: source) { PhotoZoomPage(source: source, image: picture, label: "Photo") }
        await settleDelegateHop(until: "the photograph to land on its page") {
            !tile.isEmptied && gallery.pages.view(showing: source)?.picture.isHidden == false
        }

        gallery.close(.withItsPhotograph)
        #expect(!tile.isEmptied)
        await settleDelegateHop(until: "the gallery to have faded") { Self.stages.isEmpty }
    }

    private static func picture() -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 40, height: 30)).image { _ in /* blank */ }
    }

    /// A tile on the test host's own screen, to be taken off it again.
    private static func tile(
        of source: PhotoGallerySource,
        drawing picture: UIImage,
        for gallery: PhotoGallery
    ) throws -> PhotoGalleryAnchorView {
        let app = try #require(windows.first { !$0.isHidden && !$0.bounds.isEmpty })
        let tile = PhotoGalleryAnchorView(frame: CGRect(x: 40, y: 200, width: 96, height: 96))
        app.addSubview(tile)
        tile.source = source
        tile.image = picture
        tile.sources = gallery.sources
        return tile
    }
}
