//
//  SeededCommunityTransport+Scenario.swift
//  OpenHikes
//
//  What each scenario of the seeded database has in it.
//

#if DEBUG

nonisolated extension SeededCommunityTransport.Scenario {
    /// Whether the published hikes this scenario lists can be opened.
    /// ``takenDown`` lists hikes and opens none.
    var servesListings: Bool {
        [.seeded, .published, .declined, .reviewing, .curated, .showcase, .commons].contains(self)
    }

    /// Whether OpenStreetMap's half of the list has anything in it. A launch
    /// that names none of these gets no curated source at all.
    var servesCuratedTrails: Bool {
        [.curated, .curatedAlone, .curatedThenUnreachable, .showcase, .commons].contains(self)
    }

    /// Whether a reviewer's queue has anything in it.
    var servesQueue: Bool { self == .reviewing }
}

#endif
