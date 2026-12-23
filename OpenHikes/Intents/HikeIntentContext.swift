//
//  HikeIntentContext.swift
//  OpenHikes
//
//  How an intent finds the running app, and how a test hands it a different
//  one.
//
//  In the app the answer is `AppDependencyManager`: the system may launch this
//  process *to run an intent*, so there is no view hierarchy to reach through
//  and the launch has to have registered the coordinator itself — see
//  `OpenHikesApp.init()`.
//
//  A suite has no registered dependency at all, and asking for one that was
//  never registered traps rather than returning nil. So the override below is
//  read first and the `@Dependency` is only touched when it is absent. It is a
//  `@TaskLocal` rather than a plain `static var` deliberately: a stored global
//  that a test left set would let its recorder answer the next test's intent.
//  A task-local is scoped to the `withValue` body and to whatever that body
//  awaits, so it ends with its test.
//

import AppIntents

nonisolated enum HikeIntentContext {
    /// The coordinator an intent performed inside ``$override`` sees. `nil`
    /// everywhere else, which is every real launch.
    @TaskLocal static var override: HikeIntentCoordinator?

    /// The same escape for ``HikeOpeningIntent``, which reaches the view tree
    /// rather than the store and so has a dependency of its own. A separate
    /// task-local rather than a field on the coordinator because the two are
    /// registered separately and a suite may want either without the other.
    @TaskLocal static var openRequestsOverride: HikeOpenRequests?
}

/// An intent that acts on the app rather than on its own parameters.
///
/// The `@Dependency` has to be declared on each conforming intent — a property
/// wrapper cannot be inherited from a protocol — so what this carries is only
/// the resolution order, in one place rather than six.
nonisolated protocol HikeCoordinatingIntent: AppIntent {
    var appCoordinator: HikeIntentCoordinator { get }
}

nonisolated extension HikeCoordinatingIntent {
    var coordinator: HikeIntentCoordinator {
        HikeIntentContext.override ?? appCoordinator
    }
}

/// An intent that opens a hike in the view tree. What it carries is the
/// resolution order, as ``HikeCoordinatingIntent`` does.
nonisolated protocol HikeOpeningIntent: AppIntent {
    var openRequests: HikeOpenRequests { get }
}

nonisolated extension HikeOpeningIntent {
    var requests: HikeOpenRequests {
        HikeIntentContext.openRequestsOverride ?? openRequests
    }
}
