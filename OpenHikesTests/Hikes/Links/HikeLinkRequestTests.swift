//
//  HikeLinkRequestTests.swift
//  OpenHikesTests
//
//  *Share Link* and *Stop Sharing Link* as a hike's screen shows them: what
//  comes up, what is copied, and that a request overtaken by another shows
//  nothing. The writes are `HikeLinkSharingTests`.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

@Suite("Share Link on a hike's screen")
@MainActor
struct HikeLinkRequestTests {
    // MARK: Fixtures

    private let context: ModelContext
    private let hike: Hike
    private let copies = Copies()

    init() throws {
        context = try Fixture.modelContext()
        hike = Fixture.hike(in: context)
        try context.save()
    }

    private func source() -> HikeLinkDocument.Source {
        HikeLinkDocument.Source(hike: hike, route: hike.route, distanceMeters: hike.distanceMeters, places: [])
    }

    private func makeRequest() -> HikeLinkRequest {
        let sink = copies
        return HikeLinkRequest(copy: { sink.values.append($0) })
    }

    // MARK: Making a link

    @Test("a link made is copied and shown, under the hike's name, and closing rests the request")
    func showsTheLink() async throws {
        let publisher = StubHikeLinkPublisher()
        let request = makeRequest()
        await request.share(hike, source: source(), through: HikeLinkSharing(publisher: publisher)).value

        let linkID = try #require(publisher.published.first)
        #expect(request.stage == .ready)
        #expect(copies.values == ["https://openhikes.app/\(linkID)"])
        #expect(request.link == copies.values.first)
        #expect(request.linkTitle == hike.displayTitle)
        request.close()
        #expect(request.stage == .idle)
    }

    @Test("a failure is shown, and nothing is copied")
    func showsTheFailure() async {
        let request = makeRequest()
        let sharing = HikeLinkSharing(publisher: StubHikeLinkPublisher(publishFailure: .notSignedIn))
        await request.share(hike, source: source(), through: sharing).value

        #expect(request.stage == .failed(.notSignedIn))
        #expect(request.failure == .notSignedIn)
        #expect(copies.values.isEmpty)
    }

    @Test("a request overtaken by another shows nothing of its own")
    func overtakenRequest() async {
        let gate = HikeLinkPublishGate()
        let request = makeRequest()
        let sharing = HikeLinkSharing(publisher: StubHikeLinkPublisher(gate: gate))
        let share = request.share(hike, source: source(), through: sharing)
        await gate.waitForArrival()
        request.askToStop()
        await gate.open()
        await share.value

        #expect(request.stage == .confirmingStop)
        #expect(copies.values.isEmpty)
    }

    // MARK: Stopping

    @Test("a stop that fails says so, and one that lands rests the request")
    func stopOutcome() async {
        let request = makeRequest()
        let working = HikeLinkSharing(publisher: StubHikeLinkPublisher())
        await request.share(hike, source: source(), through: working).value

        let refusing = HikeLinkSharing(publisher: StubHikeLinkPublisher(withdrawFailure: .unreachable))
        await request.stop(hike, through: refusing)
        #expect(request.stage == .failed(.unreachable))

        await request.stop(hike, through: working)
        #expect(request.stage == .idle)
    }
}

/// What the request copied, in order.
@MainActor
private final class Copies {
    var values: [String] = []
}
