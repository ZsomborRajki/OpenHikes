//
//  RouteEditRefusalTests.swift
//  OpenHikesTests
//
//  What *OK* does on *Edit Route*'s alert, in the sheet's own stack: a route
//  that cannot be edited here yet closes the screen, and a change that was
//  refused leaves it up.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import SwiftUI
import Testing
import UIKit

@MainActor
@Suite("Route edit refusal")
struct RouteEditRefusalTests {
    /// What another of the hiker's devices did to the hike.
    enum Unopenable: CaseIterable {
        /// Its edit record is a later build's.
        case newerVersion
        /// Its original line has not come yet.
        case notHereYet
    }

    private static let unreadableRecord = Data("a record this build cannot read".utf8)

    private let container: ModelContainer
    private let model: OpenHikesModel
    private let tiles = TileSandbox()
    private let photos = PhotoStoreSandbox()
    private let presentation = SheetPresentation(detent: .medium)
    private let hike: Hike

    init() throws {
        container = try Fixture.modelContainer()
        model = OpenHikesModel(
            container: container,
            backgroundTracker: BackgroundTrailTracker(
                container: container,
                monitor: StubLocationMonitor(),
                regionMonitor: FakeTrailRegionMonitor(),
                defaults: Scratch.defaults()
            ),
            autoSaveController: AutoSaveController(store: tiles.store, drainInterval: nil),
            hikeRecorder: HikeRecorder(
                container: container,
                photoStore: photos.store,
                source: StubRecordingLocationSource(),
                defaults: Scratch.defaults(),
                powerMonitor: PowerStateMonitor(read: { PowerState() }, observesNotifications: false),
                journalDirectory: Scratch.path(),
                automaticallyRecovers: false
            ),
            locationManager: LocationManager(manager: DormantLocationSource()),
            weatherManager: WeatherManager(widgetPublisher: .inert),
            defaults: Scratch.defaults()
        )
        hike = Fixture.hike(in: container.mainContext, route: RouteEditChecksTests.saved)
        try container.mainContext.save()
    }

    /// The sheet with *Edit Route* pushed over the hike's screen.
    private func openEditor() throws -> HostedWindow {
        presentation.path = [.hike(hike), .routeEdit(hike)]
        let sheet = MapSheet(
            selectedHike: .constant(nil),
            presentation: presentation,
            highlight: RouteHighlight(),
            walkHighlight: WalkHighlight(),
            mapController: MapController(),
            photoCapture: PhotoCaptureController(),
            photoPins: PhotoMapPinController(store: photos.store),
            placePins: TrailPlacePinController(),
            trailMaker: TrailDraftController()
        )
        return try HostedWindow(sheet.modelContainer(container).environment(model))
    }

    /// The visit the screen shows, once its line is open.
    private func openedSession(in window: HostedWindow) async throws -> RouteTrimSession {
        await window.settle(until: "Edit Route has its line") { model.routeTrim.session?.line != nil }
        return try #require(model.routeTrim.session)
    }

    private func edit(_ hike: Hike, as why: Unopenable) throws {
        switch why {
        case .newerVersion:
            hike.routeEditData = Self.unreadableRecord
        case .notHereYet:
            hike.routeEdit = RouteEdit(
                original: RouteEdit.Original(
                    distanceMeters: hike.distanceMeters,
                    date: hike.date,
                    recordedWalk: nil,
                    notOnFoot: nil
                ),
                lineRevision: TrailWalkRecord.routeRevision(of: hike.route)
            )
        }
        try container.mainContext.save()
    }

    @Test("OK closes Edit Route on a route that cannot be edited here yet", arguments: Unopenable.allCases)
    func anUnopenableRouteClosesTheScreen(why: Unopenable) async throws {
        try edit(hike, as: why)
        let window = try openEditor()
        defer { window.dismiss() }

        try await window.pressOK(on: "This route can’t be edited yet.")

        #expect(presentation.path == [.hike(hike)])
        await window.settle(until: "the hike's screen is on top") { window.openScreens == 2 }
    }

