//
//  WalkShareFormatTests.swift
//  OpenHikesTests
//
//  The share card's three shapes: the ratio each is, the largest card of it
//  that fits a room, and the size it is exported at.
//

import CoreGraphics
@testable import OpenHikes
import RealModule
import Testing

@Suite("Walk share format")
struct WalkShareFormatTests {
    @Test("each shape is exported 1080 pixels wide, at its own height")
    func pixelSizes() {
        #expect(WalkShareFormat.story.pixelSize == CGSize(width: 1080, height: 1920))
        #expect(WalkShareFormat.portrait.pixelSize == CGSize(width: 1080, height: 1350))
        #expect(WalkShareFormat.square.pixelSize == CGSize(width: 1080, height: 1080))
    }

    @Test("the card is the largest of its shape the room holds", arguments: WalkShareFormat.allCases)
    func fitsTheRoom(format: WalkShareFormat) {
        let tall = CGSize(width: 370, height: 700)
        let wide = CGSize(width: 800, height: 300)

        for room in [tall, wide] {
            let card = format.cardSize(fitting: room)
            #expect((card.width / card.height).isApproximatelyEqual(to: format.aspect, absoluteTolerance: 1e-9))
            #expect(card.width <= room.width + 1e-9 && card.height <= room.height + 1e-9)
            let touchesWidth = card.width.isApproximatelyEqual(to: room.width, absoluteTolerance: 1e-9)
            let touchesHeight = card.height.isApproximatelyEqual(to: room.height, absoluteTolerance: 1e-9)
            #expect(touchesWidth || touchesHeight, "it could not be any larger")
        }
    }

    @Test("a room with no size yet holds no card")
    func noRoomNoCard() {
        #expect(WalkShareFormat.story.cardSize(fitting: .zero) == .zero)
        #expect(WalkShareFormat.square.cardSize(fitting: CGSize(width: 300, height: 0)) == .zero)
    }

    @Test("the picker offers every shape once, the story first")
    func pickerOrder() {
        #expect(WalkShareFormat.pickerOrder.first == .story)
        #expect(Set(WalkShareFormat.pickerOrder) == Set(WalkShareFormat.allCases))
        #expect(WalkShareFormat.pickerOrder.count == WalkShareFormat.allCases.count)
        #expect(Set(WalkShareFormat.allCases.map(\.ratio)).count == WalkShareFormat.allCases.count)
    }
}
