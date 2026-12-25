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
    private let clock = HikeLinkTestClock()

    init() throws {
        context = try Fixture.modelContext()
        hike = Fixture.hike(in: context)
        try context.save()
    }

    private func source() -> HikeLinkDocument.Source {
        HikeLinkDocument.Source(hike: hike, route: hike.route, distanceMeters: hike.distanceMeters)
    }

    private func sharing(_ publisher: StubHikeLinkPublisher) -> HikeLinkSharing {
        HikeLinkSharing(publisher: publisher, now: clock.reading)
    }

    private func makeRequest() -> HikeLinkRequest {
        let sink = copies
        return HikeLinkRequest(copy: { sink.values.append($0) })
    }

    // MARK: Making a link

    @Test("a link made is shown under the hike's name, and copied only as it is handed out")
    func showsTheLink() async throws {
        let publisher = StubHikeLinkPublisher()
        let request = makeRequest()
        await request.share(hike, source: source(), through: sharing(publisher)).value

        let linkID = try #require(publisher.published.first)
        #expect(request.stage == .ready("https://openhikes.app/\(linkID)"))
        #expect(request.linkTitle == hike.displayTitle)
        #expect(copies.values.isEmpty, "nothing is copied before the share sheet comes up")
        #expect(request.handOut() == "https://openhikes.app/\(linkID)")
        #expect(copies.values == ["https://openhikes.app/\(linkID)"])
        request.close()
        #expect(request.stage == .idle)
        #expect(request.handOut() == nil, "a request at rest hands nothing out")
    }

    @Test("a failure is shown, and nothing is copied")
    func showsTheFailure() async {
        let request = makeRequest()
        let sharing = sharing(StubHikeLinkPublisher(publishFailure: .notSignedIn))
        await request.share(hike, source: source(), through: sharing).value

        #expect(request.stage == .failed(.notSignedIn))
        #expect(request.handOut() == nil)
        #expect(copies.values.isEmpty)
    }

    @Test("a request overtaken by another shows nothing of its own")
    func overtakenRequest() async {
        let gate = TestGate()
        let request = makeRequest()
        let sharing = sharing(StubHikeLinkPublisher(gate: gate))
        let share = request.share(hike, source: source(), through: sharing)
        await settleDelegateHop(until: "the save is held") { gate.isHolding }
        request.askToStop()
        gate.open()
        await share.value

        #expect(request.stage == .confirmingStop)
        #expect(copies.values.isEmpty)
    }

    @Test("leaving the row while a transition runs prevents a copy and presentation")
    func leftDuringTransition() async {
        let request = makeRequest()
        await request.share(hike, source: source(), through: sharing(StubHikeLinkPublisher())).value
        let retry = request.afterTransition { current in
            Issue.record("A departed row tried to present")
            _ = current.handOut()
        }
        request.leaveScreen()
        retry()

        #expect(request.stage == .idle)
        #expect(copies.values.isEmpty)
    }

    @Test("only the current request can present after a transition, even for the same link")
    func replacedDuringTransition() async {
        let request = makeRequest()
        let sharing = sharing(StubHikeLinkPublisher())
        await request.share(hike, source: source(), through: sharing).value
        let first = request.afterTransition { _ = $0.handOut() }
        await request.share(hike, source: source(), through: sharing).value
        let latest = request.afterTransition { _ = $0.handOut() }

        first()
        #expect(copies.values.isEmpty)
        latest()
        #expect(copies.values.count == 1)
    }

    // MARK: Stopping

    @Test("a stop that fails says so, one that keeps a name says so, and one that lands rests the request")
    func stopOutcome() async {
        let request = makeRequest()
        let working = sharing(StubHikeLinkPublisher())
        await request.share(hike, source: source(), through: working).value

        let refusing = sharing(StubHikeLinkPublisher(withdrawFailure: .unreachable))
        await request.stop(hike, through: refusing)
        #expect(request.stage == .failed(.unreachable))

        await request.stop(hike, through: working)
        #expect(request.stage == .idle)

        context.insert(HikeShareLink(linkID: HikeLink.makeID(), hikeID: hike.id, digest: "", createdAt: clock.now))
        try? context.save()
        await request.stop(hike, through: working)
        #expect(request.stage == .failed(.stillSaving))
    }
}

/// What the request copied, in order.
@MainActor
private final class Copies {
    var values: [String] = []
}
