//
//  OpenHikeIntentTests.swift
//  OpenHikesTests
//
//  What "open this hike" asks of ``HikeOpenRequests`` from outside the view tree,
//  and which request waits for a view there is not yet. From the link on it is a
//  widget's tap, with nothing of its own to test, and what the feed underneath
//  promises a reader is `EventFeedTests`'.
//

import AppIntents
import Foundation
@testable import OpenHikes
import OpenHikesShared
import Synchronization
import Testing

@Suite("Opening a hike from outside the view tree")
@MainActor
struct OpenHikeIntentTests {
    @Test("a request arrives as a link the widget's own router understands")
    func requestIsAWidgetDeepLink() async throws {
        let requests = HikeOpenRequests()
        let reader = FeedReader(requests.links())
        let id = UUID()

        requests.open(hikeID: id)
        await settleDelegateHop(until: "the link to be read") { !reader.received.isEmpty }

        let url = try #require(reader.received.last)
        #expect(TrailWidgetDeepLink.destination(from: url) == .hike(id))
    }

    @Test("the same hike asked for twice is two requests, and a different one its own")
    func eachAskIsARequest() async {
        let requests = HikeOpenRequests()
        let reader = FeedReader(requests.links())
        let first = UUID()
        let second = UUID()

        requests.open(hikeID: first)
        requests.open(hikeID: first)
        requests.open(hikeID: second)
        await settleDelegateHop(until: "all three links to be read") { reader.received.count == 3 }

        let destinations = reader.received.map(TrailWidgetDeepLink.destination(from:))
        #expect(destinations == [.hike(first), .hike(first), .hike(second)])
    }

    // MARK: - With nobody reading

    /// What ``OpenHikesView`` reads by, with a marker to wait on.
    private func reader(of requests: HikeOpenRequests) -> MarkedFeedReader<URL> {
        MarkedFeedReader { requests.links(into: $0) { .message($0) } }
    }

    private func destinations(_ reader: MarkedFeedReader<URL>) async -> [TrailWidgetDeepLink.Destination?] {
        await reader.drain()
        return reader.received.map(TrailWidgetDeepLink.destination(from:))
    }

    /// What a reader that joins now is handed, before it leaves again.
    private func handedOver(by requests: HikeOpenRequests) async -> [TrailWidgetDeepLink.Destination?] {
        await destinations(reader(of: requests))
    }

    /// The process may have been launched for the request, with no view yet.
    @Test("a request made before anyone listened is handed to the first listener, ahead of later ones")
    func aLateListenerIsHandedTheRequest() async {
        let requests = HikeOpenRequests()
        let early = UUID()
        let late = UUID()

        requests.open(hikeID: early)
        let first = reader(of: requests)
        requests.open(hikeID: late)

        #expect(await destinations(first) == [.hike(early), .hike(late)])
    }

    @Test("a request kept is handed over once, and a root view built again opens nothing")
    func aRequestKeptIsHandedOverOnce() async {
        let requests = HikeOpenRequests()
        requests.open(hikeID: UUID())
        let first = reader(of: requests)

        #expect(await handedOver(by: requests).isEmpty, "beside the first")
        await first.drain()
        #expect(first.received.count == 1)
    }

    @Test("a request somebody read is not kept as well")
    func aRequestReadIsNotKept() async {
        let requests = HikeOpenRequests()
        let first = reader(of: requests)
        let id = UUID()
        requests.open(hikeID: id)

        #expect(await destinations(first) == [.hike(id)])
        #expect(await handedOver(by: requests).isEmpty)
    }

    /// The system can take a scene away in the background and make another.
    @Test("a request made after the last listener left waits for the next")
    func aRequestBetweenListenersIsKept() async {
        let requests = HikeOpenRequests()
        let id = UUID()

        #expect(await handedOver(by: requests).isEmpty)
        requests.open(hikeID: id)

        #expect(await handedOver(by: requests) == [.hike(id)])
        #expect(await handedOver(by: requests).isEmpty)
    }

