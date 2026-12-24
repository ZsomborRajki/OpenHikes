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

nonisolated extension SeededCommunityTransport {
    /// Whether ``Scenario/reviewingCutShort`` has already cut a takedown short.
    static let takedownCutShort = Mutex(false)
    /// Whether ``Scenario/takenDown`` has already given out its one yes.
    static let takedownAnswered = Mutex(false)

    /// What `flag` says, which is `true` from here on. The flags are static,
    /// because the transport is a struct that is copied freely and a `Mutex`
    /// cannot be shared between copies. A UI test is one process a case, so
    /// nothing leaks into the next.
    static func alreadyDone(_ flag: borrowing Mutex<Bool>) -> Bool {
        flag.withLock { done in
            defer { done = true }
            return done
        }
    }
}

#endif
