//
//  LogOnlyErrorTests.swift
//  OpenHikesTests
//

import CloudKit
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
        #expect(SquareArchiveServer.Failure.status(503).publicLogText == "status(503)")
        #expect(TrackJournalError.io("NSCocoaErrorDomain 640").publicLogText == "io(\"NSCocoaErrorDomain 640\")")
    }

    /// These lines are public. A Commons search's address holds the coordinate
    /// it was asked about, a place card's the place that was opened, and a map
    /// square's its zoom, column and row.
    @Test("a failed request's address stays out of the log", arguments: [
        ("https://commons.wikimedia.org/w/api.php?ggscoord=47.4979%7C19.0402", "47.4979"),
        ("https://www.wikidata.org/w/api.php?action=wbgetentities&ids=Q163919", "Q163919"),
        ("https://de.wikipedia.org/api/rest_v1/page/summary/Watzmann", "Watzmann"),
        ("https://tiles.openhikes.app/trails1-20261210/10/566/361.mvt", "10/566/361"),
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

    /// A saved tile is named by its map and its square.
    @Test("a file that could not be read is not named")
    func leavesTheFileOut() throws {
        let tile = "osm_14_9056_5776.png"
        let missing = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString)-\(tile)")
        let error = try #require(throws: CocoaError.self) { try Data(contentsOf: missing) }

        #expect(error.localizedDescription.contains(tile))
        #expect(error.publicLogText == "NSCocoaErrorDomain 260, NSPOSIXErrorDomain 2")
    }

    /// CloudKit's own sentence names the record, and a link's is all it takes
    /// to open the hike.
    @Test("a record that could not be had is not named")
    func leavesTheRecordOut() {
        let recordID = CKRecord.ID(recordName: "3kTz9QeW1bVnR7sLpX2cYd")
        let error = CKError(.unknownItem, userInfo: [
            NSLocalizedDescriptionKey: "Error fetching record \(recordID) from server: Record not found",
            NSUnderlyingErrorKey: NSError(domain: "CKInternalErrorDomain", code: 2003),
        ])

        #expect(error.localizedDescription.contains(recordID.recordName))
        #expect(error.publicLogText == "CKErrorDomain 11, CKInternalErrorDomain 2003")
    }
}
