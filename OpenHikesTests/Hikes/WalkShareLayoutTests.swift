//
//  WalkShareLayoutTests.swift
//  OpenHikesTests
//
//  What a share card's layout holds and keeps: boxes inside the card's
//  margins and never over the wordmark, an arrangement for each shape, a
//  stats box of between one and four figures whatever the menu does, and a
//  memory that has to survive a value it cannot read — an earlier build's
//  among them. And the names its line colours are offered by, in every
//  language. How a dragged box lines up is `WalkShareSnapTests`.
//

import CoreGraphics
import Foundation
@testable import OpenHikes
import RealModule
import SwiftUI
import Testing

@Suite("Walk share layout")
struct WalkShareLayoutTests {
    private static let canvas = WalkShareFixture.canvas
    private static let box = WalkShareFixture.box
    private static let margin = WalkShareFixture.margin

    @Test("a box dragged past an edge stops at the margin")
    func clampsToTheMargins() {
        let topLeft = WalkShareLayout.clampedCenter(CGPoint(x: -50, y: -50), boxSize: Self.box, canvas: Self.canvas)
        let farRight = WalkShareLayout.clampedCenter(CGPoint(x: 900, y: 300), boxSize: Self.box, canvas: Self.canvas)

        #expect(topLeft == CGPoint(x: Self.margin + 50, y: Self.margin + 30))
        #expect(farRight == CGPoint(x: Self.canvas.width - Self.margin - 50, y: 300))
    }

    @Test("no box covers the wordmark along the bottom")
    func keepsClearOfTheWordmark() {
        let bottom = WalkShareLayout.clampedCenter(CGPoint(x: 200, y: 800), boxSize: Self.box, canvas: Self.canvas)
        let usable = Self.canvas.height * (1 - WalkShareLayout.wordmarkBand)

        #expect(bottom.y + Self.box.height / 2 <= usable + 1e-9)
    }

    /// The unit grows with the card's width and the band with its height, so
    /// on a card on its side the signature used to stand taller than its
    /// band, and the card's bottom edge cut the icon off. Measured as drawn,
    /// so a taller name or icon is held to the band too.
    @Test(
        "the signature stands inside the band along the bottom, however wide the card",
        arguments: [
            CGSize(width: 402, height: 874),
            CGSize(width: 874, height: 402),
            CGSize(width: 1376, height: 1032),
            CGSize(width: 1032, height: 1376),
        ]
    )
    func theSignatureFitsItsBand(card: CGSize) {
        let unit = WalkShareMetrics.signatureUnit(for: card)
        let drawn = UIHostingController(rootView: WalkShareWordmark(unit: unit))
            .sizeThatFits(in: CGSize(width: CGFloat.infinity, height: .infinity))
        let band = card.height * WalkShareLayout.wordmarkBand

        #expect(drawn.height <= band * WalkShareMetrics.signatureShare + 0.5, "\(drawn.height) in a \(band) band")
        #expect(drawn.width < card.width)
    }

    @Test("an upright card's signature grows with the card, as everything else on it does")
    func anUprightSignatureKeepsTheCardsUnit() {
        for card in [CGSize(width: 402, height: 874), CGSize(width: 1032, height: 1376)] {
            #expect(WalkShareMetrics.signatureUnit(for: card) == WalkShareMetrics.unit(for: card))
        }
    }

    /// The two ends such a box may have its center between are one rounding
    /// apart, and a range whose ends have crossed traps.
    @Test("a box that just fills the room there is, or is a hair narrower, is centred in it")
    func fillingBoxIsCentered() {
        for width in stride(from: 300.0, through: 440, by: 0.37) {
            let card = CGSize(width: width, height: width * 1.9)
            let safe = WalkShareLayout.safeFrame(on: card)
            for filling in [safe.size, CGSize(width: safe.width.nextDown, height: safe.height.nextDown)] {
                let center = WalkShareLayout.clampedCenter(.zero, boxSize: filling, canvas: card)

                #expect(center.x.isApproximatelyEqual(to: safe.midX, absoluteTolerance: 1e-9))
                #expect(center.y.isApproximatelyEqual(to: safe.midY, absoluteTolerance: 1e-9))
            }
        }
    }

    @Test("a box wider than the card is centred on it")
    func oversizedBoxIsCentered() {
        let wide = CGSize(width: 500, height: 60)
        let center = WalkShareLayout.clampedCenter(CGPoint(x: 10, y: 300), boxSize: wide, canvas: Self.canvas)

        #expect(center.x == Self.canvas.width / 2)
    }

    @Test("a first card has its figures bottom left and its route top right, whatever their size")
    func standardSitsInTheCorners() {
        let layout = WalkShareLayout.standard
        let usable = Self.canvas.height * (1 - WalkShareLayout.wordmarkBand)

        for size in [Self.box, CGSize(width: 240, height: 130)] {
            let stats = WalkShareLayout.drawnCenter(of: layout[.stats].center, boxSize: size, canvas: Self.canvas)
            let route = WalkShareLayout.drawnCenter(of: layout[.route].center, boxSize: size, canvas: Self.canvas)

            #expect(stats.x - size.width / 2 == Self.margin, "against the left margin")
            #expect((stats.y + size.height / 2).isApproximatelyEqual(to: usable, absoluteTolerance: 1e-9))
            #expect(route.x + size.width / 2 == Self.canvas.width - Self.margin, "against the right margin")
            #expect(route.y - size.height / 2 == Self.margin)
        }
        #expect(layout.hidden == [.elevation], "the profile is the hiker's to switch on")
    }

