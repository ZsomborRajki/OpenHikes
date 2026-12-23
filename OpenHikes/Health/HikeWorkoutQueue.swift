//
//  HikeWorkoutQueue.swift
//  OpenHikes
//
//  One Health operation at a time for each hike, in the order they were asked
//  for.
//
//  Every path into Health is fired off and suspends between its calls, so two
//  for one hike would interleave: a trim's workout still being written while a
//  revert deletes it and writes the original would leave both. Every path
//  shares the recorder's queue. It is kept per hike, so that a slow write holds
//  up nothing about another.
//
//  A hike's deletion does not wait here. It asks Health at once, and a write
//  under way takes itself back: see
//  ``HikeWorkoutExport/write(_:with:filingInto:)``.
//

import Foundation

@MainActor
final class HikeWorkoutQueue {
    /// The ticket tells an operation apart from one asked for after it.
    private struct Tail {
        let ticket: Int
        let task: Task<Void, Never>
    }

    private var tails: [UUID: Tail] = [:]
    private var lastTicket = 0

    /// Runs `operation` once every one asked for `hikeID` before it has
    /// finished.
    @discardableResult func enqueue(
        for hikeID: UUID,
        _ operation: @escaping @MainActor () async -> Void
    ) -> Task<Void, Never> {
        let previous = tails[hikeID]?.task
        lastTicket += 1
        let ticket = lastTicket
        let task = Task {
            await previous?.value
            await operation()
            if tails[hikeID]?.ticket == ticket { tails[hikeID] = nil }
        }
        tails[hikeID] = Tail(ticket: ticket, task: task)
        return task
    }
}
