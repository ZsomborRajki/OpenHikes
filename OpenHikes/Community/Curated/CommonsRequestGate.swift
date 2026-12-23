//
//  CommonsRequestGate.swift
//  OpenHikes
//
//  One request at a time to Wikimedia Commons' Action API, from the whole app.
//  Wikimedia's robot policy asks for one in flight, and three things here ask:
//  ``WikimediaCommonsSource``, ``WikidataPlaceSource`` and
//  ``CommonsPhotoRefetch``. Each kept in order by itself could still ask beside
//  the others.
//
//  Only the Action API: pictures come from Wikimedia's image servers, outside
//  this gate.
//
//  A source that reaches the network goes through ``shared``. A suite's, which
//  was handed a transport, gets a gate of its own.
//

import DequeModule
import Foundation

/// Lets a fixed number of requests through at a time, in the order they came.
actor CommonsRequestGate {
    /// The app's: every source that reaches the network asks through it.
    static let shared = CommonsRequestGate()

    /// How many more requests may go now without waiting.
    private var available: Int
    /// The requests waiting, oldest first.
    private var waiting: Deque<CheckedContinuation<Void, Never>> = []

    /// - Parameter permits: How many requests may be in flight at once.
    init(permits: Int = 1) {
        precondition(permits > 0, "A gate lets at least one request through")
        available = permits
    }

    /// The gate for a source: ``shared`` for one that reaches the network, and
    /// a new one for a suite's.
    static func forSource(reachingNetwork: Bool) -> CommonsRequestGate {
        reachingNetwork ? shared : CommonsRequestGate()
    }

    /// How many requests are waiting for the ones in flight, for a suite to
    /// wait on.
    var waitingCount: Int { waiting.count }

    private func enter() async {
        guard available == 0 else {
            available -= 1
            return
        }
        await withCheckedContinuation { waiting.append($0) }
    }

    /// Hands the permit straight to the next request, so none can slip in
    /// between.
    private func leave() {
        guard !waiting.isEmpty else {
            available += 1
            return
        }
        waiting.removeFirst().resume()
    }
}

extension CommonsRequestGate {
    /// Runs `request` once every request that came before it has finished, and
    /// lets the next one through whether it threw or not. A request whose
    /// caller was cancelled while it waited still takes its turn, which costs
    /// nothing: `URLSession` refuses a cancelled task at once.
    nonisolated func run<Value>(_ request: () async throws -> Value) async rethrows -> Value {
        await enter()
        do {
            let value = try await request()
            await leave()
            return value
        } catch {
            await leave()
            throw error
        }
    }
}
