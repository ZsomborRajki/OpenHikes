//
//  WalkShareLabelCapitalsTests.swift
//  OpenHikesTests
//

import Foundation
@testable import OpenHikes
import SwiftUI
import Testing

@MainActor
@Suite("The capitals of the share card's labels")
struct WalkShareLabelCapitalsTests {
    /// "Distance" in capitals is "DİSTANCE" in Turkish. The figures are written in
    /// the phone's own locale, so the label alone can differ.
    private func box(in identifier: String) throws -> Data {
        let box = WalkShareStatsBox(
            figures: WalkShareFixture.figures(),
            shown: [.distance],
            showsDate: false,
            style: .bare,
            metric: 1,
            widthLimit: 300
        )
        .background(.black)
        .environment(\.locale, Locale(identifier: identifier))
        return try #require(ImageRenderer(content: box).uiImage?.pngData())
    }

    @Test("a label is put in capitals by the rules of the language it is read in")
    func capitalsFollowTheLanguage() throws {
        let english = try box(in: "en_US")
        #expect(try box(in: "de_DE") == english, "precondition: another locale alone draws the same picture")
        #expect(try box(in: "tr_TR") != english)
    }
}