    @Test("of the requests made with nobody listening, the last is kept")
    func theLastRequestIsKept() async {
        let requests = HikeOpenRequests()
        requests.open(hikeID: UUID())
        requests.openRecording()
        #expect(await handedOver(by: requests) == [.recording])

        let id = UUID()
        requests.openRecording()
        requests.open(hikeID: id)
        #expect(await handedOver(by: requests) == [.hike(id)])
    }

    /// Asked as the request is handed over and not as it is made, and only of
    /// one that had to be kept.
    @Test("a request that no longer holds is let go of")
    func aRequestThatNoLongerHoldsIsLetGoOf() async {
        let requests = HikeOpenRequests()
        let holds = Mutex(true)
        requests.open(hikeID: UUID(), keptWhile: { holds.withLock(\.self) })
        holds.withLock { $0 = false }
        let first = reader(of: requests)
        #expect(await destinations(first).isEmpty)

        let id = UUID()
        requests.open(hikeID: id, keptWhile: { holds.withLock(\.self) })
        #expect(await destinations(first) == [.hike(id)])
    }

    /// A tap on the Live Activity is newer than the trail Siri was asked for.
    @Test("a link the app is opened with takes the place of the request kept")
    func aLinkReplacesTheRequestKept() async {
        let requests = HikeOpenRequests()
        requests.open(hikeID: UUID())

        requests.forgetKept()

        #expect(await handedOver(by: requests).isEmpty)
    }

    // MARK: - From an intent

    /// Set the indexed entity through OpenIntent, then call perform through
    /// AppIntent as the system does.
    private func spotlightIntent<Intent: OpenIntent>(
        _ type: Intent.Type,
        target: HikeEntity
    ) -> some AppIntent where Intent.Value == HikeEntity {
        #expect(type.isDiscoverable)
        var intent = type.init()
        intent.target = target
        return intent
    }

    @Test("a Spotlight result reaches the first scene once, even when the intent runs before launch finishes")
    func spotlightOpensItsTarget() async throws {
        let requests = HikeOpenRequests()
        let coordinator = try coordinator(opening: requests)
        let entity = hike()
        try await HikeIntentContext.$override.withValue(coordinator) {
            _ = try await spotlightIntent(OpenSavedHikeIntent.self, target: entity).perform()
        }

        #expect(await handedOver(by: requests) == [.hike(entity.id)])
        #expect(await handedOver(by: requests).isEmpty)
    }

    @Test("Spotlight opens the requested hike while a scene is already listening")
    func spotlightWithAListener() async throws {
        let requests = HikeOpenRequests()
        let coordinator = try coordinator(opening: requests)
        let scene = reader(of: requests)
        let entity = hike()
        try await HikeIntentContext.$override.withValue(coordinator) {
            _ = try await spotlightIntent(OpenSavedHikeIntent.self, target: entity).perform()
        }

        #expect(await destinations(scene) == [.hike(entity.id)])
    }

    @Test("a saved Open Hike shortcut keeps its hike parameter")
    func savedShortcutOpensItsHike() async throws {
        let requests = HikeOpenRequests()
        let coordinator = try coordinator(opening: requests)
        let intent = OpenHikeIntent()
        let entity = hike()
        intent.hike = entity
        await HikeIntentContext.$override.withValue(coordinator) {
            _ = await intent.perform()
        }

        #expect(await handedOver(by: requests) == [.hike(entity.id)])
    }

    private func coordinator(opening requests: HikeOpenRequests) throws -> HikeIntentCoordinator {
        let container = try Fixture.modelContainer()
        return HikeIntentCoordinator(
            recorder: Fixture.recorder(in: container),
            container: container,
            openRequests: requests
        )
    }

    /// The view tree decides whether the hike still exists.
    private func hike() -> HikeEntity {
        HikeEntity(
            SharedHikeSummary(id: UUID(), name: "Rennsteig", date: .now, distanceMeters: 0, durationSeconds: nil)
        )
    }
}
