//
//  WikidataPlaceSource.swift
//  OpenHikes
//
//  Wikidata, Wikipedia and Commons, asked what they know about one place: the
//  item first, then the article's summary and the picture's details together,
//  and last the picture. Wikimedia asks for one Action API request at a time,
//  and the summary is on another API, so at most one is ever in flight here.
//
//  - **What cannot be shown is no picture**: no image, a license this app
//    cannot honor, bytes that are not a picture. The article is shown without
//    it.
//  - **A failure is not an answer.** The item or the article failing throws. A
//    picture failing beside an article gives an answer marked incomplete, and
//    alone it throws: `nil` would be kept as *nothing to show* and hide the
//    section for the launch.
//  - **What is sent** is the item's id, the article's title, the picture's file
//    name and the app's User-Agent, never the hiker's position. Which place a
//    hiker reads about can still say where they are, and the privacy policy
//    says so. Nothing is sent in Low Data Mode.
//

import Foundation
import OpenHikesData
import os

nonisolated struct WikidataPlaceSource: WikidataPlaceSourcing {
    /// The seam a suite replaces: nothing here may reach the network from a
    /// test.
    typealias Transport = WikimediaSession.Transport

    private static let notFound = 404

    private static let logger = Logger(subsystem: "OpenHikes", category: "Places")

    /// The Wikipedias asked, in the order an article is chosen from: see
    /// ``WikidataQuery/languages(preferring:)``.
    let languages: [String]
    private let transport: Transport
    /// Where the photograph's Commons request waits its turn. Wikidata and
    /// Wikipedia are other services and are asked outside it.
    private let gate: CommonsRequestGate

    init(
        languages: [String] = WikidataQuery.languages(preferring: Locale.preferredLanguages),
        transport: Transport? = nil,
        gate: CommonsRequestGate? = nil
    ) {
        self.languages = languages
        self.gate = gate ?? .forSource(reachingNetwork: transport == nil)
        self.transport = transport ?? WikimediaSession.transport
    }

    @concurrent
    func place(_ item: String) async throws -> WikidataPlace? {
        let entity = try await WikidataQuery.entity(from: body(of: WikidataQuery.entity(item, languages: languages)))
        async let picture = photo(named: entity.image)
        let summary = try await article(in: entity)
        do {
            return WikidataPlace(item: item, article: summary, photo: try await picture)
        } catch {
            // A picture that could not be had is not a picture there is none
            // of.
            guard let summary else { throw error }
            Self.logger.info("A place's photograph failed: \(String(describing: error), privacy: .public)")
            return WikidataPlace(item: item, article: summary, photo: nil, isComplete: false)
        }
    }

    /// The summary of the first article `entity` links in ``languages``, or
    /// `nil` for no link, or a link to a page that has gone or is not an
    /// article.
    private func article(in entity: WikidataEntity) async throws -> WikipediaArticle? {
        guard let (language, title) = entity.article(in: languages),
              let summary = WikidataQuery.summary(of: title, language: language)
        else { return nil }
        let (data, statusCode) = try await transport(summary)
        guard statusCode != Self.notFound else { return nil }
        return try WikidataQuery.article(
            from: WikidataQuery.body(of: data, statusCode: statusCode),
            language: language
        )
    }

    /// The photograph named `name`, with its credit, or `nil` for one there is
    /// none of or this app may not show. Throws when it could not be had.
    private func photo(named name: String?) async throws -> WikidataPhoto? {
        guard let name else { return nil }
        let files = try await CommonsPhotoQuery.files(
            from: gate.run { try await commonsBody(of: CommonsPhotoQuery.imageInfo(ofFileTitled: name)) }
        )
        // `files(from:)` has already checked the license, the type, the size
        // and the host.
        guard let file = files.first else { return nil }
        let image = try await commonsBody(of: CommonsPhotoQuery.download(file.thumbnailURL))
        guard ImageDataFormat.detect(in: image) != nil else { return nil }
        return WikidataPhoto(credit: file.credit, imageData: image)
    }

    private func body(of request: URLRequest) async throws -> Data {
        let (data, statusCode) = try await transport(request)
        return try WikidataQuery.body(of: data, statusCode: statusCode)
    }

    /// A Commons answer. Not tried again after a busy one: the next card to
    /// open asks.
    private func commonsBody(of request: URLRequest) async throws -> Data {
        let (data, statusCode) = try await transport(request)
        return try CommonsPhotoQuery.body(of: data, statusCode: statusCode)
    }
}
