//
//  WalkShareEditorModelTests.swift
//  OpenHikesTests
//
//  What the share card editor settles: a box's centre stored as a share of
//  the card or against a margin, a scale kept in range, which boxes are on
//  the card, the picture it is on and how that is framed — and every change
//  to the layout remembered for the next card.
//

import CoreGraphics
import Foundation
@testable import OpenHikes
import Testing
import UIKit

@Suite("Walk share editor model")
struct WalkShareEditorModelTests {
    private static let canvas = WalkShareFixture.canvas
    private static let box = WalkShareFixture.box

    @Test("a box let go is stored as a share of the card, and remembered")
    func placingStoresAShare() throws {
        let (model, defaults) = try WalkShareFixture.model(suite: "WalkShareEditorModelTests.place")

        model.place(.route, at: CGPoint(x: 100, y: 200))

        #expect(model.layout[.route].center == CGPoint(x: 0.25, y: 0.25))
        #expect(WalkShareLayout.remembered(in: defaults) == model.layout)
    }

    @Test("a box let go against a margin is stored against it")
    func placingKeepsAMargin() throws {
        let (model, _) = try WalkShareFixture.model(suite: "WalkShareEditorModelTests.margin")
        let target = WalkShareLayout.target(
            center: CGPoint(x: 0.5, y: 0.25),
            translation: CGSize(width: -400, height: 0),
            boxSize: Self.box,
            canvas: Self.canvas
        )

        model.place(.route, at: target)

        #expect(model.layout[.route].center == CGPoint(x: 0, y: 0.25))
    }

    @Test("a pinch past the limits stops at them")
    func resizingIsClamped() throws {
        let (model, _) = try WalkShareFixture.model(suite: "WalkShareEditorModelTests.resize")

        model.resize(.stats, to: 50)
        #expect(model.layout[.stats].scale == WalkShareWidgetPlacement.scaleRange.upperBound)
        model.resize(.stats, to: 0)
        #expect(model.layout[.stats].scale == WalkShareWidgetPlacement.scaleRange.lowerBound)
    }

    @Test("styles, line colour, figures, the date and the shape all reach the layout")
    func optionsReachTheLayout() throws {
        let (model, defaults) = try WalkShareFixture.model(suite: "WalkShareEditorModelTests.options")

        model.setStyle(.card, of: .stats)
        model.setStyle(.card, of: .route)
        model.setStyle(.card, of: .elevation)
        model.setLineColor(.black)
        model.toggle(.speed)
        model.setShowsDate(false)
        model.setFormat(.square)

        #expect(model.layout.statsStyle == .card)
        #expect(model.layout.routeStyle == .card)
        #expect(model.layout.elevationStyle == .card)
        #expect(model.layout.lineColor == .black)
        #expect(!model.layout.shownStats.contains(.speed))
        #expect(!model.layout.showsDate)
        #expect(model.layout.format == .square)
        #expect(WalkShareLayout.remembered(in: defaults) == model.layout)
    }

    @Test("the first card opens with its figures selected, and no card after one was arranged")
    func firstCardSelectsTheFigures() throws {
        let (first, defaults) = try WalkShareFixture.model(suite: "WalkShareEditorModelTests.first")
        #expect(first.selection == .stats)

        first.setLineColor(.trail)
        let second = WalkShareEditorModel(card: WalkShareFixture.card(), defaults: defaults)
        #expect(second.selection == nil)
        #expect(second.layout.lineColor == .trail)
    }

    @Test("a hidden box leaves the card and its options go; Reset Layout brings it back")
    func hidingAndReset() throws {
        let (model, _) = try WalkShareFixture.model(suite: "WalkShareEditorModelTests.hide")
        model.setFormat(.portrait)
        model.selection = .stats

        model.setHidden(true, .stats)
        #expect(!model.isShown(.stats))
        #expect(model.selection == nil)
        #expect(model.shareImage.layout.hidden.contains(.stats))

        model.setHidden(false, .elevation)
        #expect(model.isShown(.elevation))

        model.selection = .route
        model.resetLayout()
        #expect(model.isShown(.stats) && !model.isShown(.elevation))
        #expect(model.selection == nil)
        #expect(model.layout.format == .portrait, "the shape is where the picture is going, and stays")
    }

    @Test("a trail with no heights has no profile to show, whatever the layout says")
    func unavailableBoxesAreNotShown() throws {
        let card = WalkShareFixture.card(elevation: .empty)
        let (model, _) = try WalkShareFixture.model(suite: "WalkShareEditorModelTests.unavailable", card: card)

        model.setHidden(false, .elevation)

        #expect(!model.isAvailable(.elevation))
        #expect(!model.isShown(.elevation))
        #expect(!model.layout.hidden.contains(.elevation), "the hiker's choice is kept for a trail that has heights")
        #expect(model.shareImage.layout.hidden.contains(.elevation), "and the export does not draw it")
    }

