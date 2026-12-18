//
//  MapPurchaseLinks.swift
//  OpenHikes
//
//  The documents the app has to be able to open, kept apart from the views
//  that link them. App Review checks that they open something real, and a URL
//  buried in a `Link` in the middle of a layout is a URL nobody re-reads.
//
//  Two of the three are published from this repository and are shown in more
//  than one place — the privacy policy on the paywall and in Settings, the
//  terms in Settings and on the share form — which is the other half of why
//  they are constants: two spellings of the same page are two pages to keep
//  current, and the one nobody edits is the one somebody opens.
//
//  ## In the language the app speaks
//
//  Those two are published in English, German, French, Spanish, Italian,
//  Russian, Polish, Ukrainian, Romanian, Dutch, Croatian, Turkish, Greek,
//  Hungarian, Czech, Swedish, Japanese and the Portuguese of Brazil and of
//  Portugal, and the app opens the copy in its own language (``PageLanguage``).
//  A German screen that says *Datenschutzerklärung* and opens an English page
//  fails the reader the policy is written for: the GDPR asks for information
//  its audience can understand, and the transparency guidelines the EDPB
//  endorsed ask for a translation wherever a service addresses speakers of
//  another language. The terms have a sharper reason. German consumers are not bound
//  by terms in a language they cannot be expected to read — the Kammergericht
//  held WhatsApp's English-only terms void for exactly that (KG Berlin,
//  5 U 156/14) — and the licence a hiker grants by tapping Share is in them.
//  France asks for the same in statute: the Toubon law (loi n° 94-665)
//  requires French for the description and the terms of a service offered
//  there, so the French app opens French pages too. Mexico's consumer law
//  goes further: a contract of adhesion made there is valid only if it is
//  written in Spanish (Ley Federal de Protección al Consumidor, art. 85), so
//  the Spanish app opens Spanish pages, wherever its reader is. Italy's
//  consumer code asks it of everything a consumer is told, which it requires
//  at least in Italian (Codice del consumo, D.Lgs. 206/2005, art. 9), so the
//  Italian app opens Italian pages. Russia's consumer law says the same of
//  what a consumer is told when a contract is made: it is told in Russian
//  (Закон РФ № 2300-1 «О защите прав потребителей», ст. 8), so the Russian
//  app opens Russian pages, wherever its reader is. Poland's language act
//  asks for Polish in dealings with a consumer who lives there, the contract
//  included (ustawa z dnia 7 października 1999 r. o języku polskim, art. 7
//  and 8), so the Polish app opens Polish pages. Ukraine's language act makes
//  Ukrainian the language in which consumers there are served (Закон України
//  № 2704-VIII «Про забезпечення функціонування української мови як
//  державної», ст. 30), so the Ukrainian app opens Ukrainian pages.
//  Romania's consumer law asks for Romanian in everything a consumer is told
//  about a service, and in the contract, standard terms included (Ordonanța
//  Guvernului nr. 21/1992 privind protecția consumatorilor, art. 20
//  alin. (5)), so the Romanian app opens Romanian pages. The EU's unfair
//  terms directive asks that terms put to a consumer be drafted in plain,
//  intelligible language, and reads any doubt about one in the consumer's
//  favor (Directive 93/13/EEC, art. 5), so the Dutch app opens Dutch pages.
//  Croatia's consumer law asks for Croatian, in the Latin script, in what a
//  consumer is told before a distance contract is made (Zakon o zaštiti
//  potrošača, čl. 60. st. 9.), so the Croatian app opens Croatian pages. Its
//  Croatian is the one iOS speaks, and the only one of its family iOS has,
//  so it is also what a Serbian, Bosnian or Montenegrin reader sees.
//  Turkey's distance-contract regulation asks that what a consumer is told
//  before a contract is made be put in an understandable language, plainly
//  and readably (Mesafeli Sözleşmeler Yönetmeliği, md. 6/1), so the Turkish
//  app opens Turkish pages. Brazil's consumer code asks that what is offered
//  to a consumer be described in Portuguese (Código de Defesa do Consumidor,
//  Lei nº 8.078/1990, art. 31), and Portugal's consumer law says the same of
//  everything a consumer is told (Lei n.º 24/96, art. 7.º, n.º 3), so the
//  Portuguese app opens Portuguese pages. The two are separate pages, as they
//  are separate localizations: each reads as its own country writes.
//  Greece's consumer law asks that the standard terms of a contract made
//  there be written in Greek (Ν. 2251/1994, άρθρο 2 παρ. 2), so the Greek
//  app opens Greek pages. Hungary's consumer-contract decree asks that what a
//  consumer is told before a distance contract be put to them in clear and
//  comprehensible language (45/2014. (II. 26.) Korm. rendelet, 14. §), so the
//  Hungarian app opens Hungarian pages. The Czech civil code asks that
//  everything a business tells a consumer be told clearly and comprehensibly
//  in the language the contract is made in (zákon č. 89/2012 Sb., občanský
//  zákoník, § 1811 odst. 1), so the Czech app opens Czech pages. Sweden's
//  distance-contract act asks that what a consumer is told before a distance
//  contract be told clearly and comprehensibly (lag (2005:59) om distansavtal
//  och avtal utanför affärslokaler, 2 kap. 3 §), so the Swedish app opens
//  Swedish pages. Japan's consumer contract act asks a business to make the
//  terms of a consumer contract clear and plain to the consumer (消費者契約法,
//  平成12年法律第61号, 第3条第1項第1号), so the Japanese app opens Japanese
//  pages.
//
//  Apple's EULA stays one URL, because it is Apple's text and not this app's
//  to translate.
//

