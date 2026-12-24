//
//  SeededCommunityTransport+Scenario.swift
//  OpenHikes
//
//  What each scenario of the seeded database has in it, and what it does once.
//

#if DEBUG

import Synchronization

nonisolated extension SeededCommunityTransport.Scenario {
    /// Whether the published hikes this scenario lists can be opened.
    /// ``takenDown`` lists hikes and opens none.
    var servesListings: Bool {
        [.seeded, .published, .declined, .reviewing, .reviewingCutShort, .curated, .showcase, .commons]
            .contains(self)
    }

    /// Whether OpenStreetMap's half of the list has anything in it. A launch
    /// that names none of these gets no curated source at all.
    var servesCuratedTrails: Bool {
        [.curated, .curatedAlone, .curatedThenUnreachable, .showcase, .commons].contains(self)
    }

    /// Whether a reviewer's queue has anything in it.
    var servesQueue: Bool { [.reviewing, .reviewingCutShort].contains(self) }
}

/// An answer the stand-in gives once. A class, so that the copies of a transport
/// share it.
nonisolated final class SeededOnce: Sendable {
    private let isSpent = Mutex(false)

    /// `true` the first time it is asked, and never again.
    func take() -> Bool {
        isSpent.withLock { spent in
            defer { spent = true }
            return !spent
        }
    }
}

#endif
