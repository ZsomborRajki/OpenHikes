//
//  WalkShareFillingBoxTests.swift
//  OpenHikesTests
//
//  A share card box as wide as the card, or as tall, which has no room to move
//  on that axis: whatever a drag or a pinch does to it meanwhile, it is back
//  where it was once it is smaller.
//

import CoreGraphics
import Foundation
@testable import OpenHikes
import RealModule
import Testing

@Suite("Walk share box that fills the card")
struct WalkShareFillingBoxTests {
    private static let canvas = WalkShareFixture.canvas
    private static let square = CGSize(width: 400, height: 400)
    private static let box = WalkShareFixture.box
    private static let margin = WalkShareFixture.margin
    /// How far a finger strays from the straight line it means to follow.
    private static let drifts: [CGFloat] = [0, 3, -3]

    /// As long as `room`, a rounding shorter, most of a point shorter, and
    /// longer, as a box is that was given another figure.
    private static func lengths(filling room: CGFloat) -> [CGFloat] {
        [room, room.nextDown, room - 0.9, room + 60]
    }

    /// An editor whose figures are stored at `center` and measure `size`.
    private static func model(center: CGPoint, size: CGSize) -> WalkShareEditorModel {
        let model = WalkShareFixture.model().model
        model.place(.stats, at: WalkShareTarget(center: .zero, guides: .empty, stored: center))
        model.noteSize(size, of: .stats)
        return model
    }

    /// What the box does as a finger that moved by `translation` lifts.
    private static func drag(_ model: WalkShareEditorModel, by translation: CGSize) {
        model.place(.stats, at: WalkShareLayout.target(
            center: model.layout[.stats].center,
            translation: translation,
            boxSize: model.boxSizes[.stats] ?? .zero,
            canvas: model.canvasSize,
            others: model.frames(besides: .stats)
        ))
    }

    /// What the box does as the fingers that drew it at `size` lift.
    private static func pinch(_ model: WalkShareEditorModel, to size: CGSize) {
        model.noteSize(size, of: .stats)
        model.settleResize(of: .stats)
    }

    @Test("as wide as the card and dragged up, it is at its margin again once narrower", arguments: [0.0, 1])
    func dragKeepsTheUprightMargin(side: CGFloat) throws {
        for width in Self.lengths(filling: WalkShareLayout.safeFrame(on: Self.canvas).width) {
            for drift in Self.drifts {
                let model = Self.model(
                    center: CGPoint(x: side, y: 1),
                    size: CGSize(width: width, height: Self.box.height)
                )
                let before = try #require(model.drawnFrame(of: .stats))

                Self.drag(model, by: CGSize(width: drift, height: -40))

                let dragged = try #require(model.drawnFrame(of: .stats))
                #expect(dragged.minX == before.minX)
                #expect(dragged.minY.isApproximatelyEqual(to: before.minY - 40, absoluteTolerance: 1e-9))
                model.noteSize(Self.box, of: .stats)
                let narrower = try #require(model.drawnFrame(of: .stats))
                #expect(
                    side == 0 ? narrower.minX == Self.margin : narrower.maxX == Self.canvas.width - Self.margin,
                    "\(width) wide, \(drift) sideways"
                )
            }
        }
    }

    @Test("as tall as a square card and dragged aside, it is at its margin again once shorter", arguments: [0.0, 1])
    func dragKeepsTheLevelMargin(side: CGFloat) throws {
        let safe = WalkShareLayout.safeFrame(on: Self.square)
        for height in Self.lengths(filling: safe.height) {
            for drift in Self.drifts {
                let model = Self.model(center: CGPoint(x: 1, y: 1), size: Self.box)
                let story = model.layout.story
                model.setFormat(.square)
                model.setCanvasSize(Self.square)
                model.place(.stats, at: WalkShareTarget(center: .zero, guides: .empty, stored: CGPoint(x: 1, y: side)))
                model.noteSize(CGSize(width: Self.box.width, height: height), of: .stats)

                Self.drag(model, by: CGSize(width: -40, height: drift))

                model.noteSize(Self.box, of: .stats)
                let shorter = try #require(model.drawnFrame(of: .stats))
                #expect(shorter.maxX.isApproximatelyEqual(to: safe.maxX - 40, absoluteTolerance: 1e-9))
                #expect(
                    (side == 0 ? shorter.minY : shorter.maxY)
                        .isApproximatelyEqual(to: side == 0 ? safe.minY : safe.maxY, absoluteTolerance: 1e-9),
                    "\(height) tall, \(drift) up or down"
                )
                #expect(model.layout.story == story, "and the other shapes' boxes stay where they are")
            }
        }
    }

    @Test("pinched until it fills the card and back again, it is where it was")
    func pinchAndBack() {
        let center = CGPoint(x: 0.3, y: 0.6)
        let room = WalkShareLayout.safeFrame(on: Self.canvas).size
        for width in Self.lengths(filling: room.width) {
            for height in Self.lengths(filling: room.height) {
                let model = Self.model(center: center, size: Self.box)

                Self.pinch(model, to: CGSize(width: width, height: height))
                Self.pinch(model, to: Self.box)

                #expect(model.layout[.stats].center == center, "through \(width) by \(height)")
            }
        }
    }

    @Test("dragged by the pinch that makes it fill the card, it keeps its margin, whichever ends first")
    func dragAndPinchTogether() {
        let filling = CGSize(width: WalkShareLayout.safeFrame(on: Self.canvas).width, height: Self.box.height)
        let move = CGSize(width: 12, height: -40)

        for dragEndsFirst in [true, false] {
            let model = Self.model(center: CGPoint(x: 0, y: 1), size: Self.box)
            model.noteSize(filling, of: .stats)
            if dragEndsFirst { Self.drag(model, by: move) }
            Self.pinch(model, to: filling)
            if !dragEndsFirst { Self.drag(model, by: move) }

            #expect(model.layout[.stats].center.x == 0)
            #expect(model.layout[.stats].center.y < 1)
        }
    }

    @Test("with a point of room or more it still goes to the margin it is dragged to", arguments: [1.0, 2])
    func aPointOfRoomIsRoom(room: CGFloat) {
        let width = WalkShareLayout.safeFrame(on: Self.canvas).width - room
        let model = Self.model(center: CGPoint(x: 0, y: 1), size: CGSize(width: width, height: Self.box.height))

        Self.drag(model, by: CGSize(width: 3, height: 0))

        #expect(model.layout[.stats].center.x == 1)
    }
}
