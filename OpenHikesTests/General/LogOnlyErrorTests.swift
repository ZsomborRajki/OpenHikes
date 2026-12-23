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
    }

    /// These lines are public, and a Commons search's address holds the
    /// coordinate it was asked about.
    @Test("a failed request's address stays out of the log")
    func leavesTheAddressOut() throws {
        let address = try #require(URL(string: "https://commons.wikimedia.org/w/api.php?ggscoord=47.4979%7C19.0402"))
        let error = URLError(.timedOut, userInfo: [
            NSURLErrorFailingURLErrorKey: address,
            NSLocalizedDescriptionKey: "The request timed out.",
        ])

        #expect(String(describing: error).contains("47.4979"))
        #expect(error.publicLogText == "The request timed out.")
    }
}
