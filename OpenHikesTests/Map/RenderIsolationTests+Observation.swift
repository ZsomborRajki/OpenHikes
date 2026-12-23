//
//  RenderIsolationTests+Observation.swift
//  OpenHikesTests
//
//  What the render-isolation suites rest on, and Apple documents neither half:
//
//  * an equal write to an `Equatable` `@Observable` property notifies nobody;
//  * an equal write to a SwiftData `@Model` property notifies everybody.
//
//  The app writes `Equatable` properties without comparing first on the
//  strength of the first. The second is why a zero in the appearance tests
//  means anything: a same-value write to `Hike.tintHex` does reach
//  `RouteStyle`, and is filtered there.
//

import CoreLocation
@testable import OpenHikes
import OpenHikesData
import SwiftUI
import Testing
import UIKit

/// A coordinate with no guard of its own. The app's two, on `RouteHighlight`
/// and `LocationManager`, compare before assigning, so neither can show what
/// Observation does with a value that is not `Equatable`.
@Observable
final class CoordinatePublisher {
    var coordinate: CLLocationCoordinate2D?
}

/// One property of each kind the app writes without comparing first.
///
/// ``Stage`` and ``Spot`` are main-actor isolated, their `Equatable`
/// conformances with them, as `HikeRecorder.Phase` and `OffTrailQuestion` are:
/// the generated setter has to see those too.
@Observable
final class EquatablePublisher {
    enum Stage: Equatable {
        case idle
        case failed(Int)
    }

    struct Spot: Equatable {
        var name: String
        var meters: Double
    }

    var flag = true
    var height: CGFloat = 12
    var text = "hut"
    var stage = Stage.failed(1)
    var systemStatus = UIBackgroundRefreshStatus.available
    var spot = Spot(name: "hut", meters: 1)
    var optionalSpot: Spot? = Spot(name: "hut", meters: 1)
    var emptySpot: Spot?
    var spots = [Spot(name: "hut", meters: 1)]
    var ids: Set<String> = ["SI"]
    var object: UIColor? = .red
    var metersByName = ["hut": 1.0]
}

struct EquatableWrite {
    let kind: String
    let read: (EquatablePublisher) -> Void
    let writeEqual: (EquatablePublisher) -> Void
    let writeOther: (EquatablePublisher) -> Void

    static let all = [
        Self("a Bool", \.flag, equal: true, other: false),
        Self("a CGFloat", \.height, equal: 12, other: 13),
        Self("a String", \.text, equal: "hut", other: "peak"),
        Self("an enum", \.stage, equal: .failed(1), other: .failed(2)),
        Self("an imported enum", \.systemStatus, equal: .available, other: .denied),
        Self("a struct", \.spot, equal: .init(name: "hut", meters: 1), other: .init(name: "hut", meters: 2)),
        Self("an optional", \.optionalSpot, equal: .init(name: "hut", meters: 1), other: nil),
        Self("a nil", \.emptySpot, equal: nil, other: .init(name: "hut", meters: 1)),
        Self("an array", \.spots, equal: [.init(name: "hut", meters: 1)], other: []),
        Self("a set", \.ids, equal: ["SI"], other: []),
        Self("an object", \.object, equal: UIColor.red.withAlphaComponent(1), other: nil),
    ]

    init<Value>(
        _ kind: String,
        _ property: ReferenceWritableKeyPath<EquatablePublisher, Value>,
        equal: Value,
        other: Value
    ) {
        self.kind = kind
        read = { _ = $0[keyPath: property] }
        writeEqual = { $0[keyPath: property] = equal }
        writeOther = { $0[keyPath: property] = other }
    }
}

extension ObservationCostTests {
    /// Hot paths such as `TrackerState.showLiveMatch(at:on:)` write `Double`
    /// state on every fix without comparing first.
    @Test("an equal write to an Equatable property notifies nobody")
    func equalEquatableWriteIsFiltered() async {
        let tracker = TrackerState()
        tracker.trackerDistance = 100
        tracker.liveTrackerDistance = 100
        let distanceCounter = ObservationCounter { _ = tracker.trackerDistance }
        let liveCounter = ObservationCounter { _ = tracker.liveTrackerDistance }
        await distanceCounter.settle()

        tracker.trackerDistance = 100
        tracker.liveTrackerDistance = 100
        await distanceCounter.settle()
        #expect(distanceCounter.count == 0)
        #expect(liveCounter.count == 0)

        tracker.trackerDistance = 200
        await distanceCounter.settle()
        #expect(distanceCounter.count == 1, "a real move must still reach the chart")
    }

