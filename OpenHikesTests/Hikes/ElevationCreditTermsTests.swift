//
//  ElevationCreditTermsTests.swift
//  OpenHikesTests
//
//  The terms say what the heights' licence asks to be said, word for word
//  (``ElevationCredit``): Article 6(b)'s notice on every page, untranslated,
//  and Article 6(c)'s sentence on the English page. The translations carry
//  that sentence in their own language, which the licence allows, so only
//  the English one can be held to the words.
//
//  Read out of `docs/` in the checkout this file was compiled from: the page
//  each ``MapPurchaseLinks/PageLanguage`` opens. A pull request that touches
//  only `docs/` skips this bundle (*CI* in `AGENTS.md`), so a page edited on
//  its own is caught by the next run that builds the app.
//

import Foundation
@testable import OpenHikes
import Testing

@MainActor
@Suite("Elevation credit in the terms")
struct ElevationCreditTermsTests {
    @Test(arguments: MapPurchaseLinks.PageLanguage.allCases)
    func everyTermsPageCarriesTheNoticeUntranslated(language: MapPurchaseLinks.PageLanguage) throws {
        #expect(try Self.terms(in: language).contains(ElevationCredit.notice))
    }

    @Test
    func theEnglishTermsCarryTheLiabilitySentence() throws {
        #expect(try Self.terms(in: .english).contains(ElevationCredit.liability))
    }

    /// The terms page `language` opens, as the checkout has it, with the one
    /// entity the credit is written with in `docs/` read as its character.
    private static func terms(in language: MapPurchaseLinks.PageLanguage) throws -> String {
        // `/OpenHikes/de/terms/` is `docs/de/terms/index.html`.
        let folders = language.termsAndConditions.pathComponents.dropFirst(2)
        var page = StringCatalogTests.sourceRoot.appending(path: "docs")
        for folder in folders {
            page.append(path: folder)
        }
        return try String(contentsOf: page.appending(path: "index.html"), encoding: .utf8)
            .replacingOccurrences(of: "&copy;", with: "©")
    }
}
