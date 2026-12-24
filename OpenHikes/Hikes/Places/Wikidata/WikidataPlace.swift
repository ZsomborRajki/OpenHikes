//
//  WikidataPlace.swift
//  OpenHikes
//
//  What Wikipedia says about a place OpenStreetMap links to Wikidata. The
//  element's `wikidata` tag names the item, and the item names the article in
//  each language: an exact link, never a search near the place.
//
//  - **Shown, never kept.** The words are Wikipedia's, under CC BY-SA, and the
//    photograph is its author's, under the license Commons names. Both are
//    drawn with their credit and their link, and neither is copied into a hike,
//    a shared file or a community upload. Only the item is written down,
//    because it is OpenStreetMap's fact.
//  - **Asked when a card opens, never for a list.** The answer is kept in
//    memory for the launch: see ``WikidataPlaceLookup``.
//  - **Either half is worth showing alone.** Most linked huts have a photograph
//    and no article in a language the hiker reads.
//

import Foundation

/// What a place card shows from Wikimedia: the article, the item's photograph,
/// or both, and never neither.
nonisolated struct WikidataPlace: Equatable, Sendable {
    /// The Wikidata item asked about, which a card holds this answer against.
    let item: String
    /// `nil` for an item with no article in any of the hiker's languages.
    let article: WikipediaArticle?
    /// `nil` for an item that names no image, names one this app may not show,
    /// or whose picture did not arrive.
    let photo: WikidataPhoto?
    /// `false` when the item names a photograph that could not be had for now,
    /// so the answer is drawn and asked for again: see ``WikidataPlaceLookup``.
    let isComplete: Bool

    init?(item: String, article: WikipediaArticle?, photo: WikidataPhoto?, isComplete: Bool = true) {
        guard article != nil || photo != nil else { return nil }
        self.item = item
        self.article = article
        self.photo = photo
        self.isComplete = isComplete
    }

    /// Where what the section shows comes from. A photograph with no article is
    /// Commons', and *From Wikipedia* would claim words the section does not
    /// have.
    var heading: String {
        article == nil
            ? String(localized: "From Wikimedia Commons")
            : String(localized: "From Wikipedia")
    }
}

nonisolated struct WikipediaArticle: Equatable, Sendable {
    var title: String
    /// The article's opening, as bounded plain text: see
    /// ``WikidataQuery/article(from:language:)``.
    var extract: String
    var url: URL
    /// The code of its Wikipedia, which is its host name: `zh-yue` for
    /// Cantonese's.
    var language: String
}

/// The photograph a Wikidata item names, and the credit it is owed.
nonisolated struct WikidataPhoto: Equatable, Sendable {
    var credit: CommonsPhotoCredit
    /// The thumbnail's bytes, decoded only where they are drawn: a few dozen of
    /// these held as bitmaps would be a hundred megabytes.
    var imageData: Data
}

/// Where a place card's Wikipedia section comes from. A protocol, because the
/// live conformance reaches three Wikimedia services and no suite may.
nonisolated protocol WikidataPlaceSourcing: Sendable {
    /// What Wikipedia and Commons have about `item`, or `nil` when there is
    /// nothing to show or the item no longer exists.
    ///
    /// Throws when the answer could not be had, a photograph that failed with
    /// no article beside it included. One that failed beside an article is
    /// answered with the article, and is not ``WikidataPlace/isComplete``.
    /// ``WikidataPlaceLookup`` keeps `nil` and complete answers, and asks for
    /// the rest again.
    @concurrent
    func place(_ item: String) async throws -> WikidataPlace?
}

/// Why asking produced nothing usable.
nonisolated enum WikidataPlaceFailure: LogOnlyError, Equatable {
    /// MediaWiki's code alone, because its `info` names the item asked about.
    case refused(code: String)
    case server(statusCode: Int)
}
