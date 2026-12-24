//
//  ObservationCostTests.swift
//  OpenHikesTests
//

import CoreLocation
import Foundation
import MapKit
@testable import OpenHikes
import SwiftUI
import Testing

@Suite("Observation cost")
struct ObservationCostTests {
    /// The sheet's top edge is written at frame rate while dragging, and the
    /// map repositions its location button from it — but nothing in SwiftUI
    /// should hear about it.
    @Test("dragging the sheet notifies only its own observer")
    func sheetMetricsAreIsolated() async {
        let metrics = SheetMetrics()
        let highlight = RouteHighlight()
        let sheetCounter = ObservationCounter { _ = metrics.topY }
        let highlightCounter = ObservationCounter { _ = highlight.coordinate }
        await sheetCounter.settle()

        for y in stride(from: 800.0, to: 400.0, by: -20) {
            metrics.topY = y
            await sheetCounter.settle()
        }
        #expect(sheetCounter.count == 20)
        #expect(highlightCounter.count == 0, "a sheet drag must not wake the route highlight's observer")
    }

    /// A hiker who has panned away asks for the same move again.
    @Test("each command wakes the map once, the same one asked for again too")
    func eachMapCommandNotifies() async {
        let controller = MapController()
        let counter = ObservationCounter { _ = controller.command }
        await counter.settle()

        controller.fitToRoute()
        await counter.settle()
        #expect(counter.count == 1)

        controller.fitToRoute()
        await counter.settle()
        #expect(counter.count == 2)

        controller.show(MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: 47.63, longitude: 12.86),
            latitudinalMeters: 1000,
            longitudinalMeters: 1000
        ))
        await counter.settle()
        #expect(counter.count == 3)
    }

    /// Every live match carries a point for the photo pill, and nothing draws
    /// it. A coordinate is not `Equatable`, so were the point observed, every
    /// fix would notify whoever read it, even standing still; it is read only
    /// at the tap, so it notifies nobody, and a new point at the old distance
    /// leaves the graph alone too.
    @Test("a live match's point wakes nobody")
    func liveMatchPointIsUnobserved() async {
        let tracker = TrackerState()
        tracker.showLiveMatch(at: 100, on: CLLocationCoordinate2D(latitude: 47.63, longitude: 12.86))
        let pointCounter = ObservationCounter { _ = tracker.liveMatch }
        let graphCounter = ObservationCounter { _ = tracker.liveTrackerDistance }
        await pointCounter.settle()

        tracker.showLiveMatch(at: 100, on: CLLocationCoordinate2D(latitude: 48, longitude: 12))
        await pointCounter.settle()
        #expect(pointCounter.count == 0, "the point is read at the tap, never observed")
        #expect(graphCounter.count == 0, "a new point at the same distance moves nothing on the graph")
        #expect(tracker.liveMatch?.coordinate.latitude == 48)

        tracker.clearLiveMatch()
        await pointCounter.settle()
        #expect(pointCounter.count == 0)
        #expect(graphCounter.count == 1, "clearing the match must still reach the graph")
    }
}
