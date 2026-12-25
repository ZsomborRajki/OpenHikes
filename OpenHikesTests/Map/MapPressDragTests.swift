//
//  MapPressDragTests.swift
//  OpenHikesTests
//
//  The press that drags something on the map: what it tells of a finger, and
//  the map's scrolling, which it stops and gives back. What each of the three
//  does with it is in `MapCoordinatorTests`.
//

#if os(iOS)
import MapKit
@testable import OpenHikes
import Testing
import UIKit

@Suite("A press that drags something on the map")
struct MapPressDragTests {
    /// The press's delegate, which it holds weakly.
    private let coordinator = MapView.Coordinator()

    /// What a press told, and the map it told it of.
    private final class Told {
        var steps: [String] = []
        weak var map: MKMapView?
        weak var press: MapPressDrag?
    }

    /// A press on `map` that keeps it still from its first step to its last.
    private func press(on map: MKMapView, telling told: Told) -> PlacedPress {
        let press = MapPressDrag(after: 0, delegate: coordinator) { _, _ in true } onStep: { step, map in
            told.map = map
            switch step {
            case .began(let point):
                told.steps.append("began \(Int(point.x))")
                told.press?.holdStill(map)
            case .moved(let point): told.steps.append("moved \(Int(point.x))")
            case .ended(let point):
                told.steps.append("ended \(Int(point.x))")
                told.press?.letScroll(map)
            case .cancelled:
                told.steps.append("cancelled")
                told.press?.letScroll(map)
            }
        }
        let placed = PlacedPress(inPlaceOf: press, of: coordinator)
        told.press = placed
        map.addGestureRecognizer(placed)
        return placed
    }

    @Test("a finger that holds, moves and lifts is told of in that order, with where it was")
    func aFingerIsToldOf() async {
        let map = MKMapView()
        let told = Told()
        let press = press(on: map, telling: told)

        press.hold(at: CGPoint(x: 1, y: 0))
        await settleDelegateHop(until: "the press to begin") { told.steps == ["began 1"] }
        press.drag(to: CGPoint(x: 2, y: 0))
        await settleDelegateHop(until: "the finger to move") { told.steps == ["began 1", "moved 2"] }
        press.lift(at: CGPoint(x: 3, y: 0))
        await settleDelegateHop(until: "the finger to lift") { told.steps == ["began 1", "moved 2", "ended 3"] }
    }

    @Test("a press whose recognizer is taken off the map is cancelled, and the map scrolls again")
    func aPressTakenOffItsMap() async {
        let map = MKMapView()
        let told = Told()
        let press = press(on: map, telling: told)
        press.hold(at: .zero)
        await settleDelegateHop(until: "the press to begin") { told.steps == ["began 0"] }
        #expect(!map.isScrollEnabled)
        told.map = nil

        map.removeGestureRecognizer(press)

        await settleDelegateHop(until: "the press to be cancelled") { told.steps == ["began 0", "cancelled"] }
        #expect(told.map === map)
        #expect(map.isScrollEnabled)
    }

    @Test("the map scrolls again once let go, and one that was still before is left still", arguments: [true, false])
    func theMapGetsItsScrollingBack(scrolled: Bool) {
        let map = MKMapView()
        map.isScrollEnabled = scrolled
        let press = press(on: map, telling: Told())

        press.holdStill(map)
        #expect(!map.isScrollEnabled)
        // A press that holds something already may be asked again.
        press.holdStill(map)
        press.letScroll(map)

        #expect(map.isScrollEnabled == scrolled)
    }

    @Test("a press that holds nothing does not let the map scroll for another that does")
    func onlyTheOneThatHoldsLetsGo() {
        let map = MKMapView()
        let holding = press(on: map, telling: Told())
        let other = press(on: map, telling: Told())
        holding.holdStill(map)

        other.letScroll(map)
        #expect(!map.isScrollEnabled)

        holding.letScroll(map)
        #expect(map.isScrollEnabled)
    }
}
#endif
