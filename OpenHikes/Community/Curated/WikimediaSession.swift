//
//  WikimediaSession.swift
//  OpenHikes
//
//  The one URLSession every Wikimedia caller reaches the network through:
//  ``WikimediaCommonsSource``, ``WikidataPlaceSource`` and
//  ``CommonsPhotoRefetch``. One, so that ``WikimediaSessionTests`` holds the
//  configuration for all three.
//
//  Ephemeral and with no URL cache, because what is kept is kept by its owner
//  on its own terms, and Wikipedia's words, under CC BY-SA, not at all. Refused
//  over Low Data Mode. And it sends the app's User-Agent, which Wikimedia's
//  robot policy asks for: a header the session adds is one a redirect cannot
//  lose.
//

import Foundation

nonisolated enum WikimediaSession {
    /// The seam a suite replaces in each caller: a request in, the body and the
    /// HTTP status out.
    typealias Transport = @Sendable (URLRequest) async throws -> (Data, Int)

    /// See this file's header.
    static func configuration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.allowsConstrainedNetworkAccess = false
        configuration.urlCache = nil
        configuration.httpAdditionalHeaders = ["User-Agent": TileCache.userAgent]
        return configuration
    }

    static let session = URLSession(configuration: configuration())

    /// What each caller asks through when no suite has handed it a transport.
    static let transport: Transport = { request in
        let (data, response) = try await session.data(for: request)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }
}
