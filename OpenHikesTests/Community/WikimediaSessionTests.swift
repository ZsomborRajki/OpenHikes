//
//  WikimediaSessionTests.swift
//  OpenHikesTests
//
//  The one session every Wikimedia caller reaches the network through is
//  refused over Low Data Mode, keeps no URL cache and sends the app's
//  User-Agent — the promises *OpenStreetMap and Wikimedia Commons* makes.
//  Every other suite replaces the transport, so this is the only one that
//  reads the configuration. Nothing here sends a request. See
//  ``WikimediaSession``.
//

import Foundation
@testable import OpenHikes
import Testing

@Suite("Wikimedia session")
struct WikimediaSessionTests {
    @Test("The configuration refuses Low Data Mode, caches nothing and sends the User-Agent")
    func configuration() {
        expectWikimediaTerms(WikimediaSession.configuration())
    }

    @Test("The shared session is built from that configuration")
    func sharedSession() {
        expectWikimediaTerms(WikimediaSession.session.configuration)
    }

    private func expectWikimediaTerms(_ configuration: URLSessionConfiguration) {
        #expect(!configuration.allowsConstrainedNetworkAccess)
        #expect(configuration.urlCache == nil)
        #expect(configuration.httpAdditionalHeaders?["User-Agent"] as? String == TileCache.userAgent)
    }
}
