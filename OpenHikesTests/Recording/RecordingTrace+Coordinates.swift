//
//  RecordingTrace+Coordinates.swift
//  OpenHikesTests
//
//  The live line fed and read as bare coordinates, for the suites whose
//  question is its geometry and not its pauses.
//

import CoreLocation
import Foundation
import MapKit
@testable import OpenHikes

extension RecordingPoint {
    init(_ coordinate: CLLocationCoordinate2D, resumed: Bool = false) {
        self.init(
            latitude: coordinate.latitude,
            longitude: coordinate.longitude,
            timestamp: .distantPast,
            horizontalAccuracy: 8,
            flags: resumed ? .resumed : []
        )
    }
}

extension RecordingTrace {
    func append(_ coordinate: CLLocationCoordinate2D, provisional: Bool = false) {
        append(RecordingPoint(coordinate), provisional: provisional)
    }

    @discardableResult func applyLiveMatch(
        committing stable: [CLLocationCoordinate2D],
        provisional: [CLLocationCoordinate2D],
        expectedGeneration: Int
    ) -> Bool {
        applyLiveMatch(
            committing: stable.map { RecordingPoint($0) },
            provisional: provisional.map { RecordingPoint($0) },
            expectedGeneration: expectedGeneration
        )
    }
}

extension MapView.Coordinator {
    /// The run of the tail the walk is on, which is the whole tail of a
    /// recording with no pause in it.
    var recordingTailOverlay: MKPolyline? { recordingTailOverlays.last }
}
