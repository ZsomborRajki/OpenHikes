//
//  CuratedTrailNoticeTests.swift
//  OpenHikesTests
//
//  The caption under *Search this area*. The wording is not asserted, only which
//  sentences differ and which are warnings. When there is one is decided, and
//  tested, in ``MergedCommunityTransport``.
//

import Foundation
@testable import OpenHikes
import Testing

@Suite("Curated trail notice")
struct CuratedTrailNoticeTests {
    @Test("an empty area and a refusal are not the same sentence")
    func theTwoNoticesDiffer() {
        let empty = CuratedTrailNotice.noTrailsHere
        let refused = CuratedTrailNotice.outage(.unavailable)

        #expect(!empty.text.isEmpty)
        #expect(empty.text != refused.text)
        #expect(empty.symbolName != refused.symbolName)
        #expect(!empty.isWarning)
        #expect(refused.isWarning)
    }

    /// The list under it has trails, so it must not call them unavailable. A
    /// rate-limited Overpass keeps its own sentence, which says what to do.
    @Test("part of the trails says some are missing, and is a warning")
    func aPartSaysSomeAreMissing() {
        let rateLimited = CuratedTrailOutage.rateLimited(retryAfter: 60)
        let incomplete = CuratedTrailNotice.incomplete(.unavailable)

        #expect(incomplete.text != CuratedTrailNotice.outage(.unavailable).text)
        #expect(incomplete.text != CuratedTrailNotice.noTrailsHere.text)
        #expect(CuratedTrailNotice.incomplete(rateLimited).text == CuratedTrailNotice.outage(rateLimited).text)
        #expect(incomplete.isWarning)
    }
}
