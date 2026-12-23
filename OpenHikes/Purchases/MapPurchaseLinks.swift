//
//  MapPurchaseLinks.swift
//  OpenHikes
//
//  The pages the app has to be able to open: its privacy policy and terms, at
//  openhikes.app, and Apple's EULA. App Review checks that each one opens.
//
//  Ours open in the language the app speaks (``PageLanguage``). The GDPR asks
//  for a policy its reader can understand, and consumer law in several of the
//  countries the app is sold in asks for terms in the country's language. So a
//  new language's pages go up before the build that links them.
//

import Foundation

enum MapPurchaseLinks {
    // Constants, or built from a case's raw value, so a typo should fail the
    // tests here rather than quietly remove a link App Review requires.
    // swiftlint:disable force_unwrapping

    /// The languages the privacy policy and the terms are published in, and
    /// the one the app opens them in.
    ///
    /// The pages are the OpenHikes Web repository's. English is the site's
    /// root, and each translation is a folder named for its language:
    /// `/de/privacy/` translates `/privacy/`. `MapPurchaseLinksTests` fails on
    /// a language the app ships that is not a case here, and nothing in this
    /// repository can see a missing folder there.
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

        /// The localization the bundle chose, which every string on the screen
        /// linking a page was looked up in. Read once, because iOS relaunches
        /// an app whose language changes.
        static let app = Self(localization: Bundle.main.preferredLocalizations.first)

        /// A regional variant reads its language's pages, and a language with
        /// none reads the English ones. Portuguese has two sets: Brazil's,
        /// which `pt` with no region reads too, and Portugal's for every other
        /// region, as iOS falls back.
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
            URL(string: "https://openhikes.app/\(folder)privacy/")!
        }

        var termsAndConditions: URL {
            URL(string: "https://openhikes.app/\(folder)terms/")!
        }

        /// The site's root for English, and the language's folder for every
        /// other case, named by its raw value.
        private var folder: String {
            self == .english ? "" : "\(rawValue)/"
        }
    }

    /// Apple's standard EULA, which governs the subscription.
    ///
    /// Replace this only alongside a custom EULA uploaded in App Store
    /// Connect, because the two have to describe the same terms.
    static let termsOfUse = URL(
        string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/"
    )!

    /// The page has to be up before the app is submitted: a 404 here fails the
    /// review of the whole binary. App Privacy in App Store Connect takes the
    /// same address, each localization there the page of its own
    /// ``PageLanguage`` case.
    ///
    /// It is the one copy the iPhone and the Android app link. Edit the policy
    /// in the OpenHikes Web repository rather than pointing this somewhere
    /// else.
    static let privacyPolicy = PageLanguage.app.privacyPolicy

    /// This app's own terms, **not** ``termsOfUse``, which is Apple's EULA and
    /// governs the purchase alone. These hold what a hiker may publish to the
    /// community, the licence they grant by publishing it, and how to have
    /// something taken down.
    static let termsAndConditions = PageLanguage.app.termsAndConditions

    // swiftlint:enable force_unwrapping
}