    @Test("each shape keeps its own arrangement")
    func shapesKeepTheirOwnArrangements() {
        var layout = WalkShareLayout.standard
        layout[.stats].center = CGPoint(x: 0.4, y: 0.3)

        layout.format = .square
        #expect(layout[.stats] == WalkShareArrangement.standard(for: .square).stats)
        layout[.route].scale = 1.7

        layout.format = .story
        #expect(layout[.stats].center == CGPoint(x: 0.4, y: 0.3))
        #expect(layout[.route] == WalkShareArrangement.standard(for: .story).route)
    }

    @Test("Reset Layout puts everything back but the card's shape")
    func resetKeepsTheShape() {
        var layout = WalkShareLayout.standard
        layout.format = .portrait
        layout[.stats].center = CGPoint(x: 0.5, y: 0.5)
        layout.statsStyle = .card
        layout.hidden = [.route]
        layout.showsDate = false

        var expected = WalkShareLayout.standard
        expected.format = .portrait
        #expect(layout.reset == expected)
    }

    @Test("a fifth figure is refused, and so is switching off the last")
    func figureLimits() {
        let full = WalkShareLayout.standard
        #expect(full.shownStats.count == WalkShareStat.maximumShown)
        #expect(full.toggling(.completion) == full)

        var single = full
        single.shownStats = [.time]
        #expect(single.toggling(.time) == single)
    }

    @Test("a figure switched on takes its place in the menu's order")
    func figuresKeepTheMenuOrder() {
        var layout = WalkShareLayout.standard
        layout.shownStats = [.time, .distance]

        #expect(layout.toggling(.ascent).shownStats == [.distance, .ascent, .time])
        #expect(layout.toggling(.distance).shownStats == [.time])
    }

    @Test("the layout comes back as it was left")
    func remembersTheLayout() throws {
        let defaults = try #require(UserDefaults(suiteName: "WalkShareLayoutTests.remembers"))
        defaults.removePersistentDomain(forName: "WalkShareLayoutTests.remembers")
        var layout = WalkShareLayout.standard
        layout.format = .square
        layout[.stats].center = CGPoint(x: 0.25, y: 0.75)
        layout.routeStyle = .card
        layout.lineColor = .black
        layout.hidden = [.route]
        layout.showsDate = false
        layout.remember(in: defaults)

        #expect(WalkShareLayout.remembered(in: defaults) == layout)
        #expect(WalkShareLayout.isRemembered(in: defaults))
    }

    @Test("nothing remembered, or nothing readable, is the standard layout")
    func unreadableIsStandard() throws {
        let defaults = try #require(UserDefaults(suiteName: "WalkShareLayoutTests.unreadable"))
        defaults.removePersistentDomain(forName: "WalkShareLayoutTests.unreadable")
        #expect(WalkShareLayout.remembered(in: defaults) == .standard)
        #expect(!WalkShareLayout.isRemembered(in: defaults))

        defaults.set(Data("not a layout".utf8), forKey: SettingsKey.walkShareLayout)
        #expect(WalkShareLayout.remembered(in: defaults) == .standard)
        #expect(!WalkShareLayout.isRemembered(in: defaults))
    }

    /// A build before the card had a shape of its own stored two boxes on a
    /// card the shape of its screen, and could count the date among the
    /// figures. That is another card's arrangement, so it is left behind.
    @Test("a layout an earlier build remembered reads as none")
    func earlierLayoutIsStandard() throws {
        let defaults = try #require(UserDefaults(suiteName: "WalkShareLayoutTests.earlier"))
        defaults.removePersistentDomain(forName: "WalkShareLayoutTests.earlier")
        let earlier = """
        {"stats":{"center":[0.5,0.27],"scale":1},"route":{"center":[0.7,0.72],"scale":1.4},\
        "statsStyle":"card","routeStyle":"bare","lineColor":"trail",\
        "shownStats":["distance","ascent","time","date"]}
        """
        defaults.set(Data(earlier.utf8), forKey: SettingsKey.walkShareLayout)

        #expect(WalkShareLayout.remembered(in: defaults) == .standard)
        #expect(!WalkShareLayout.isRemembered(in: defaults), "so the next card opens as a first one does")
    }

    @Test("a remembered value outside the rules is brought back inside them")
    func rememberedValuesAreClamped() throws {
        let defaults = try #require(UserDefaults(suiteName: "WalkShareLayoutTests.clamped"))
        defaults.removePersistentDomain(forName: "WalkShareLayoutTests.clamped")
        var layout = WalkShareLayout.standard
        layout[.route].scale = 40
        layout.square.stats.scale = 0
        layout.shownStats = []
        layout.remember(in: defaults)

        let restored = WalkShareLayout.remembered(in: defaults)
        #expect(restored[.route].scale == WalkShareWidgetPlacement.scaleRange.upperBound)
        #expect(restored.square.stats.scale == WalkShareWidgetPlacement.scaleRange.lowerBound, "in every shape")
        #expect(restored.shownStats == WalkShareStat.defaultShown)
        #expect(restored.format == .story)
    }

    /// Resolved in each language the app ships, because the hosted tests run
    /// in English, where every option begins with a capital anyway. A name
    /// in a script with no capitals, such as Japanese, passes as long as it
    /// does not open in lower case.
    @Test(
        "each line colour is named as a word of its own, in every language",
        arguments: StringCatalogTests.translations
    )
    func lineColorsAreNamedOnTheirOwn(language: String) {
        for color in WalkShareLineColor.allCases {
            var label = color.label
            label.locale = Locale(identifier: language)
            let name = String(localized: label)
            #expect(name != String(localized: color.label), "\(color) has no \(language) name")
            #expect(name.first?.isLowercase == false, "\(color) is offered as “\(name)” in \(language)")
        }
    }
}
