//
//  MapStyleCardNameTests.swift
//  OpenHikesTests
//
//  Every map's name fits its card on Map Modes, in every language the app
//  is translated into: set in the card's own font at the default text size,
//  in the weight of the chosen card, which is the wider, within the card's
//  width and the lines it gives a name (`MapModeThumbnailFrame.nameLines`).
//  A name cut short there loses the word that tells it from the card beside
//  it, as OpenHikes Terrain Dark's lost its "dark" in Greek.
//

import Foundation
@testable import OpenHikes
import SwiftUI
import Testing
import UIKit

@Suite("Map card names")
struct MapStyleCardNameTests {
    private static let width = MapModeThumbnailFrame.width(around: MapModeThumbnailFrame.side)
    private static let font: UIFont = {
        let caption = UIFont.preferredFont(
            forTextStyle: .caption1,
            compatibleWith: UITraitCollection(preferredContentSizeCategory: .large)
        )
        return UIFont.systemFont(ofSize: caption.pointSize, weight: .semibold)
    }()

    /// How many lines `text` takes, wrapped at the card's width.
    private static func lines(of text: String) -> Int {
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        style.lineBreakMode = .byWordWrapping
        let height = NSAttributedString(string: text, attributes: [.font: font, .paragraphStyle: style])
            .boundingRect(
                with: CGSize(width: width, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                context: nil
            )
            .height
        return Int((height / font.lineHeight).rounded())
    }

    /// Each translation's name for every map, read out of the app's own
    /// tables, English's included.
    private static func names() throws -> [(language: String, name: String)] {
        try Bundle.main.localizations.filter { $0 != "Base" }.flatMap { language in
            let path = try #require(Bundle.main.path(forResource: language, ofType: "lproj"), "\(language)")
            let bundle = try #require(Bundle(path: path))
            return TileProvider.all.map { provider in
                (language, bundle.localizedString(forKey: provider.name, value: nil, table: nil))
            }
        }
    }

    @Test("every map's name fits its card in every language, and no word is wider than the card")
    func namesFit() throws {
        let names = try Self.names()
        #expect(Set(names.map(\.language)).count >= 19, "every translation is read")
        for (language, name) in names {
            #expect(Self.lines(of: name) <= MapModeThumbnailFrame.nameLines, "\(language): \(name)")
            for word in name.split(separator: " ") {
                let wide = NSAttributedString(string: String(word), attributes: [.font: Self.font]).size().width
                #expect(wide <= Self.width, "\(language): \(word)")
            }
        }
    }

    /// *Hiking Routes*' two cards are this view as well.
    @Test("a card draws every line a name may take, and no more")
    func aCardDrawsEveryLine() {
        let heights = (1...MapModeThumbnailFrame.nameLines + 1).map(Self.cardHeight(nameLines:))
        #expect(zip(heights, heights.dropFirst().dropLast()).allSatisfy { $0 < $1 }, "\(heights)")
        #expect(heights.last == heights.dropLast().last, "\(heights)")
    }

    private static func cardHeight(nameLines: Int) -> CGFloat {
        let name = Array(repeating: "Name", count: nameLines).joined(separator: "\n")
        let card = MapModeCard(title: Text(verbatim: name), isSelected: true, identifier: "card") {
            // Nothing taps it.
        } thumbnail: {
            Color.clear
        }
        return UIHostingController(rootView: card).sizeThatFits(in: UIView.layoutFittingExpandedSize).height
    }
}