import Foundation

enum MapPurchaseLinks {
    // Force-unwrapped deliberately, matching `TileAttribution.Credit`: these
    // are compile-time constants, and a typo should fail the tests here rather
    // than quietly remove a link App Review requires.
    // swiftlint:disable force_unwrapping

    /// The languages the privacy policy and the terms are published in, and
    /// the one the app opens them in.
    ///
    /// English is the site's root, and each translation is a folder named
    /// for its language, page for page: German is `docs/de/`, French
    /// `docs/fr/`, Spanish `docs/es/`, Italian `docs/it/`, Russian `docs/ru/`,
    /// Polish `docs/pl/`, Ukrainian `docs/uk/`, Romanian `docs/ro/`, Dutch
    /// `docs/nl/`, Croatian `docs/hr/`, Turkish `docs/tr/`, Greek `docs/el/`,
    /// Hungarian `docs/hu/`, Czech `docs/cs/`, Swedish `docs/sv/`, Japanese
    /// `docs/ja/`, Brazil's Portuguese `docs/pt-BR/` and Portugal's
    /// `docs/pt-PT/`, so
    /// `docs/tr/privacy/index.html` translates `docs/privacy/index.html`, and
    /// `docs/tr/terms/index.html` translates `docs/terms/index.html`. Each
    /// translation carries its original's effective date, so an English change
    /// that bumps the date fails `Scripts/check-legal-pages.sh` until every
    /// translation says the same. That script finds the pages by reading the
    /// quoted URLs below, so spell each one out. A language the app ships has
    /// to be a case here with a folder there; `MapPurchaseLinksTests` fails on
    /// one that is not a case, and the script on a folder that is missing.
    nonisolated enum PageLanguage: String, CaseIterable, Sendable {
        case croatian = "hr"
        case czech = "cs"
        case dutch = "nl"
        case english = "en"
        case french = "fr"
        case german = "de"
        case greek = "el"
        case hungarian = "hu"
        case italian = "it"
        case japanese = "ja"
        case polish = "pl"
        case portugueseBrazil = "pt-BR"
        case portuguesePortugal = "pt-PT"
        case romanian = "ro"
        case russian = "ru"
        case spanish = "es"
        case swedish = "sv"
        case turkish = "tr"
        case ukrainian = "uk"

        /// The language the app is running in: the localization the bundle
        /// chose from the hiker's preferred languages, which is the one every
        /// string on the screen linking a page was looked up in. Read once, as
        /// those strings are — iOS relaunches an app whose language changes.
        static let app = Self(localization: Bundle.main.preferredLocalizations.first)

        /// English unless the localization's language has pages of its own,
        /// because English is the development language and the pages at the
        /// site's root are English. A regional variant reads its language's
        /// pages, so `de-AT` and `de-CH` open the German ones, `fr-CA` and
        /// `fr-CH` the French ones, `es-MX` and `es-419` the Spanish ones,
        /// `it-CH` the Italian ones, `ru-KZ` and `ru-BY` the Russian ones,
        /// `pl-PL` the Polish ones, `uk-UA` the Ukrainian ones, `ro-MD` the
        /// Romanian ones, `nl-BE` the Dutch ones, `hr-BA` the Croatian ones,
        /// `tr-CY` the Turkish ones, `el-CY` the Greek ones, `hu-HU` the
        /// Hungarian ones, `cs-CZ` the Czech ones, `sv-FI` the Swedish ones
        /// and `ja-JP` the Japanese ones.
        ///
        /// Portuguese is the one language with two sets of pages, so its
        /// region decides: Brazil's, and `pt` with no region, which is
        /// Brazil's Portuguese as Apple's own `pt.lproj` was, read
        /// `docs/pt-BR/`; every other region's, `pt-PT`, `pt-AO` or `pt-MZ`,
        /// reads `docs/pt-PT/`, the variant iOS falls back to for them.
        init(localization: String?) {
            let language = localization.map { Locale.Language(identifier: $0) }
            switch language?.languageCode?.identifier {
            case "pt":
                let region = language?.region
                self = region == nil || region == .brazil ? .portugueseBrazil : .portuguesePortugal
            case let code?:
                self = Self(rawValue: code) ?? .english
            case nil:
                self = .english
            }
        }

        var privacyPolicy: URL {
            switch self {
            case .croatian: URL(string: "https://zsomborrajki.github.io/OpenHikes/hr/privacy/")!
            case .czech: URL(string: "https://zsomborrajki.github.io/OpenHikes/cs/privacy/")!
            case .dutch: URL(string: "https://zsomborrajki.github.io/OpenHikes/nl/privacy/")!
            case .english: URL(string: "https://zsomborrajki.github.io/OpenHikes/privacy/")!
            case .french: URL(string: "https://zsomborrajki.github.io/OpenHikes/fr/privacy/")!
            case .german: URL(string: "https://zsomborrajki.github.io/OpenHikes/de/privacy/")!
            case .greek: URL(string: "https://zsomborrajki.github.io/OpenHikes/el/privacy/")!
            case .hungarian: URL(string: "https://zsomborrajki.github.io/OpenHikes/hu/privacy/")!
            case .italian: URL(string: "https://zsomborrajki.github.io/OpenHikes/it/privacy/")!
            case .japanese: URL(string: "https://zsomborrajki.github.io/OpenHikes/ja/privacy/")!
            case .polish: URL(string: "https://zsomborrajki.github.io/OpenHikes/pl/privacy/")!
            case .portugueseBrazil: URL(string: "https://zsomborrajki.github.io/OpenHikes/pt-BR/privacy/")!
            case .portuguesePortugal: URL(string: "https://zsomborrajki.github.io/OpenHikes/pt-PT/privacy/")!
            case .romanian: URL(string: "https://zsomborrajki.github.io/OpenHikes/ro/privacy/")!
            case .russian: URL(string: "https://zsomborrajki.github.io/OpenHikes/ru/privacy/")!
            case .spanish: URL(string: "https://zsomborrajki.github.io/OpenHikes/es/privacy/")!
            case .swedish: URL(string: "https://zsomborrajki.github.io/OpenHikes/sv/privacy/")!
            case .turkish: URL(string: "https://zsomborrajki.github.io/OpenHikes/tr/privacy/")!
            case .ukrainian: URL(string: "https://zsomborrajki.github.io/OpenHikes/uk/privacy/")!
            }
        }

        var termsAndConditions: URL {
            switch self {
            case .croatian: URL(string: "https://zsomborrajki.github.io/OpenHikes/hr/terms/")!
            case .czech: URL(string: "https://zsomborrajki.github.io/OpenHikes/cs/terms/")!
            case .dutch: URL(string: "https://zsomborrajki.github.io/OpenHikes/nl/terms/")!
            case .english: URL(string: "https://zsomborrajki.github.io/OpenHikes/terms/")!
            case .french: URL(string: "https://zsomborrajki.github.io/OpenHikes/fr/terms/")!
            case .german: URL(string: "https://zsomborrajki.github.io/OpenHikes/de/terms/")!
            case .greek: URL(string: "https://zsomborrajki.github.io/OpenHikes/el/terms/")!
            case .hungarian: URL(string: "https://zsomborrajki.github.io/OpenHikes/hu/terms/")!
            case .italian: URL(string: "https://zsomborrajki.github.io/OpenHikes/it/terms/")!
            case .japanese: URL(string: "https://zsomborrajki.github.io/OpenHikes/ja/terms/")!
            case .polish: URL(string: "https://zsomborrajki.github.io/OpenHikes/pl/terms/")!
            case .portugueseBrazil: URL(string: "https://zsomborrajki.github.io/OpenHikes/pt-BR/terms/")!
            case .portuguesePortugal: URL(string: "https://zsomborrajki.github.io/OpenHikes/pt-PT/terms/")!
            case .romanian: URL(string: "https://zsomborrajki.github.io/OpenHikes/ro/terms/")!
            case .russian: URL(string: "https://zsomborrajki.github.io/OpenHikes/ru/terms/")!
            case .spanish: URL(string: "https://zsomborrajki.github.io/OpenHikes/es/terms/")!
            case .swedish: URL(string: "https://zsomborrajki.github.io/OpenHikes/sv/terms/")!
            case .turkish: URL(string: "https://zsomborrajki.github.io/OpenHikes/tr/terms/")!
            case .ukrainian: URL(string: "https://zsomborrajki.github.io/OpenHikes/uk/terms/")!
            }
        }
    }

