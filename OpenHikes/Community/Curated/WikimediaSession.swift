//
//  WikimediaSession.swift
//  OpenHikes
//
//  The one URLSession every Wikimedia caller reaches the network through:
//  a route's or an area's photographs (``WikimediaCommonsSource``), a place
//  card's Wikipedia and photograph (``WikidataPlaceSource``) and a saved
//  Commons copy downloaded again (``CommonsPhotoRefetch``).
//
//  It is ephemeral and keeps no URL cache, because what is kept is kept by
//  its owner on its own terms (``CommonsPhotoStore``, the photo store) or not
//  at all (Wikipedia's words, under CC BY-SA, live in memory alone). It is
//  refused over Low Data Mode, because a dozen photographs are megabytes a
//  hiker who turned that on did not ask to spend, and the rest of a place's
//  card is less than its picture. And it sends the app's User-Agent, which
//  Wikimedia's robot policy asks for: a header the session adds on its own
//  is one a redirect cannot lose. See *OpenStreetMap and Wikimedia Commons*
//  in the repository instructions.
//
//  Each caller once built its own copy of this session, and no suite could
//  read a private one, so an edit to one copy could drop the Low Data
//  refusal while every test still passed. ``WikimediaSessionTests`` pins the
//  one configuration here.
//

import Foundation

/// The session and the default transport every Wikimedia caller shares.
nonisolated enum WikimediaSession {
    /// The seam a suite replaces in each caller: a request in, the body and
    /// the HTTP status out. Nothing that reaches Wikimedia may do so from a
    /// test.
    typealias Transport = @Sendable (URLRequest) async throws -> (Data, Int)

    /// Ephemeral, uncached, refused over Low Data Mode and carrying the app's
    /// User-Agent — see this file's header.
    static func configuration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.allowsConstrainedNetworkAccess = false
        configuration.urlCache = nil
        configuration.httpAdditionalHeaders = ["User-Agent": TileCache.userAgent]
        return configuration
    }

    /// The one session, built from ``configuration()``.
    static let session = URLSession(configuration: configuration())

    /// What each caller asks through when no suite has handed it a transport.
    static let transport: Transport = { request in
        let (data, response) = try await session.data(for: request)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }
}
