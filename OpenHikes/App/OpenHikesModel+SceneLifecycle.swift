//
//  OpenHikesModel+SceneLifecycle.swift
//  OpenHikes
//
//  What the app does when it leaves the foreground and when it comes back.
//  Which transitions count is ``SceneLifecycleGate``'s rule.
//

import SwiftData
import SwiftUI

extension OpenHikesModel {
    func scenePhaseChanged(to phase: ScenePhase) {
        // The gate, rather than the raw phase, because a scene returns through
        // `background → inactive → active`.
        //
        // The handlers take 1-2 ms. The 120 to 300 ms the watchdog sees on the
        // way to the background is UIKit laying the hosting view out twice for
        // the app-switcher snapshot, with no callback the app can bracket.
        switch lifecycleGate.event(for: phase) {
        case .becameActive: sceneDidBecomeActive()
        case .willResignActive: sceneWillResignActive()
        case .redundant: break
        }
    }

    func sceneDidBecomeActive() {
        autoSaveController.sceneDidBecomeActive()
        if !AppLaunchEnvironment.isRunningTests {
            backgroundTracker.refreshBasemaps()
            // A widget is pinned on the Home Screen, while the app is away.
            SharedHikeCatalogPublisher.publishNewPins(
                container: container,
                writer: backgroundTracker.snapshotWriter
            )
            // A new build of the map may have gone up while the app was away.
            TileCache.shared.refreshVectorArchives()
            // A launch the system made before the device was first unlocked
            // could not read the countries' index, and left them unopened.
            // Once started, this does nothing.
            Task { [offlineCountries] in await offlineCountries.start() }
        }
        if AppLaunchEnvironment.usesLiveLocation {
            // Restarts what `sceneWillResignActive` put down. `resume()` only
            // restarts a feed `start()` has asked for, so it cannot bring the
            // authorization prompt forward.
            locationManager.resume()
        }
        hikeRecorder.sceneDidBecomeActive()
        // A workout Health is owed is made again until it lands. In a task,
        // because finding one is a fetch. See ``RouteEditWorkout``.
        if let health = HikeWorkoutAccess(recorder: hikeRecorder, container: container, defaults: defaults) {
            Task { RouteEditWorkout.retryOwed(through: health) }
        }
        if walkSession.owesLaunchRestore {
            // After the recovery, because a recording it finds outranks the walk.
            Task { [hikeRecorder, walkSession] in
                await hikeRecorder.settleAutomaticRecovery()
                walkSession.settleOwedLaunchRestore()
                walkSession.endIfAbandoned()
            }
        }
        // A walk left in a pocket through the night, or whose route was edited
        // on another device, has no fix to notice it by.
        walkSession.endIfAbandoned()
        walkSession.checkWalkedLine()
        // After the walk has had its say, so that one that has just ended
        // takes the warnings' feed down.
        junctionGuide.sceneDidBecomeActive()
        cloudSync.sceneDidBecomeActive()
        proSubscription.sceneDidBecomeActive()
        appIcons.sceneDidBecomeActive()
    }

    func sceneWillResignActive() {
        // The only location request in the app that no object's deallocation
        // will ever end: see ``LocationManager/stop()``. The recorder's own
        // feed is a different manager, and goes on.
        locationManager.stop()
        hikeRecorder.sceneWillResignActive()
        autoSaveController.sceneWillResignActive {
            try container.mainContext.save()
        }
    }
}