    /// Apple's standard EULA, which is what governs the subscription unless
    /// OpenHikes publishes its own. Linking it is explicitly allowed, and is
    /// the right answer for an app whose only purchase unlocks a map style —
    /// a bespoke licence agreement would say nothing Apple's does not.
    ///
    /// Replace this only alongside a custom EULA uploaded in App Store
    /// Connect; the two have to describe the same terms.
    static let termsOfUse = URL(
        string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/"
    )!

    /// - Important: This has to resolve to a real, reachable page before the
    ///   app is submitted. App Review opens it, and a 404 here fails the
    ///   review for the whole binary rather than just the purchase. It is also
    ///   the URL that goes in the App Privacy section of App Store Connect,
    ///   and the two are expected to match: each localization there gets the
    ///   page of its own ``PageLanguage`` case, never the English one.
    ///
    ///   The page is served from this repository: `docs/privacy/index.html`
    ///   in English, and `docs/<code>/privacy/index.html` for every other
    ///   ``PageLanguage`` case, `<code>` being its raw value, published by
    ///   GitHub Pages from `main`. Edit the policy there rather than pointing this
    ///   somewhere else, so the text a reviewer opens and the text in the
    ///   repository cannot drift apart.
    static let privacyPolicy = PageLanguage.app.privacyPolicy

    /// This app's own terms — **not** ``termsOfUse``, which is Apple's EULA
    /// for the subscription and governs the purchase alone.
    ///
    /// What lives here and nowhere else is the half of the agreement that has
    /// nothing to do with paying: what a hiker may publish to the community,
    /// the licence they grant by publishing it, what is removed and how, and
    /// how to have something taken down. Until this constant existed the app
    /// linked it from nowhere at all, so the rules a hiker agrees to by
    /// tapping Share were a page they had no way to reach from the screen
    /// they tapped it on.
    ///
    /// Served from this repository — `docs/terms/index.html` in English, and
    /// `docs/<code>/terms/index.html` for every other ``PageLanguage`` case,
    /// published by GitHub Pages from `main` — for the reason
    /// ``privacyPolicy`` is: edit the page there rather than pointing this
    /// somewhere else, so the text a reviewer opens and the text in the
    /// repository cannot drift.
    static let termsAndConditions = PageLanguage.app.termsAndConditions

    // swiftlint:enable force_unwrapping
}
