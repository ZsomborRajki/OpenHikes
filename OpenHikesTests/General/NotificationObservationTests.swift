//
//  NotificationObservationTests.swift
//  OpenHikesTests
//

import Foundation
@testable import OpenHikes
import Synchronization
import Testing

@MainActor
@Suite("Notification observation")
struct NotificationObservationTests {
    nonisolated private static let name = Notification.Name("NotificationObservationTests")

    /// Whether each post heard so far ran on the main thread.
    nonisolated private final class Heard: Sendable {
        private let posts = Mutex<[Bool]>([])

        var onMainThread: [Bool] { posts.withLock { $0 } }

        func record() { posts.withLock { $0.append(Thread.isMainThread) } }
    }

    @Test("a post after the observation is released is not heard")
    func aReleasedObservationHearsNothing() {
        let center = NotificationCenter()
        let heard = Heard()
        var observation: NotificationObservation? = NotificationObservation(Self.name, on: center) { _ in
            heard.record()
        }
        center.post(name: Self.name, object: nil)
        #expect(heard.onMainThread.count == 1, "precondition: heard while it was held")
        withExtendedLifetime(observation) { /* live until here */ }

        observation = nil
        center.post(name: Self.name, object: nil)
        #expect(heard.onMainThread.count == 1)
    }

    /// The callers filter on the posting thread and choose their own hop.
    @Test("a post is heard before it returns, on the thread that posts")
    func runsInThePost() async {
        let center = NotificationCenter()
        let heard = Heard()
        let observation = NotificationObservation(Self.name, on: center) { _ in heard.record() }

        center.post(name: Self.name, object: nil)
        #expect(heard.onMainThread == [true])

        let whenPosted = await Self.postOffTheMainThread(on: center, heard: heard)
        #expect(whenPosted == [true, false])
        withExtendedLifetime(observation) { /* the observation is the registration */ }
    }

    @Test("only the given object's posts are heard")
    func hearsOnlyItsObject() {
        let center = NotificationCenter()
        let heard = Heard()
        let watched = NSObject()
        let observation = NotificationObservation(Self.name, from: watched, on: center) { _ in heard.record() }

        center.post(name: Self.name, object: NSObject())
        #expect(heard.onMainThread.isEmpty)
        center.post(name: Self.name, object: watched)
        #expect(heard.onMainThread.count == 1)
        withExtendedLifetime(observation) { /* the observation is the registration */ }
    }

    /// What had been heard by the time the post returned.
    @concurrent
    nonisolated private static func postOffTheMainThread(
        on center: NotificationCenter,
        heard: Heard
    ) async -> [Bool] {
        center.post(name: name, object: nil)
        return heard.onMainThread
    }
}
