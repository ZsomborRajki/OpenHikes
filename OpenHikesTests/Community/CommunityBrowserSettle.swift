//
//  CommunityBrowserSettle.swift
//  OpenHikesTests
//
//  The one wait the community browser suites share: until the browser has
//  nothing in flight. Each suite used to spin its own `Task.yield()` loop on
//  the same condition, with no deadline, so a stub held open hung its test
//  until `.timeLimit` without saying what it was waiting for. Through
//  `settleDelegateHop(until:condition:)` it fails by name instead.
//

@testable import OpenHikes
import Testing

/// Waits for `browser` to leave nothing in flight, rather than for a duration
/// or a number of turns: *Writing tests* in `AGENTS.md`.
///
/// On ``CommunityBrowser/requestsInFlight`` rather than on `state`, which
/// reports the nearby request only: a title search finishing is invisible
/// there, and a suite that waited on it would assert about results that had
/// not arrived.
func settleRequests(
    of browser: CommunityBrowser,
    sourceLocation: SourceLocation = #_sourceLocation
) async {
    await settleDelegateHop(
        until: "all community requests to finish",
        sourceLocation: sourceLocation
    ) { browser.requestsInFlight == 0 }
}