    @Test("the other boxes a dragged one lines up with are the ones drawn, where they are drawn")
    func framesOfTheOtherBoxes() throws {
        let (model, _) = try WalkShareFixture.model(suite: "WalkShareEditorModelTests.frames")
        #expect(model.frames(besides: .stats).isEmpty, "nothing has been measured yet")

        model.noteSize(Self.box, of: .route)
        model.noteSize(Self.box, of: .elevation)

        // The route is held top right; the profile is hidden on a first card.
        let margin = WalkShareFixture.margin
        #expect(model.frames(besides: .stats) == [
            CGRect(x: Self.canvas.width - margin - 100, y: margin, width: 100, height: 60),
        ])
        #expect(model.drawnFrame(of: .elevation) == nil)
    }

    @Test("a pinch on the picture resizes the selected box, and only once the fingers lift")
    func pinchOnThePictureResizesTheSelection() throws {
        let (model, _) = try WalkShareFixture.model(suite: "WalkShareEditorModelTests.pinch")
        model.selection = .route
        model.noteSize(Self.box, of: .route)

        model.pinchSelection(by: 1.5)
        #expect(model.remotePinch == 1.5)
        #expect(model.isArranging, "which puts the box's options away while it changes")
        #expect(model.layout[.route].scale == 1)

        model.settlePinch()
        #expect(model.layout[.route].scale == 1.5)
        #expect(model.remotePinch == nil && !model.isArranging)
        #expect(model.layout[.route].center == CGPoint(x: 1, y: 0), "still held in its corner")
    }

    @Test("with nothing selected a pinch resizes nothing")
    func pinchWithNoSelection() throws {
        let (model, _) = try WalkShareFixture.model(suite: "WalkShareEditorModelTests.nopinch")
        model.selection = nil

        model.pinchSelection(by: 2)
        model.settlePinch()

        #expect(model.layout == .standard)
    }

    // MARK: The picture

    @Test("a card with no picture yet is framed as nothing, and cannot be moved")
    func noPictureNoFraming() throws {
        let (model, _) = try WalkShareFixture.model(suite: "WalkShareEditorModelTests.nopicture")

        model.setPhotoFrame(WalkSharePhotoFrame(zoom: 3, offset: CGVector(dx: 1, dy: 1)))
        model.framePicture(movedBy: CGSize(width: 50, height: 0), zoomedBy: 2)

        #expect(model.photoFrame == WalkSharePhotoFrame())
        #expect(model.livePhotoFrame == nil)
        #expect(!model.canFramePicture)
    }

    @Test("the picture is never framed to show anything but itself")
    func photoFrameIsClamped() async throws {
        let (model, _) = try WalkShareFixture.model(suite: "WalkShareEditorModelTests.photo")
        await model.show(.library) { WalkShareFixture.photo() }

        model.setPhotoFrame(WalkSharePhotoFrame(zoom: 0.1, offset: CGVector(dx: 3, dy: -3)))

        #expect(model.photoFrame == WalkSharePhotoFrame(zoom: 0.1, offset: CGVector(dx: 3, dy: -3))
            .clamped(image: CGSize(width: 400, height: 300), canvas: Self.canvas))
        #expect(model.photoFrame.zoom == 1)
    }

    @Test("a finger moving the picture is drawn as it goes and kept when it lifts")
    func framingFollowsTheFinger() async throws {
        let (model, _) = try WalkShareFixture.model(suite: "WalkShareEditorModelTests.framing")
        await model.show(.library) { WalkShareFixture.photo() }

        model.framePicture(movedBy: CGSize(width: -40, height: 0), zoomedBy: 1)
        #expect(model.shownPhotoFrame.offset.dx == -0.1)
        #expect(model.photoFrame == WalkSharePhotoFrame(), "nothing is settled while the finger is down")

        model.settlePicture()
        #expect(model.photoFrame.offset.dx == -0.1)
        #expect(model.livePhotoFrame == nil)
    }

    @Test("a chosen picture lands with its blurred copy, framed afresh")
    func choosingAPicture() async throws {
        let (model, _) = try WalkShareFixture.model(suite: "WalkShareEditorModelTests.choose")
        let id = UUID()
        await model.show(.library) { WalkShareFixture.photo() }
        model.setPhotoFrame(WalkSharePhotoFrame(zoom: 2, offset: .zero))

        await model.show(.photo(id)) { WalkShareFixture.photo(.systemRed) }

        let picture = try #require(model.picture)
        #expect(model.pictureSource == .photo(id))
        #expect(model.loadingSource == nil)
        #expect(model.photoFrame == WalkSharePhotoFrame())
        #expect(!picture.isMap)
        #expect(max(picture.blurred.size.width, picture.blurred.size.height) == WalkShareBlur.side)
    }

    @Test("a picture that cannot be opened leaves the card as it was, and says so only when asked for")
    func failedChoice() async throws {
        let (model, _) = try WalkShareFixture.model(suite: "WalkShareEditorModelTests.failed")

        await model.show(.photo(UUID()), reportsFailure: false) { nil }
        #expect(model.picture == nil && !model.loadFailed, "the picture a card opens on fails quietly")

        await model.show(.library) { WalkShareFixture.photo() }
        await model.show(.photo(UUID())) { nil }
        #expect(model.loadFailed)
        #expect(model.pictureSource == .library, "and the card keeps the picture it had")
        #expect(model.loadingSource == nil)
    }

    @Test("a slow picture that lands after a newer choice is dropped")
    func newerChoiceWins() async throws {
        let (model, _) = try WalkShareFixture.model(suite: "WalkShareEditorModelTests.newer")
        let slowID = UUID()
        let (gate, open) = AsyncStream<Void>.makeStream()

        let slow = Task {
            await model.show(.photo(slowID)) {
                for await _ in gate { break }
                return WalkShareFixture.photo(.systemRed)
            }
        }
        await settleDelegateHop(until: "the slow choice is on its way") { model.loadingSource == .photo(slowID) }
        await model.show(.library) { WalkShareFixture.photo() }
        open.yield()
        await slow.value

        #expect(model.pictureSource == .library)
        #expect(model.loadingSource == nil)
        #expect(!model.loadFailed)
    }

    @Test("with no map to be had, Map is the trail on the hike's colour, and the route box goes")
    func mapWithoutAMap() async throws {
        let (model, _) = try WalkShareFixture.model(suite: "WalkShareEditorModelTests.poster")
        model.selection = .route

        await model.showMap()

        let picture = try #require(model.picture)
        #expect(picture.isMap && model.pictureSource == .map)
        #expect(picture.image.size == WalkShareMap.pointSize(for: .story))
        #expect(!model.isShown(.route), "the map draws the trail itself")
        #expect(model.selection == nil)
        #expect(!model.layout.hidden.contains(.route), "the hiker did not hide it: it is back on a photograph")
        #expect(!model.canFramePicture)
    }

    @Test("a map is drawn in the card's shape, and again only when the shape changes")
    func mapFollowsTheShape() async throws {
        let asked = WalkShareMapAsks()
        let (model, _) = try WalkShareFixture.model(
            suite: "WalkShareEditorModelTests.map",
            mapRenderer: asked.renderer
        )

        await model.showMap()
        await model.redrawMapIfShown()
        #expect(asked.all == [.story], "the same shape is not drawn twice")

        model.setFormat(.square)
        await model.redrawMapIfShown()
        #expect(asked.all == [.story, .square])
        #expect(model.picture?.image.size == WalkShareMap.pointSize(for: .square))

        await model.show(.library) { WalkShareFixture.photo() }
        model.setFormat(.portrait)
        await model.redrawMapIfShown()
        #expect(asked.all == [.story, .square], "a photograph is not replaced by a map")
    }

    /// The square map is dropped for the photo chosen while it was drawn,
    /// and the photo then cannot be opened: the card is left on the story's
    /// map, which a square would cut, its maker's mark with it.
    @Test("a map left on the card in another shape is drawn again, and is not sent until it is")
    func aMapOfAnotherShapeIsDrawnAgain() async throws {
        let held = WalkShareHeldMap()
        defer { held.release() }
        let (model, _) = try WalkShareFixture.model(
            suite: "WalkShareEditorModelTests.mapShape",
            mapRenderer: held.renderer
        )
        await model.showMap()
        #expect(model.isReadyToShare)

        model.setFormat(.square)
        #expect(!model.isReadyToShare, "a story's map is not sent as a square")
        let squareMap = Task { await model.redrawMapIfShown() }
        await settleDelegateHop(until: "the square map is being drawn") { held.isHolding }
        await model.show(.photo(UUID())) { nil }
        held.release()
        await squareMap.value

        #expect(model.loadFailed)
        #expect(held.all == [.story, .square, .square], "drawn again once the photo could not be opened")
        #expect(model.picture?.mapFormat == .square)
        #expect(model.picture?.image.size == WalkShareMap.pointSize(for: .square))
        #expect(model.isReadyToShare)
    }
}
