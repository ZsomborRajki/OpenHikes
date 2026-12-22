//
//  SeededCommunityTransport+Scenario.swift
//  OpenHikes
//
//  What each scenario of the seeded database has in it.
//

#if DEBUG

nonisolated extension SeededCommunityTransport.Scenario {
    /// Whether the published hikes this scenario lists can be opened: their
    /// lines, their contents and the photographs others added to them.
    /// ``takenDown`` lists hikes and opens none.
    var servesListings: Bool {
        [.seeded, .published, .reviewing, .curated, .showcase, .commons].contains(self)
    }

    /// Whether OpenStreetMap's half of the list has anything in it.
    ///
    /// Behind the same door as the rest: a launch that names none of them
    /// gets no curated source at all, so no suite reaches Overpass by default
    /// any more than it reaches CloudKit. See
    /// ``OpenHikesModel/makeCommunityTransport(retryDeadline:)``.
    var servesCuratedTrails: Bool {
        [.curated, .curatedAlone, .curatedThenUnreachable, .showcase, .commons].contains(self)
    }

    /// Whether a reviewer's queue has anything in it. One scenario, for
    /// the reason ``reviewing`` gives.
    var servesQueue: Bool { self == .reviewing }
}

#endif
