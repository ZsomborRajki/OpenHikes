//
//  MapPurchaseLinksTests.swift
//  OpenHikesTests
//
//  Which copy of the privacy policy and the terms the app opens: the page in
//  its own language, at the address openhikes.app serves it.
//
//  The pages themselves are the OpenHikes Web repository's, and a test there
//  holds each translation to its original and to its language's folder. What
//  this suite cannot see is the site itself — a page not yet deployed, or a
//  language the site has no folder for — which is the reachability App
//  Review checks for.
//

import Foundation
@testable import OpenHikes
import Testing

@Suite("Legal page links")
struct MapPurchaseLinksTests {
    typealias PageLanguage = MapPurchaseLinks.PageLanguage

    /// Only Portuguese has pages for more than one region. `pt` with no region
    /// is Brazil's, which Apple's own localizations long used it for, and any
    /// other region reads Portugal's, whose localization iOS serves it.
    @Test("a localization reads its language's pages", arguments: [
        ("de-AT", "de"), ("de_DE", "de"), ("es-419", "es"), ("ja-Jpan-JP", "ja"),
        ("pt", "pt-BR"), ("pt_BR", "pt-BR"),
        ("pt-PT", "pt-PT"), ("pt_PT", "pt-PT"), ("pt-AO", "pt-PT"),
        ("en-GB", "en"), ("fi", "en"), ("Base", "en"), (nil, "en"),
    ] as [(String?, String)])
    func localizationReadsItsPages(localization: String?, pages: String) {
        #expect(PageLanguage(localization: localization).rawValue == pages)
    }

    /// ``linkedPagesAreInTheirLanguagesFolder(language:)`` measures every
    /// translation against these two, so nothing else holds their paths.
    @Test("the English pages are at the site's root")
    func englishPagesAreAtTheRoot() {
        #expect(PageLanguage.english.privacyPolicy.absoluteString == "https://openhikes.app/privacy/")
        #expect(PageLanguage.english.termsAndConditions.absoluteString == "https://openhikes.app/terms/")
    }

    /// A language the app ships with no pages of its own is a screen in that
    /// language opening a policy in another, which is what the German pages
    /// exist to end. Adding a localization fails here until ``PageLanguage``
    /// has a case for it, whose folder the site then has to serve.
    @Test("every language the app ships has pages of its own")
    func everyShippedLanguageHasPages() throws {
        let shipped = Bundle.main.localizations.filter { $0 != "Base" }
        try #require(
            StringCatalogTests.translations.allSatisfy(shipped.contains),
            "the bundle lists \(shipped), without every language these pages translate"
        )
        // Each localization reads the pages named for it, so the two
        // Portuguese ones cannot share one set.
        for localization in shipped {
            #expect(
                PageLanguage(localization: localization).rawValue == localization,
                "OpenHikes ships \(localization), and its privacy policy and terms have no pages in it"
            )
        }
    }

    /// A translation sits at its English original's path under its
    /// language's code (`/de/privacy/` is `/privacy/` in German), as the
    /// site serves it, so each case opens its own language's pages and no
    /// other's.
    @Test("each linked page is on the site, in the folder of its language", arguments: PageLanguage.allCases)
    func linkedPagesAreInTheirLanguagesFolder(language: PageLanguage) {
        let site = "https://openhikes.app/"
        let folder = language == .english ? "" : "\(language.rawValue)/"
        let pages = [
            (language.privacyPolicy, PageLanguage.english.privacyPolicy),
            (language.termsAndConditions, PageLanguage.english.termsAndConditions),
        ]
        for (url, original) in pages {
            #expect(url.absoluteString.hasPrefix(site), "\(url) is not on the site")
            let translated = site + folder + String(original.absoluteString.dropFirst(site.count))
            #expect(url.absoluteString == translated, "\(url) should be \(translated)")
        }
    }
}
