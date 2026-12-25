//
//  StoredTrailDraftSupport.swift
//  OpenHikesTests
//

@testable import OpenHikes
import OpenHikesData

extension StoredTrailDraft {
    /// A drawing for a test, naming only what the test is about. The rest is
    /// as a new draft starts.
    static func drawing(
        waypoints: [TrailWaypoint],
        places: [TrailPlace],
        snapsToPaths: Bool,
        startIsOpen: Bool = false,
        chosenLegs: [TrailLegChoice] = [],
        returnsToStart: Bool = false
    ) -> Self {
        Self(
            waypoints: waypoints,
            places: places,
            snapsToPaths: snapsToPaths,
            travelMode: .hiking,
            startIsOpen: startIsOpen,
            chosenLegs: chosenLegs,
            returnsToStart: returnsToStart
        )
    }
}
