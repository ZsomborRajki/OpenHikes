//
//  WikidataPlaceLookup.swift
//  OpenHikes
//
//  The place cards' one way to Wikipedia, and what it has already answered:
//  kept for the launch, in memory and nowhere else (see ``WikidataPlace``), so
//  a reopened card has its section in its first pass.
//
//  *Nothing to show* is an answer and is kept. A failure is not, nor is what a
//  question cut short by a closed card answered. An article whose photograph
//  failed is drawn by the next card at once, and asked for again.
//

import OrderedCollections
import os
import SwiftUI

final class WikidataPlaceLookup {
    /// How many items' answers are kept. With its picture an answer is a
    /// hundred kilobytes or so.
    static let capacity = 32

    private static let logger = Logger(subsystem: "OpenHikes", category: "Places")

    private let source: any WikidataPlaceSourcing
    /// Every answer kept, `nil` for *nothing to show*, oldest first.
    private var answers: OrderedDictionary<String, WikidataPlace?> = [:]

    init(source: any WikidataPlaceSourcing) {
        self.source = source
    }

    /// What an earlier question about `item` answered, or `nil` when it has not
    /// been answered or there was nothing to show.
    func answered(_ item: String) -> WikidataPlace? {
        answers[item].flatMap(\.self)
    }

    /// What a card about `item` draws. A card the maker hands another place
    /// keeps its state, so `described` counts only when it is about `item`.
    func shown(for item: String?, described: WikidataPlace?) -> WikidataPlace? {
        guard let item else { return nil }
        if let described, described.item == item { return described }
        return answered(item)
    }

    /// A photograph's picture at the width it was fetched at, decoded off the
    /// main actor, or `nil` for bytes that are not one.
    @concurrent
    static func image(from data: Data) async -> Image? {
        guard let cgImage = PhotoDownsampling.image(from: data, maxPixelSize: CommonsPhotoQuery.thumbnailWidth) else {
            return nil
        }
        return Image(decorative: cgImage, scale: 1)
    }

    /// The same picture, handed to `show` only while the task that asked still
    /// owns the card's photograph: a decode cannot be cut short, and a card
    /// handed another place starts the next without waiting.
    static func image(from data: Data, show: (Image?) -> Void) async {
        let image = await image(from: data)
        guard !Task.isCancelled else { return }
        show(image)
    }

    /// What there is to show about `item`, asked once per launch, and again
    /// while its photograph has failed. `nil` too for a question that failed or
    /// was cut short, which is not kept.
    func place(_ item: String) async -> WikidataPlace? {
        if let answered = answers[item], answered?.isComplete ?? true { return answered }
        do {
            let place = try await source.place(item)
            // Cancelled by a card that closed, so it may be less than there is.
            guard !Task.isCancelled else { return nil }
            keep(place, for: item)
            return place
        } catch where Task.isCancelled || error is CancellationError {
            return nil
        } catch {
            Self.logger.info(
                "Wikidata could not be asked about a place: \(String(describing: error), privacy: .public)"
            )
            return nil
        }
    }

    private func keep(_ place: WikidataPlace?, for item: String) {
        // An item answered again keeps its place in the order. `updateValue`
        // keeps a `nil` for *nothing to show*, which the subscript would read
        // as a removal.
        answers.updateValue(place, forKey: item)
        if answers.count > Self.capacity {
            answers.removeFirst()
        }
    }
}

// `nonisolated`, because `@Entry` writes its key as a type nested in this
// extension: see *Concurrency* in `AGENTS.md`.
nonisolated extension EnvironmentValues {
    /// What the place cards ask Wikipedia through, set once by the app's root
    /// view, or `nil` for a launch that must not ask: see
    /// ``OpenHikesModel/makeWikidataLookup()``.
    @Entry var wikidataLookup: WikidataPlaceLookup?
}
