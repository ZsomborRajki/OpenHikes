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
    private let sandbox = TileSandbox()
    private let presentation = SheetPresentation(detent: .medium)
    private let hike: Hike

    init() throws {
        container = try Fixture.modelContainer()
        model = OpenHikesModel(
            container: container,
            backgroundTracker: BackgroundTrailTracker(
                container: container,
                monitor: StubLocationMonitor(),
                defaults: Scratch.defaults()
            ),
            autoSaveController: AutoSaveController(store: sandbox.store, drainInterval: nil),
            hikeRecorder: HikeRecorder(container: container),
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
            photoPins: PhotoMapPinController(),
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

    @Test("a Save refused for a newer version's edit closes the screen, and writes nothing on the way out")
    func aSaveOverANewerVersionClosesTheScreen() async throws {
        let window = try openEditor()
        defer { window.dismiss() }
        let session = try await openedSession(in: window)
        session.move(.end, to: RouteEditChecksTests.savedDistances[6])
        #expect(session.hasChanges, "precondition: a cut to save")
        try edit(hike, as: .newerVersion)
        let context = container.mainContext
        let destination = RouteTrimSession.Destination(hike: hike, context: context) { [hike] in hike.route }

        #expect(await !session.save(to: destination, tappedOn: session.sourcesRevision))
        #expect(session.refusal == .newerVersion)
        try await window.pressOK(on: "This route can’t be edited yet.")

        #expect(presentation.path == [.hike(hike)])
        #expect(session.isEnded)
        #expect(hike.route == RouteEditChecksTests.saved)
        #expect(hike.routeEditData == Self.unreadableRecord)
        #expect(hike.originalRoute.isEmpty)
        #expect(!context.hasChanges)
    }

    /// The other device's edit can refuse a Save under way and the load, in
    /// either order, before the first one's alert is answered.
    @Test(
        "OK closes the screen when either refusal under it says to",
        arguments: [(RouteEditRefusal.lineChanged, RouteEditRefusal.newerVersion), (.newerVersion, .lineChanged)]
    )
    func twoRefusalsUnderOneAlertCloseTheScreen(first: RouteEditRefusal, second: RouteEditRefusal) async throws {
        let window = try openEditor()
        defer { window.dismiss() }
        let session = try await openedSession(in: window)
        session.refusal = first
        await window.settle(until: "the first refusal's alert is up") { window.shownAlert != nil }
        session.refusal = second
        await settleDelegateHop()
        window.render()

        try await window.pressOK(on: try #require(first.errorDescription))

        #expect(presentation.path == [.hike(hike)])
    }

    @Test("OK on a change that was refused leaves the screen up")
    func aRefusedChangeKeepsTheScreen() async throws {
        let window = try openEditor()
        defer { window.dismiss() }
        let session = try await openedSession(in: window)

        for refusal in [RouteEditRefusal.lineChanged, .noMappedWay, .noOriginal, .notSaved, .tooMuchToKeep] {
            session.refusal = refusal
            try await window.pressOK(on: try #require(refusal.errorDescription))
            #expect(presentation.path == [.hike(hike), .routeEdit(hike)], "\(refusal)")
        }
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
