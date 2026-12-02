//
//  OpenHikesModel+HikeLinks.swift
//  OpenHikes
//
//  Where *Share Link* saves a link's record, which a launch decides once:
//  the public database, the stand-in a UI scenario names, or nothing.
//

import Foundation

extension OpenHikesModel {
    /// The public database, or `nil` for a launch that is running tests.
    ///
    /// The same guard ``makeCommunityTransport(retryDeadline:)`` keeps, and
    /// for the same reason: there is no sandbox for the public database, and
    /// a link made from a test is a record anybody holding its name can
    /// read. `nil` takes *Share Link* off the menu rather than stubbing it.
    /// The one way past is a scenario named on the command line — see
    /// ``SeededHikeLinkTransport``.
    static func makeHikeLinkPublisher() -> (any HikeLinkPublishing)? {
        #if DEBUG
        if let scenario = SeededHikeLinkTransport.Scenario(argument: AppLaunchEnvironment.hikeLinkScenarioName) {
            return SeededHikeLinkTransport(scenario: scenario)
        }
        #endif
        guard !AppLaunchEnvironment.isRunningTests else { return nil }
        return CloudKitHikeLinkTransport()
    }
}
