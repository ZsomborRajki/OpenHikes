//
//  MapController+Asked.swift
//  OpenHikesTests
//
//  What the last command asked of the map, for the suites that send one.
//

import CoreLocation
import MapKit
@testable import OpenHikes

extension MapController {
    var askedToFitRoute: Bool {
        if case .fitRoute = command?.move { true } else { false }
    }

    var askedToFollowUser: Bool {
        if case .followUser = command?.move { true } else { false }
    }

    var askedRegion: MKCoordinateRegion? {
        if case .show(let region) = command?.move { region } else { nil }
    }

    var askedSpot: CLLocationCoordinate2D? {
        if case .reveal(let spot) = command?.move { spot } else { nil }
    }
}
