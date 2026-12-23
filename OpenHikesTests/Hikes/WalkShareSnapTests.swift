//
//  WalkShareSnapTests.swift
//  OpenHikesTests
//
//  How a dragged share card box lines up: pulled onto the card's two middles,
//  its margins and the edges and middles of the other boxes when it comes
//  close, held against a margin it reaches, and left alone at rest. And where
//  the bar of a selected box's options stands beside it.
//

import CoreGraphics
import Foundation
@testable import OpenHikes
import RealModule
import Testing

@Suite("Walk share snapping")
struct WalkShareSnapTests {
    private static let canvas = WalkShareFixture.canvas
    private static let box = WalkShareFixture.box
    private static let margin = WalkShareFixture.margin

    /// A box at rest at `point`, in the card's points, dragged by `move`.
    private static func dragged(
        from point: CGPoint,
        by move: CGSize,
        others: [CGRect] = []
    ) -> WalkShareTarget {
        WalkShareLayout.target(
            center: CGPoint(x: point.x / canvas.width, y: point.y / canvas.height),
            translation: move,
            boxSize: box,
            canvas: canvas,
            others: others
        )
    }

    @Test("close to the card's upright middle snaps to it; further does not")
    func snapsToTheUprightMiddle() {
        let near = Self.dragged(from: CGPoint(x: 240, y: 120), by: CGSize(width: -35, height: 0))
        let far = Self.dragged(from: CGPoint(x: 240, y: 120), by: CGSize(width: -10, height: 0))

        #expect(near.center == CGPoint(x: 200, y: 120))
        #expect(near.guides == WalkShareGuides(vertical: 200, horizontal: nil))
        #expect(near.stored.x == 0.5)
        #expect(far.center == CGPoint(x: 230, y: 120))
        #expect(far.guides.isEmpty)
    }

    @Test("close to the card's level middle snaps to that")
    func snapsToTheLevelMiddle() {
        let near = Self.dragged(from: CGPoint(x: 120, y: 300), by: CGSize(width: 0, height: 95))

        #expect(near.center == CGPoint(x: 120, y: 400))
        #expect(near.guides == WalkShareGuides(vertical: nil, horizontal: 400))
    }

    @Test("a box that reaches a margin is held against it, and stored so")
    func heldAgainstAMargin() {
        let past = Self.dragged(from: CGPoint(x: 200, y: 300), by: CGSize(width: -400, height: 0))
        let near = Self.dragged(from: CGPoint(x: 200, y: 300), by: CGSize(width: -127, height: 0))
        let bottom = Self.dragged(from: CGPoint(x: 150, y: 300), by: CGSize(width: 0, height: 900))
        let usable = Self.canvas.height * (1 - WalkShareLayout.wordmarkBand)

        for target in [past, near] {
            #expect(target.center.x == Self.margin + Self.box.width / 2)
            #expect(target.guides.vertical == Self.margin, "the line is the margin, not the box's middle")
            #expect(target.stored.x == 0, "so it stays against the margin at any size")
        }
        #expect((bottom.center.y + Self.box.height / 2).isApproximatelyEqual(to: usable, absoluteTolerance: 1e-9))
        #expect(bottom.stored.y == 1)
        #expect(bottom.stored.x == 150 / Self.canvas.width, "and the other axis is stored where it is")
    }

    @Test("a box stored against a margin is drawn there at whatever size it is")
    func heldBoxFollowsItsSize() {
        let held = CGPoint(x: 1, y: 0)

        for size in [Self.box, CGSize(width: 220, height: 180)] {
            let drawn = WalkShareLayout.drawnCenter(of: held, boxSize: size, canvas: Self.canvas)
            #expect(drawn.x + size.width / 2 == Self.canvas.width - Self.margin)
            #expect(drawn.y - size.height / 2 == Self.margin)
        }
    }

    @Test("a dragged box lines up with another box's edges and middle")
    func linesUpWithAnotherBox() {
        // 60 points wide, from 250 to 310, with its middle at 280.
        let other = CGRect(x: 250, y: 500, width: 60, height: 40)

        let left = Self.dragged(from: CGPoint(x: 240, y: 200), by: CGSize(width: 63, height: 0), others: [other])
        let middle = Self.dragged(from: CGPoint(x: 240, y: 200), by: CGSize(width: 39, height: 0), others: [other])
        let right = Self.dragged(from: CGPoint(x: 240, y: 200), by: CGSize(width: 22, height: 0), others: [other])
        let top = Self.dragged(from: CGPoint(x: 100, y: 480), by: CGSize(width: 0, height: 47), others: [other])

        #expect(left.center.x == 300 && left.guides.vertical == 250, "left edge to left edge")
        #expect(middle.center.x == 280 && middle.guides.vertical == 280, "middle to middle")
        #expect(right.center.x == 260 && right.guides.vertical == 310, "right edge to right edge")
        #expect(top.center.y == 530 && top.guides.horizontal == 500, "top edge to top edge")
        #expect(left.stored.x == 300 / Self.canvas.width, "another box's edge is not a margin")
    }

