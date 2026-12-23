//
//  LocalSearchRunTests.swift
//  OpenHikesTests
//
//  A search started through ``LocalSearching`` gives a main-actor caller back
//  on the main actor, whether MapKit answers or fails. Each test was watched
//  failing with the requirement left plain: `LocalSearchRun.swift` says why.
//

import Darwin
import MapKit
@testable import OpenHikes
import Testing

@Suite("Local search run")
struct LocalSearchRunTests {
    @Test("A search MapKit answers returns its caller to the main actor")
    func answerReturnsToTheMainActor() async throws {
        #expect(pthread_main_np() != 0, "the bug needs a main-actor caller to reproduce")
        let search: any LocalSearching = AnsweringLocalSearch()

        _ = try await search.startCancellingWithTask()

        #expect(pthread_main_np() != 0, "the caller carried on off the main thread")
    }

    @Test("A search MapKit fails returns its caller to the main actor")
    func failureReturnsToTheMainActor() async {
        #expect(pthread_main_np() != 0, "the bug needs a main-actor caller to reproduce")
        let search: any LocalSearching = AnsweringLocalSearch(failure: MKError(.placemarkNotFound))

        do {
            _ = try await search.startCancellingWithTask()
            Issue.record("The search was built to fail")
        } catch {
            // The failure it was built with: where the caller is next is the test.
        }

        #expect(pthread_main_np() != 0, "the caller carried on off the main thread")
    }
}
