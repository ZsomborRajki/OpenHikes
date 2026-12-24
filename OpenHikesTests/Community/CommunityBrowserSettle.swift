//
//  CommunityBrowserSettle.swift
//  OpenHikesTests
//
//  The region the community browser suites search, and the one wait they
//  share: until the browser has nothing in flight. Each suite used to spin its
//  own `Task.yield()` loop on the same condition, with no deadline, so a stub
//  held open hung its test until `.timeLimit` without saying what it was
//  waiting for. Through `settleDelegateHop(until:condition:)` it fails by name
//  instead.
//

import CoreLocation
import MapKit
@testable import OpenHikes
import Testing

/// The map over a point, the Thumsee unless a test says otherwise, `spanMeters`
/// from north to south. Wide enough by default to be a real question, and well
/// inside the policy's zoom ceiling.
func communityRegion(
    latitude: Double = 47.63,
    longitude: Double = 12.86,
    spanMeters: Double = 20_000
) -> MKCoordinateRegion {
    let metersPerDegree = 111_320.0
    let degrees = spanMeters / metersPerDegree
    return MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: latitude, longitude: longitude),
        span: MKCoordinateSpan(latitudeDelta: degrees, longitudeDelta: degrees)
    )
}

/// Waits for `browser` to leave nothing in flight, rather than for a duration
/// or a number of turns: *Writing tests* in `AGENTS.md`.
///
/// Both searches, and by their counts rather than by the browser's `state`,
/// which reports the nearby request only: a typed name's answer is invisible
/// there, and a suite that waited on it would assert about results that had
/// not arrived.
func settleRequests(
    of browser: CommunityBrowser,
    sourceLocation: SourceLocation = #_sourceLocation
) async {
    await settleDelegateHop(
        until: "all community requests to finish",
        sourceLocation: sourceLocation
    ) { browser.requestsInFlight == 0 && browser.titleSearch.requestsInFlight == 0 }
}

/// The same, for a typed name's search on its own.
func settleRequests(
    of search: CommunityTitleSearch,
    sourceLocation: SourceLocation = #_sourceLocation
) async {
    await settleDelegateHop(
        until: "the title search to finish",
        sourceLocation: sourceLocation
    ) { search.requestsInFlight == 0 }
}