    @Test("with no other box near, nothing pulls")
    func nothingNearNothingPulls() {
        let other = CGRect(x: 250, y: 500, width: 60, height: 40)
        let target = Self.dragged(from: CGPoint(x: 100, y: 200), by: CGSize(width: 30, height: 20), others: [other])

        #expect(target.center == CGPoint(x: 130, y: 220))
        #expect(target.guides == .empty)
    }

    @Test("a box that outgrew its stored centre is drawn on the card, and drags from there")
    func dragsFromWhereTheBoxIsDrawn() {
        // Stored flush with the left edge for a box half this wide.
        let stored = CGPoint(x: 25.0 / Self.canvas.width, y: 0.3)

        let atRest = WalkShareLayout.target(center: stored, translation: .zero, boxSize: Self.box, canvas: Self.canvas)
        let dragged = WalkShareLayout.target(
            center: stored,
            translation: CGSize(width: 30, height: 0),
            boxSize: Self.box,
            canvas: Self.canvas
        )

        #expect(atRest.center == CGPoint(x: Self.margin + 50, y: 240))
        #expect(atRest.guides.isEmpty)
        #expect(atRest.stored == stored, "at rest nothing is stored anew")
        #expect(dragged.center == CGPoint(x: Self.margin + 80, y: 240), "the finger's 30 points all move the box")
    }

    @Test("a box at rest near the middle is not snapped there, only a dragged one")
    func snapsOnlyWhileDragged() {
        let stored = CGPoint(x: 205 / Self.canvas.width, y: 0.3)

        let atRest = WalkShareLayout.target(center: stored, translation: .zero, boxSize: Self.box, canvas: Self.canvas)
        let nudged = WalkShareLayout.target(
            center: stored,
            translation: CGSize(width: 1, height: 0),
            boxSize: Self.box,
            canvas: Self.canvas
        )

        #expect(atRest.center.x.isApproximatelyEqual(to: 205, absoluteTolerance: 1e-9))
        #expect(atRest.guides.isEmpty)
        #expect(nudged.center.x == 200)
        #expect(!nudged.guides.isEmpty)
    }

    @Test("a box with no room to move lines up with nothing")
    func oversizedBoxDoesNotSnap() {
        let target = WalkShareLayout.target(
            center: CGPoint(x: 0.5, y: 0.3),
            translation: CGSize(width: 40, height: 0),
            boxSize: CGSize(width: 500, height: 60),
            canvas: Self.canvas
        )

        #expect(target.center.x == Self.canvas.width / 2)
        #expect(target.guides.vertical == nil)
    }

    // MARK: The options bar

    private static let stage = CGSize(width: 400, height: 700)
    private static let bar = CGSize(width: 280, height: 56)

    @Test("the options stand above the selected box where there is room")
    func controlsStandAbove() {
        let center = WalkShareLayout.controlsCenter(
            beside: CGRect(x: 30, y: 500, width: 200, height: 120),
            barSize: Self.bar,
            stage: Self.stage
        )

        let above: CGFloat = 500 - WalkShareLayout.controlsGap - 28
        #expect(center.y == above)
        #expect(center.x == 148, "kept on the stage, a little in from its edge, rather than centred off it")
    }

    @Test("under a box at the top, and over one that fills the stage")
    func controlsFallBack() {
        let top = WalkShareLayout.controlsCenter(
            beside: CGRect(x: 220, y: 20, width: 150, height: 150),
            barSize: Self.bar,
            stage: Self.stage
        )
        let filling = WalkShareLayout.controlsCenter(
            beside: CGRect(x: 20, y: 20, width: 360, height: 660),
            barSize: Self.bar,
            stage: Self.stage
        )

        let under: CGFloat = 170 + WalkShareLayout.controlsGap + 28
        #expect(top.y == under)
        #expect(top.x == 252, "a little in from the stage's right edge")
        #expect(filling.y == 350)
    }

    @Test("a bar wider than the stage is centred on it")
    func wideControlsAreCentered() {
        let center = WalkShareLayout.controlsCenter(
            beside: CGRect(x: 10, y: 300, width: 60, height: 60),
            barSize: CGSize(width: 500, height: 56),
            stage: Self.stage
        )

        #expect(center.x == 200)
    }
}
