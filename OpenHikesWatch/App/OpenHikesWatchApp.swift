//
//  OpenHikesWatchApp.swift
//  OpenHikesWatch
//
//  The watch app's entry point. One ``WatchModel``, built here and injected
//  through the environment, exactly as `OpenHikesApp` does on the phone.
//

import SwiftUI

@main
struct OpenHikesWatchApp: App {
    @State private var model = WatchModel()

    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            WatchRootView(screen: WatchLaunchEnvironment.configuration.screen)
                .environment(model)
                // Not `init`: activating a `WCSession` asks for a delegate
                // callback, and there is nothing to deliver it to before there
                // is a scene.
                .task { start() }
                // Every time, not only the first: see
                // ``WatchModel/cameToFront()``.
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active { model.cameToFront() }
                }
                // A trail map still pushed is told nothing of the background,
                // so the claim hears of it here, from the first phase on,
                // because a launch into the background reports no change.
                // `.inactive` moves nothing: a lowered wrist keeps the feed,
                // and on the way back it can come before the app has left the
                // background, where a When In Use authorization does not let
                // the feed start.
                .onChange(of: scenePhase, initial: true) { _, phase in
                    if phase == .active {
                        model.sceneMoved(onScreen: true)
                    } else if phase == .background {
                        model.sceneMoved(onScreen: false)
                    }
                }
        }
    }

    /// A seeded launch must not activate the link: see
    /// ``WatchModel/applySeededFixture()``.
    private func start() {
        #if DEBUG
        if WatchLaunchEnvironment.configuration.isUITesting {
            model.applySeededFixture()
            return
        }
        #endif
        model.start()
    }
}
