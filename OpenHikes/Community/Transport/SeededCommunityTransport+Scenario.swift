//
//  SeededCommunityTransport+Scenario.swift
//  OpenHikes
//
//  What each scenario of the seeded database has in it.
//

#if DEBUG

nonisolated extension SeededCommunityTransport.Scenario {
    /// Whether this scenario has a database behind it at all, as opposed
    /// to being empty or broken. The two that do differ only in what
    /// ``publication(of:)`` says.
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