    @Test("an equal write notifies nobody, whatever the kind of value")
    func equalWriteOfEveryKindIsFiltered() async {
        for write in EquatableWrite.all {
            let publisher = EquatablePublisher()
            let counter = ObservationCounter { write.read(publisher) }
            await counter.settle()

            write.writeEqual(publisher)
            await counter.settle()
            #expect(counter.count == 0, "\(write.kind) written again")

            write.writeOther(publisher)
            await counter.settle()
            #expect(counter.count == 1, "a real change to \(write.kind) must still get through")
        }
    }

    /// Only an assignment is filtered. A change in place, a subscript's
    /// included, notifies even when it leaves the value equal, so
    /// `WalkShareEditorModel.noteSize(_:of:)` has to compare for itself.
    @Test("a change made in place notifies, equal or not")
    func inPlaceWriteIsNotFiltered() async {
        let publisher = EquatablePublisher()
        let counter = ObservationCounter { _ = publisher.metersByName }
        await counter.settle()

        publisher.metersByName["hut"] = 1
        await counter.settle()
        #expect(counter.count == 1)
    }

    /// `CLLocationCoordinate2D` is not `Equatable`, so every assignment
    /// notifies. `RouteHighlight` and `LocationManager` are written at drag
    /// frequency and on every fix, and have to compare before they assign.
    @Test("an equal write to a coordinate notifies anyway")
    func equalCoordinateWriteIsNotFiltered() async {
        let publisher = CoordinatePublisher()
        publisher.coordinate = CLLocationCoordinate2D(latitude: 47.63, longitude: 12.86)
        let counter = ObservationCounter { _ = publisher.coordinate }
        await counter.settle()

        publisher.coordinate = CLLocationCoordinate2D(latitude: 47.63, longitude: 12.86)
        await counter.settle()
        #expect(
            counter.count == 1,
            "same place, still a notification — the coordinate publishers must compare for themselves"
        )
    }

    @Test("a skipped write notifies nobody")
    func skippedWriteIsSilent() async {
        let publisher = CoordinatePublisher()
        let counter = ObservationCounter { _ = publisher.coordinate }
        await counter.settle()

        // The guard `RouteHighlight.move(to:)` has.
        if publisher.coordinate != nil { publisher.coordinate = nil }
        await counter.settle()
        #expect(counter.count == 0)
    }

    /// `RouteStyleTests` leans on this. A `Color` rebuilt from the same hex
    /// equals the one stored, so a tint derived again from `Hike.tintHex` on
    /// every notification is an equal write.
    @Test("an equal write to the map's appearance types notifies nobody")
    func equalAppearanceWriteIsFiltered() async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context) { hike in
            hike.tintHex = "#FF0000FF"
            hike.routeLinePattern = .dashed
        }
        let restyled = Fixture.hike(in: context) { hike in
            hike.tintHex = "#0000FFFF"
            hike.routeLinePattern = .dotted
        }
        let style = RouteStyle()
        style.follow(hike)
        let tintCounter = ObservationCounter { _ = style.tint }
        let patternCounter = ObservationCounter { _ = style.pattern }
        await tintCounter.settle()

        style.follow(hike)
        await tintCounter.settle()
        #expect(tintCounter.count == 0, "a Color rebuilt from the same hex is an equal write")
        #expect(patternCounter.count == 0)

        style.follow(restyled)
        await tintCounter.settle()
        #expect(tintCounter.count == 1, "a real recolour must still reach the renderer")
        #expect(patternCounter.count == 1)
    }

    /// `RouteStyleTests` needs this to be true, or it would pass while
    /// measuring nothing.
    ///
    /// Measured on the shapes `Hike` uses, and all three notify: a stored
    /// scalar, an `@Attribute(.externalStorage)` array and a to-many
    /// relationship. The second block pins that it is property by property,
    /// which gives the first block's zeroes their meaning.
    @Test("a same-value write to a SwiftData model still notifies")
    func equalModelWriteIsNotFiltered() async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context) { $0.tintHex = "#FF0000FF" }
        let tintCounter = ObservationCounter { _ = hike.tintHex }
        let widthCounter = ObservationCounter { _ = hike.routeWidth }
        let routeCounter = ObservationCounter { _ = hike.route }
        await tintCounter.settle()

        hike.tintHex = "#FF0000FF"
        await tintCounter.settle()
        #expect(tintCounter.count == 1, "SwiftData does not coalesce an equal write")
        #expect(widthCounter.count == 0, "…and observation of a @Model is still per-property")
        #expect(routeCounter.count == 0)

        hike.routeWidth = hike.routeWidth
        hike.replaceRoute(with: hike.route)
        await tintCounter.settle()
        #expect(widthCounter.count == 1, "a stored scalar notifies")
        #expect(routeCounter.count == 1, "and so does an externally-stored array")
    }
}
