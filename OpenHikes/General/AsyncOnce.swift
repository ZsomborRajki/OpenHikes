//
//  AsyncOnce.swift
//  OpenHikes
//

/// A value produced by an `async` call the first time it is asked for, and
/// handed to every caller after that, the ones that ask while the first call
/// is still running included.
///
/// Caching the *value* in an actor is not enough. Its mutual exclusion ends at
/// every `await`, so a second caller arriving while the first is suspended
/// finds nothing cached and builds another. For something the system allows
/// only one of, such as a `CLMonitor` under a given name, that is an
/// uncatchable Objective-C exception. Making a *task* and storing it are both
/// synchronous, so nothing can run in between.
actor AsyncOnce<Value: Sendable> {
    private let build: @Sendable () async -> Value
    private var task: Task<Value, Never>?

    init(_ build: @escaping @Sendable () async -> Value) {
        self.build = build
    }

    /// The value: awaited on the first call, returned by every one after it.
    var value: Value {
        get async {
            if let task { return await task.value }
            // Unstructured, so that a caller cancelled while it waits does not
            // cancel the build out from under the callers still waiting on it.
            let started = Task { await build() }
            task = started
            return await started.value
        }
    }
}