    /// The changes nobody saved go with the screen.
    @Test("a Save refused because the route cannot be edited here closes the screen, and leaves the hike as it was")
    func aSaveRefusedForTheRouteClosesTheScreen() async throws {
        let window = try openEditor()
        defer { window.dismiss() }
        let session = try await openedSession(in: window)
        session.move(.end, to: RouteEditChecksTests.savedDistances[6])
        #expect(session.hasChanges, "precondition: a cut to save")
        session.refuse(.newerVersion)

        try await window.pressOK(on: "This route can’t be edited yet.")

        #expect(presentation.path == [.hike(hike)])
        #expect(session.isEnded)
        #expect(hike.route == RouteEditChecksTests.saved)
        #expect(hike.routeEditData == nil)
        #expect(hike.originalRoute.isEmpty)
        #expect(!container.mainContext.hasChanges)
    }

    @Test("OK closes the screen when the route is refused under a refused Save's alert")
    func aRouteRefusedUnderAnAlertClosesTheScreen() async throws {
        let window = try openEditor()
        defer { window.dismiss() }
        let session = try await openedSession(in: window)
        session.refuse(.lineChanged)
        await window.settle(until: "the refused Save's alert is up") { window.shownAlert != nil }
        try edit(hike, as: .newerVersion)
        await window.settle(until: "the route is refused") { session.refusal == .newerVersion }

        try await window.pressOK(on: "This route couldn’t be saved.")

        #expect(presentation.path == [.hike(hike)])
    }

    @Test("OK on a change that was refused leaves the screen up")
    func aRefusedChangeKeepsTheScreen() async throws {
        let window = try openEditor()
        defer { window.dismiss() }
        let session = try await openedSession(in: window)
        session.refuse(.lineChanged)

        try await window.pressOK(on: "This route couldn’t be saved.")

        #expect(presentation.path == [.hike(hike), .routeEdit(hike)])
        for other in [RouteEditRefusal.noMappedWay, .noOriginal, .notSaved, .tooMuchToKeep] {
            #expect(!other.closesTheEditor, "\(other)")
        }
    }

    @Test("a change refused after the route was does not take its place")
    func aRefusedRouteStands() {
        let session = RouteTrimSession()
        session.refuse(.lineChanged)
        session.refuse(.newerVersion)
        session.refuse(.lineChanged)

        #expect(session.refusal == .newerVersion)
    }

    /// The other device's edit and its revert came one after the other.
    @Test("a read that a newer edit overtook refuses nothing")
    func anOvertakenReadRefusesNothing() async throws {
        try edit(hike, as: .notHereYet)
        let sources = await RouteEditSources.reading(hike, drawn: hike.route, in: container)
        #expect(sources.isMissingOriginal, "precondition: a read that would refuse")
        let session = RouteTrimSession()

        let load = Task { await session.load(sources) }
        load.cancel()
        await load.value

        #expect(session.refusal == nil)
    }
}

private extension HostedWindow {
    var openScreens: Int? { Self.stack(in: root)?.viewControllers.count }

    /// The alert, once it has come up.
    var shownAlert: UIAlertController? {
        var top = root
        while let presented = top?.presentedViewController { top = presented }
        guard let alert = top as? UIAlertController, alert.viewIfLoaded?.window != nil, !alert.isBeingPresented,
              !alert.isBeingDismissed else { return nil }
        return alert
    }

    private static func stack(in controller: UIViewController?) -> UINavigationController? {
        guard let controller else { return nil }
        if let stack = controller as? UINavigationController { return stack }
        return controller.children.lazy.compactMap { stack(in: $0) }.first
    }

    /// Does what a tap on *OK* does: runs the button's action, and takes the
    /// alert down. UIKit has no public way to tap an alert's button.
    func pressOK(on title: String) async throws {
        typealias Handler = @convention(block) (UIAlertAction) -> Void
        await settle(until: "the alert is up: \(title)") { shownAlert?.title == title }
        let alert = try #require(shownAlert)
        let action = try #require(alert.actions.first { $0.title == "OK" })
        try #require(action.responds(to: NSSelectorFromString("handler")))
        let handler = try #require(action.value(forKey: "handler"))
        unsafeBitCast(handler as AnyObject, to: Handler.self)(action)
        alert.dismiss(animated: false)
        await settle(until: "the alert is gone: \(title)") { alert.viewIfLoaded?.window == nil }
    }
}
