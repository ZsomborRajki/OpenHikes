//
//  TrailStopSearchRunTests.swift
//  OpenHikesTests
//
//  A stop search that is cancelled stops MapKit's request too.
//
//  `MKLocalSearch.start()` does not pass Swift cancellation on to MapKit, so a
//  closed sheet or a second tapped suggestion used to leave the first search
//  running to the end, against the app's search throttle. The search here holds
//  its answer until it is cancelled, and records that it was, which is the
//  evidence MapKit's own `cancel()` was reached.
//

import MapKit
@testable import OpenHikes
import Synchronization
import Testing

@Suite("Trail stop search run")
struct TrailStopSearchRunTests {
    @Test("Cancelling a held search cancels it and delivers nothing")
    func cancelCancelsTheSearch() async throws {
        let searches = HeldLocalSearches()
        let run = TrailStopSearchRun(makeSearch: searches.make)
        var delivered: [TrailStopSearchPick] = []

        run.resolve(MKLocalSearchCompletion(), near: nil) { delivered.append($0) }
        await settleDelegateHop(until: "the search started") { searches.started.count == 1 }
        let search = try #require(searches.started.first, "The run never started its search")
        run.cancel()
        await settleDelegateHop(until: "the search was cancelled") { search.wasCancelled }

        #expect(delivered.isEmpty)
        #expect(run.resolving == nil)
        #expect(!run.didFail)
    }

    @Test("A second tapped suggestion cancels the first search")
    func secondResolveCancelsTheFirst() async throws {
        let searches = HeldLocalSearches()
        let run = TrailStopSearchRun(makeSearch: searches.make)

        run.resolve(MKLocalSearchCompletion(), near: nil) { _ in Issue.record("Nothing was answered to deliver") }
        await settleDelegateHop(until: "the first search started") { searches.started.count == 1 }
        run.resolve(MKLocalSearchCompletion(), near: nil) { _ in Issue.record("Nothing was answered to deliver") }
        await settleDelegateHop(until: "the second search started") { searches.started.count == 2 }
        let started = searches.started
        try #require(started.count == 2, "The run did not start both searches")
        let (first, second) = (started[0], started[1])

        #expect(first.wasCancelled)
        #expect(!second.wasCancelled)
        run.end()
        await settleDelegateHop(until: "the second search was cancelled") { second.wasCancelled }
    }

    @Test("Closing the sheet cancels the search in flight")
    func endCancelsTheSearch() async throws {
        let searches = HeldLocalSearches()
        let run = TrailStopSearchRun(makeSearch: searches.make)
        run.begin(.newStop)

        run.resolve(MKLocalSearchCompletion(), near: nil) { _ in Issue.record("Nothing was answered to deliver") }
        await settleDelegateHop(until: "the search started") { searches.started.count == 1 }
        let search = try #require(searches.started.first, "The run never started its search")
        run.end()
        await settleDelegateHop(until: "the search was cancelled") { search.wasCancelled }

        #expect(run.target == nil)
        #expect(run.resolving == nil)
    }

    /// Through MapKit's own `start()`, which is the one that resumed off the
    /// main thread in 1.7.4, and the delivery edits the drawing.
    @available(iOS 26.0, *)
    @Test("A found stop is delivered on the main actor")
    func foundStopIsDeliveredOnTheMainActor() async {
        let place = MKMapItem(location: CLLocation(latitude: 47.63, longitude: 12.86), address: nil)
        place.name = "Kehlsteinhaus"
        let run = TrailStopSearchRun { _ in AnsweringLocalSearch(items: [place]) }
        var deliveredOnMain: [Bool] = []

        run.resolve(MKLocalSearchCompletion(), near: nil) { _ in deliveredOnMain.append(pthread_main_np() != 0) }
        await settleDelegateHop(until: "the stop was delivered") { !deliveredOnMain.isEmpty }

        #expect(deliveredOnMain == [true])
        #expect(run.resolving == nil)
    }
}

/// Every search a run made, in order, each counted once it has started.
@MainActor
private final class HeldLocalSearches {
    private var made: [HeldLocalSearch] = []

    var started: [HeldLocalSearch] { made.filter(\.hasStarted) }

    func make(_: MKLocalSearch.Request) -> any LocalSearching {
        let search = HeldLocalSearch()
        made.append(search)
        return search
    }
}

/// A search that never answers by itself: it waits until it is cancelled,
/// then fails the way MapKit's does.
nonisolated private final class HeldLocalSearch: LocalSearching, @unchecked Sendable {
    private struct State {
        var continuation: CheckedContinuation<MKLocalSearch.Response, any Error>?
        var hasStarted = false
        var wasCancelled = false
    }

    private let state = Mutex(State())

    var hasStarted: Bool { state.withLock(\.hasStarted) }
    var wasCancelled: Bool { state.withLock(\.wasCancelled) }

    @concurrent
    func start() async throws -> MKLocalSearch.Response {
        try await withCheckedThrowingContinuation { continuation in
            let cancelledFirst = state.withLock { state in
                state.hasStarted = true
                if state.wasCancelled { return true }
                state.continuation = continuation
                return false
            }
            if cancelledFirst { continuation.resume(throwing: CancellationError()) }
        }
    }

    func cancel() {
        let continuation = state.withLock { state in
            state.wasCancelled = true
            defer { state.continuation = nil }
            return state.continuation
        }
        continuation?.resume(throwing: CancellationError())
    }
}
