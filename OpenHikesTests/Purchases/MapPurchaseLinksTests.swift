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

    @Test("a German app opens the German pages", arguments: ["de", "de-DE", "de-AT", "de-CH", "de_DE"])
    func germanOpensGermanPages(localization: String) {
        let language = PageLanguage(localization: localization)
        #expect(language == .german)
        #expect(language.privacyPolicy.absoluteString == "https://openhikes.app/de/privacy/")
        #expect(language.termsAndConditions.absoluteString == "https://openhikes.app/de/terms/")
    }

    @Test("a French app opens the French pages", arguments: ["fr", "fr-FR", "fr-CA", "fr-CH", "fr_BE"])
    func frenchOpensFrenchPages(localization: String) {
        let language = PageLanguage(localization: localization)
        #expect(language == .french)
        #expect(language.privacyPolicy.absoluteString == "https://openhikes.app/fr/privacy/")
        #expect(language.termsAndConditions.absoluteString == "https://openhikes.app/fr/terms/")
    }

    @Test("a Spanish app opens the Spanish pages", arguments: ["es", "es-ES", "es-MX", "es-419", "es_AR"])
    func spanishOpensSpanishPages(localization: String) {
        let language = PageLanguage(localization: localization)
        #expect(language == .spanish)
        #expect(language.privacyPolicy.absoluteString == "https://openhikes.app/es/privacy/")
        #expect(language.termsAndConditions.absoluteString == "https://openhikes.app/es/terms/")
    }

    @Test("an Italian app opens the Italian pages", arguments: ["it", "it-IT", "it-CH", "it-SM", "it_IT"])
    func italianOpensItalianPages(localization: String) {
        let language = PageLanguage(localization: localization)
        #expect(language == .italian)
        #expect(language.privacyPolicy.absoluteString == "https://openhikes.app/it/privacy/")
        #expect(language.termsAndConditions.absoluteString == "https://openhikes.app/it/terms/")
    }

    @Test("a Russian app opens the Russian pages", arguments: ["ru", "ru-RU", "ru-KZ", "ru-BY", "ru_UA"])
    func russianOpensRussianPages(localization: String) {
        let language = PageLanguage(localization: localization)
        #expect(language == .russian)
        #expect(language.privacyPolicy.absoluteString == "https://openhikes.app/ru/privacy/")
        #expect(language.termsAndConditions.absoluteString == "https://openhikes.app/ru/terms/")
    }

    @Test("a Polish app opens the Polish pages", arguments: ["pl", "pl-PL", "pl_PL", "pl-GB"])
    func polishOpensPolishPages(localization: String) {
        let language = PageLanguage(localization: localization)
        #expect(language == .polish)
        #expect(language.privacyPolicy.absoluteString == "https://openhikes.app/pl/privacy/")
        #expect(language.termsAndConditions.absoluteString == "https://openhikes.app/pl/terms/")
    }

    @Test("a Ukrainian app opens the Ukrainian pages", arguments: ["uk", "uk-UA", "uk_UA", "uk-GB"])
    func ukrainianOpensUkrainianPages(localization: String) {
        let language = PageLanguage(localization: localization)
        #expect(language == .ukrainian)
        #expect(language.privacyPolicy.absoluteString == "https://openhikes.app/uk/privacy/")
        #expect(language.termsAndConditions.absoluteString == "https://openhikes.app/uk/terms/")
    }

    @Test("a Romanian app opens the Romanian pages", arguments: ["ro", "ro-RO", "ro-MD", "ro_RO"])
    func romanianOpensRomanianPages(localization: String) {
        let language = PageLanguage(localization: localization)
        #expect(language == .romanian)
        #expect(language.privacyPolicy.absoluteString == "https://openhikes.app/ro/privacy/")
        #expect(language.termsAndConditions.absoluteString == "https://openhikes.app/ro/terms/")
    }

    @Test("a Dutch app opens the Dutch pages", arguments: ["nl", "nl-NL", "nl-BE", "nl_NL"])
    func dutchOpensDutchPages(localization: String) {
        let language = PageLanguage(localization: localization)
        #expect(language == .dutch)
        #expect(language.privacyPolicy.absoluteString == "https://openhikes.app/nl/privacy/")
        #expect(language.termsAndConditions.absoluteString == "https://openhikes.app/nl/terms/")
    }

    @Test("a Croatian app opens the Croatian pages", arguments: ["hr", "hr-HR", "hr-BA", "hr_HR"])
    func croatianOpensCroatianPages(localization: String) {
        let language = PageLanguage(localization: localization)
        #expect(language == .croatian)
        #expect(language.privacyPolicy.absoluteString == "https://openhikes.app/hr/privacy/")
        #expect(language.termsAndConditions.absoluteString == "https://openhikes.app/hr/terms/")
    }

    @Test("a Turkish app opens the Turkish pages", arguments: ["tr", "tr-TR", "tr-CY", "tr_TR"])
    func turkishOpensTurkishPages(localization: String) {
        let language = PageLanguage(localization: localization)
        #expect(language == .turkish)
        #expect(language.privacyPolicy.absoluteString == "https://openhikes.app/tr/privacy/")
        #expect(language.termsAndConditions.absoluteString == "https://openhikes.app/tr/terms/")
    }

    @Test("a Greek app opens the Greek pages", arguments: ["el", "el-GR", "el-CY", "el_GR"])
    func greekOpensGreekPages(localization: String) {
        let language = PageLanguage(localization: localization)
        #expect(language == .greek)
        #expect(language.privacyPolicy.absoluteString == "https://openhikes.app/el/privacy/")
        #expect(language.termsAndConditions.absoluteString == "https://openhikes.app/el/terms/")
    }

    @Test("a Hungarian app opens the Hungarian pages", arguments: ["hu", "hu-HU", "hu-RO", "hu_HU"])
    func hungarianOpensHungarianPages(localization: String) {
        let language = PageLanguage(localization: localization)
        #expect(language == .hungarian)
        #expect(language.privacyPolicy.absoluteString == "https://openhikes.app/hu/privacy/")
        #expect(language.termsAndConditions.absoluteString == "https://openhikes.app/hu/terms/")
    }

    @Test("a Czech app opens the Czech pages", arguments: ["cs", "cs-CZ", "cs-SK", "cs_CZ"])
    func czechOpensCzechPages(localization: String) {
        let language = PageLanguage(localization: localization)
        #expect(language == .czech)
        #expect(language.privacyPolicy.absoluteString == "https://openhikes.app/cs/privacy/")
        #expect(language.termsAndConditions.absoluteString == "https://openhikes.app/cs/terms/")
    }

    /// Finland's Swedish, the other country Swedish is an official language
    /// of, reads the same pages.
    @Test("a Swedish app opens the Swedish pages", arguments: ["sv", "sv-SE", "sv-FI", "sv_SE"])
    func swedishOpensSwedishPages(localization: String) {
        let language = PageLanguage(localization: localization)
        #expect(language == .swedish)
        #expect(language.privacyPolicy.absoluteString == "https://openhikes.app/sv/privacy/")
        #expect(language.termsAndConditions.absoluteString == "https://openhikes.app/sv/terms/")
    }

    /// A region or a script after the language reads the same pages.
    @Test("a Japanese app opens the Japanese pages", arguments: ["ja", "ja-JP", "ja_JP", "ja-Jpan-JP"])
    func japaneseOpensJapanesePages(localization: String) {
        let language = PageLanguage(localization: localization)
        #expect(language == .japanese)
        #expect(language.privacyPolicy.absoluteString == "https://openhikes.app/ja/privacy/")
        #expect(language.termsAndConditions.absoluteString == "https://openhikes.app/ja/terms/")
    }

    /// Brazil's Portuguese, and `pt` with no region, which Apple's own
    /// localizations long used for it.
    @Test("a Brazilian Portuguese app opens Brazil's pages", arguments: ["pt-BR", "pt", "pt_BR"])
    func brazilianPortugueseOpensBrazilsPages(localization: String) {
        let language = PageLanguage(localization: localization)
        #expect(language == .portugueseBrazil)
        #expect(language.privacyPolicy.absoluteString == "https://openhikes.app/pt-BR/privacy/")
        #expect(language.termsAndConditions.absoluteString == "https://openhikes.app/pt-BR/terms/")
    }

    /// Portugal's Portuguese, and every other region's, which iOS serves
    /// Portugal's localization.
    @Test("a European Portuguese app opens Portugal's pages", arguments: ["pt-PT", "pt_PT", "pt-AO", "pt-MZ"])
    func europeanPortugueseOpensPortugalsPages(localization: String) {
        let language = PageLanguage(localization: localization)
        #expect(language == .portuguesePortugal)
        #expect(language.privacyPolicy.absoluteString == "https://openhikes.app/pt-PT/privacy/")
        #expect(language.termsAndConditions.absoluteString == "https://openhikes.app/pt-PT/terms/")
    }

    /// The development language, a language the site has no pages in, the
    /// `Base` localization and a missing answer: each reads the site's root.
    @Test("anything else opens the English pages", arguments: ["en", "en-GB", "fi", "Base", nil] as [String?])
    func everythingElseOpensEnglishPages(localization: String?) {
        let language = PageLanguage(localization: localization)
        #expect(language == .english)
        #expect(language.privacyPolicy.absoluteString == "https://openhikes.app/privacy/")
        #expect(language.termsAndConditions.absoluteString == "https://openhikes.app/terms/")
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
