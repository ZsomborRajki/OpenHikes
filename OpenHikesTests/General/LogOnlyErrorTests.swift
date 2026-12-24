//
//  LogOnlyErrorTests.swift
//  OpenHikesTests
//

import Foundation
@testable import OpenHikes
import Testing

@Suite("Errors only the log names")
struct LogOnlyErrorTests {
    @Test("a log line has the case and what it holds")
    func namesTheCase() {
        #expect(TrailGraphProviderError.server(statusCode: 503).publicLogText == "server(statusCode: 503)")
        #expect(CommonsPhotoFailure.refused(code: "badvalue").publicLogText == "refused(code: \"badvalue\")")
        #expect(CuratedElevationFailure.tooLong.publicLogText == "tooLong")
        #expect(WikidataPlaceFailure.refused(code: "maxlag").publicLogText == "refused(code: \"maxlag\")")
    }

    /// These lines are public. A Commons search's address holds the coordinate
    /// it was asked about, and a place card's the place that was opened.
    @Test("a failed request's address stays out of the log", arguments: [
        ("https://commons.wikimedia.org/w/api.php?ggscoord=47.4979%7C19.0402", "47.4979"),
        ("https://www.wikidata.org/w/api.php?action=wbgetentities&ids=Q163919", "Q163919"),
        ("https://de.wikipedia.org/api/rest_v1/page/summary/Watzmann", "Watzmann"),
    ])
    func leavesTheAddressOut(address: String, telling: String) throws {
        let error = URLError(.timedOut, userInfo: [
            NSURLErrorFailingURLErrorKey: try #require(URL(string: address)),
            NSLocalizedDescriptionKey: "The request timed out.",
        ])

        #expect(String(describing: error).contains(telling))
        #expect(error.publicLogText == "The request timed out.")
    }

    /// A Wikidata answer files an item under its id, so the decoder's path to
    /// what it could not read names the place.
    @Test("where an answer could not be read stays out of the log")
    func leavesTheDecodersPathOut() throws {
        let error = try #require(throws: DecodingError.self) {
            try WikidataQuery.entity(from: Data(#"{"entities":{"Q163919":[]}}"#.utf8))
        }

        #expect(String(describing: error).contains("Q163919"))
        #expect(!error.publicLogText.contains("Q163919"))
    }
}
