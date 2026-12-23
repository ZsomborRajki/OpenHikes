//
//  FirstLaunchOfTheRun.swift
//  OpenHikesUITests
//

import XCTest

/// A launch spent on the install `xcodebuild` makes as a run starts.
///
/// `xcodebuild` installs the app again once per run, just before the first
/// test. A launch that lands on that install can lose its arguments, and the
/// app then comes up as an ordinary one: the store on disk, CloudKit, and no
/// fixture. So the first launch is a throwaway.
///
/// Marked done only once it has launched and ended. If either fails, the retry
/// has to make it again.
@MainActor
enum FirstLaunchOfTheRun {
    private static var isAbsorbed = false

    static func absorbInstall() {
        guard !isAbsorbed else { return }
        let throwaway = XCUIApplication()
        throwaway.launchArguments = ["--ui-testing"]
        throwaway.launch()
        throwaway.terminate()
        isAbsorbed = true
    }
}
