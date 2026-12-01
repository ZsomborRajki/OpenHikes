//
//  AppLaunchEnvironmentTests+HikeCommons.swift
//  OpenHikesTests
//
//  `--ui-test-hike-commons`, apart from the suite's other seams for length.
//  A hike's first open asks Commons about it, so a UI scenario that opens
//  hikes finds seeded photographs on them only by asking — see
//  ``OpenHikesModel/makeHikeCommonsPhotoSource()``.
//

@testable import OpenHikes
import Testing

extension AppLaunchEnvironmentTests {
    @Test("a hike's Commons photographs are seeded for automation only when asked for")
    func hikeCommonsIsOptIn() {
        let asked = AppLaunchEnvironment.Configuration(
            arguments: ["OpenHikes", "--ui-testing", "--ui-test-hike-commons"]
        )
        let quiet = AppLaunchEnvironment.Configuration(arguments: ["OpenHikes", "--ui-testing"])
        // Without `--ui-testing` the seam is not reachable at all, so a stray
        // argument on a shipping launch still asks Commons itself.
        let shipping = AppLaunchEnvironment.Configuration(arguments: ["OpenHikes", "--ui-test-hike-commons"])

        #expect(asked.seedsHikeCommonsPhotos)
        #expect(!quiet.seedsHikeCommonsPhotos)
        #expect(!shipping.seedsHikeCommonsPhotos)
    }
}
