//
//  AsyncGate.swift
//  OpenHikesTests
//

/// A one-shot barrier that holds every caller that reaches it until a test
/// opens it. ``TestGate`` holds one caller and lets a second through, so this
/// is the one for work that arrives several at a time.
///
/// An actor rather than a semaphore because the thing being held is an `await`
/// inside a `Task`, and blocking a thread there would deadlock the executor
/// rather than delay the call.
actor AsyncGate {
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        guard !isOpen else { return }
        await withCheckedContinuation { continuation in
            waiters.append(continuation)
        }
    }

    func open() {
        isOpen = true
        for waiter in waiters { waiter.resume() }
        waiters.removeAll()
    }
}
