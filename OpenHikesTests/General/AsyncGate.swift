//
//  AsyncGate.swift
//  OpenHikesTests
//

/// Holds every caller until a test opens it. ``TestGate`` does that too, says
/// who is waiting, and opens without an `await`, so a new suite takes that one.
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
