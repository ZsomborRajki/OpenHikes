//
//  CuratedTrailNoticeTests.swift
//  OpenHikesTests
//
//  Which outcomes of a search the caption under *Search this area* speaks
//  about. The wording is not asserted, only which sentences differ and which
//  are warnings.
//

import Foundation
@testable import OpenHikes
import Testing

@Suite("Curated trail notice")
struct CuratedTrailNoticeTests {
    @Test("a question that did not ask says nothing")
    func notAskedSaysNothing() {
        #expect(CuratedTrailOutcome.notAsked.notice == nil)
    }

    /// An empty caption would read as a search that did not run.
    @Test("an area with no trails in it says so")
    func anEmptyAreaSaysSo() {
        #expect(CuratedTrailOutcome.trails(0).notice == .noTrailsHere)
    }

    @Test("trails that arrived say nothing")
    func trailsSayNothing() {
        #expect(CuratedTrailOutcome.trails(1).notice == nil)
        #expect(CuratedTrailOutcome.trails(25).notice == nil)
    }

    @Test("a refusal is carried through as itself")
    func anOutageIsCarriedThrough() {
        let outage = CuratedTrailOutage.rateLimited(retryAfter: 60)

        #expect(CuratedTrailOutcome.outage(outage).notice == .outage(outage))
        #expect(CuratedTrailOutcome.outage(.unavailable).notice == .outage(.unavailable))
    }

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

        #expect(CuratedTrailOutcome.partial(.unavailable).notice == incomplete)
        #expect(CuratedTrailOutcome.partial(rateLimited).notice == .incomplete(rateLimited))
        #expect(incomplete.text != CuratedTrailNotice.outage(.unavailable).text)
        #expect(incomplete.text != CuratedTrailNotice.noTrailsHere.text)
        #expect(CuratedTrailNotice.incomplete(rateLimited).text == CuratedTrailNotice.outage(rateLimited).text)
        #expect(incomplete.isWarning)
    }
}
