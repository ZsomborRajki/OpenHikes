//
//  MapCoordinatorTests+RecordButton.swift
//  OpenHikesTests
//
//  The record button, which moved out of the sheet and into the maker's pill
//  on the map's leading edge.
//
//  Three things are worth pinning and none is visible from the sheet. It is
//  the *lower* of the two, so it is the one nearest a thumb and the credit
//  line; a tap on it raises the request the view tree answers rather than
//  doing anything to the map; and it steps aside with a recording under way,
//  for the recording's capsule to stand where it was, without anything
//  re-rendering, including on a map built mid-recording.
//

import Foundation
import MapKit
import Observation
@testable import OpenHikes
import OpenHikesShared
import RealModule
import Testing
#if canImport(UIKit)
import UIKit
#endif

/// Stands in for ``HikeRecorder/isActive``: something observable a test can
/// flip by hand, read through the closure ``RecordingEntry`` takes.
@Observable
final class RecordingStateStub {
    var isLive = false
}

extension MapCoordinatorTests {
    #if os(iOS)
    /// The pill's two buttons by their identifiers, in the map's coordinates.
    private func pillButton(_ identifier: String, in pill: UIView) -> UIView? {
        var pending: [UIView] = [pill]
        while let view = pending.popLast() {
            if view.accessibilityIdentifier == identifier { return view }
            pending.append(contentsOf: view.subviews)
        }
        return nil
    }
    #endif

    @Test("the record button sits under the maker's, nearest the credit line")
    func recordButtonIsTheLowerOfTheTwo() throws {
        #if os(iOS)
        trailMaker.setHostScreenPresent(false)
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(), coordinator)
        defer { detach(map) }
        let pill = try #require(coordinator.trailDraftControls)
        let credit = try #require(coordinator.attributionView)
        map.setNeedsLayout()
        map.layoutIfNeeded()

        let maker = try #require(pillButton("map-trail-maker-button", in: pill))
        let record = try #require(pillButton("record-hike-button", in: pill))
        let makerFrame = maker.convert(maker.bounds, to: map)
        let recordFrame = record.convert(record.bounds, to: map)

        #expect(recordFrame.minY > makerFrame.maxY, "record is not below the maker")
        #expect(
            recordFrame.minX.isApproximatelyEqual(to: makerFrame.minX, absoluteTolerance: 1),
            "the two are not one column"
        )
        // The bottom of the pill is the record button, and the gap under it is
        // the one the slot gives every pill.
        #expect(
            pill.convert(pill.bounds, to: map).maxY.isApproximatelyEqual(to: recordFrame.maxY, absoluteTolerance: 1)
        )
        #expect(
            (credit.frame.minY - recordFrame.maxY).isApproximatelyEqual(
                to: MapView.creditLineSpacing,
                absoluteTolerance: 1
            )
        )
        #endif
    }

    /// The map cannot reach the sheet's navigation stack, so a tap ends as a
    /// request the view tree answers — the one a widget tap leaves.
    @Test("a tap on the record button asks for the recording screen")
    func recordButtonRaisesTheRequest() async throws {
        #if os(iOS)
        trailMaker.setHostScreenPresent(false)
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(), coordinator)
        defer { detach(map) }
        let pill = try #require(coordinator.trailDraftControls)
        let record = try #require(pill.recordButton)
        let sent = FeedReader(openRequests.links())
        let makerOpens = MarkedFeedReader<Void> { trailMaker.openRequests(into: $0, as: .message(())) }

        record.sendActions(for: .primaryActionTriggered)

        await settle(until: "the request to arrive") { sent.received.count == 1 }
        #expect(sent.received.last == TrailWidgetDeepLink.recordingURL())
        // The maker's request, had there been one, was sent at the tap, so a
        // marker put in after it is read only once that request has been.
        await makerOpens.drain()
        #expect(makerOpens.received.isEmpty, "the tap reached the maker as well")
        #endif
    }

    /// The recording's capsule stands where the button stood, with its Stop
    /// where the button was — a red button above it that only opened the
    /// recording would be a second Stop that does not stop.
    @Test("the record button steps aside while a recording is live, and comes back")
    func recordButtonFollowsTheRecording() async throws {
        #if os(iOS)
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(), coordinator)
        defer { detach(map) }
        let pill = try #require(coordinator.trailDraftControls)
        let record = try #require(pill.recordButton)
        #expect(!pill.isRecording)
        #expect(!isHiddenInItsPill(record))
        #expect(record.accessibilityLabel == "Record a hike")

        recordingState.isLive = true
        await settle(until: "the button to step aside") { pill.isRecording }
        #expect(isHiddenInItsPill(record))

        recordingState.isLive = false
        await settle(until: "the button to come back") { !pill.isRecording }
        #expect(!isHiddenInItsPill(record))
        #endif
    }

    /// A rotation rebuilds the map, and nothing about the recording changes to
    /// prompt a second pass — so the first one has to get it right.
    @Test("a map built mid-recording has no record button from the start")
    func recordButtonAsideOnFirstBuild() throws {
        #if os(iOS)
        recordingState.isLive = true
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(), coordinator)
        defer { detach(map) }
        let pill = try #require(coordinator.trailDraftControls)
        let record = try #require(pill.recordButton)

        #expect(pill.isRecording)
        #expect(isHiddenInItsPill(record))
        #endif
    }

    #if os(iOS)
    /// Whether the button's capsule of glass is out of its pill's stack: a
    /// hidden arranged subview leaves the stack, and the glass is what the
    /// stack arranges.
    private func isHiddenInItsPill(_ button: UIButton) -> Bool {
        var view: UIView? = button
        while let current = view, !(current.superview is UIStackView) {
            view = current.superview
        }
        return view?.isHidden ?? false
    }
    #endif
}
