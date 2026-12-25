//
//  CancellableRequestGate.swift
//  OpenHikesTests
//

import Foundation

/// Holds every request until ``release()``, and counts those that began, were
/// cancelled on the way and got through. ``TestGate`` takes no notice of a
/// cancellation; here the held request throws, as `URLSession`'s does.
///
/// It waits on a continuation and never on a clock, so that a busy machine
/// cannot let a request finish before the test has cancelled it. A
/// cancellation that never arrives is what the `.timeLimit` of a test is for.
actor CancellableRequestGate {
    private(set) var startedCount = 0
    private(set) var cancelledCount = 0
    private(set) var completedCount = 0
    private var isReleased = false
    private var waiters: [UUID: CheckedContinuation<Void, any Error>] = [:]
    private var cancelledBeforeSuspending: Set<UUID> = []

    /// Lets every request out, and every later one through.
    func release() {
        isReleased = true
        let pending = waiters
        waiters.removeAll()
        for continuation in pending.values { continuation.resume() }
    }

    func pass() async throws {
        startedCount += 1
        do {
            try await waitForRelease()
        } catch {
            cancelledCount += 1
            throw error
        }
        completedCount += 1
    }

    private func waitForRelease() async throws {
        guard !isReleased else { return }
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                if isReleased {
                    continuation.resume()
                } else if cancelledBeforeSuspending.remove(id) != nil || Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                } else {
                    waiters[id] = continuation
                }
            }
        } onCancel: {
            Task { await self.cancelWaiter(id) }
        }
    }

    /// `onCancel` is nonisolated, so it can land here before `waitForRelease`
    /// has stored its continuation. Recording the id covers that ordering:
    /// the continuation body then throws instead of suspending forever.
    private func cancelWaiter(_ id: UUID) {
        guard let continuation = waiters.removeValue(forKey: id) else {
            cancelledBeforeSuspending.insert(id)
            return
        }
        continuation.resume(throwing: CancellationError())
    }
}
