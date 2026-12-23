//
//  HikeIntentContext.swift
//  OpenHikes
//
//  How an intent finds the running app, and how a test hands it another one.
//
//  In the app the answer is `AppDependencyManager`'s, which `OpenHikesApp.init()`
//  registers with, because the system may launch the process only to run an
//  intent. Asking for a dependency that was never registered traps, so a suite
//  sets the override, which is read first.
//
//  A `@TaskLocal` ends with the test that set it. A static would let one test's
//  recorder answer the next test's intent.
//

import AppIntents

nonisolated enum HikeIntentContext {
    /// The coordinator an intent performed inside ``$override`` sees. `nil` in
    /// every real launch.
    @TaskLocal static var override: HikeIntentCoordinator?

    /// The same for ``HikeOpeningIntent``, whose dependency is registered on its
    /// own.
    @TaskLocal static var openRequestsOverride: HikeOpenRequests?
}

/// An intent that acts on the app. Each declares its own `@Dependency`, because
/// a property wrapper cannot come from a protocol; this holds the order the two
/// are asked in.
nonisolated protocol HikeCoordinatingIntent: AppIntent {
    var appCoordinator: HikeIntentCoordinator { get }
}

nonisolated extension HikeCoordinatingIntent {
    var coordinator: HikeIntentCoordinator {
        HikeIntentContext.override ?? appCoordinator
    }
}

/// An intent that opens a hike in the view tree.
nonisolated protocol HikeOpeningIntent: AppIntent {
    var openRequests: HikeOpenRequests { get }
}

nonisolated extension HikeOpeningIntent {
    var requests: HikeOpenRequests {
        HikeIntentContext.openRequestsOverride ?? openRequests
    }
}
