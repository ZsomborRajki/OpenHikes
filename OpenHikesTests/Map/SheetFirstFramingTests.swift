//
//  SheetFirstFramingTests.swift
//  OpenHikesTests
//
//  A screen that brings what it is about into view does it once a push. A
//  turn of the phone takes the sheet's stack down and builds it again in the
//  side panel, on the same ``SheetPresentation``, and the screen built there
//  must leave the camera where the hiker has moved it. Here the turn is a
//  second window on the same presentation.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import SwiftUI
import Testing
import UIKit

@MainActor
@Suite("Sheet first framing")
struct SheetFirstFramingTests {
    private let container: ModelContainer
    private let model: OpenHikesModel
    private let sandbox = TileSandbox()
    private let presentation = SheetPresentation(detent: .medium)
    private let mapController = MapController()
    private let maker = TrailDraftController()

    init() throws {
        container = try Fixture.modelContainer()
        model = OpenHikesModel(
            container: container,
            backgroundTracker: BackgroundTrailTracker(
                container: container,
                monitor: StubLocationMonitor(),
                defaults: try makeScratchDefaults()
            ),
            autoSaveController: AutoSaveController(store: sandbox.store, drainInterval: nil),
            hikeRecorder: HikeRecorder(container: container),
            locationManager: LocationManager(manager: DormantLocationSource()),
            weatherManager: WeatherManager(widgetPublisher: .inert),
            significantLocations: SignificantLocationFeed(monitor: DormantLocationSource()),
            defaults: try makeScratchDefaults()
        )
    }

    /// The sheet's stack in a window of its own.
    private func host() throws -> UIWindow {
        let scene = try #require(
            UIApplication.shared.connectedScenes.lazy.compactMap { $0 as? UIWindowScene }.first,
            "app-hosted tests run inside the app, which has a scene"
        )
        let sheet = MapSheet(
            selectedHike: .constant(nil),
            presentation: presentation,
            highlight: RouteHighlight(),
            walkHighlight: WalkHighlight(),
            mapController: mapController,
            photoCapture: PhotoCaptureController(),
            photoPins: PhotoMapPinController(),
            placePins: TrailPlacePinController(),
            trailMaker: maker
        )
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        window.rootViewController = UIHostingController(rootView: sheet.modelContainer(container).environment(model))
        window.isHidden = false
        window.layoutIfNeeded()
        return window
    }

    private func takeDown(_ window: UIWindow) {
        window.isHidden = true
        window.rootViewController = nil
    }

    /// Waits for the screen titled `title` to be the one that has appeared on
    /// top, and for what it asked as it came up.
    private func settle(_ window: UIWindow, on title: String) async {
        await settleDelegateHop(until: "\(title) is the screen on top") {
            window.layoutIfNeeded()
            guard let stack = Self.stack(in: window.rootViewController), stack.transitionCoordinator == nil,
                  let top = stack.topViewController, top.navigationItem.title == title else { return false }
            return top.viewIfLoaded?.window === window
        }
        await settleDelegateHop()
    }

    private static func stack(in controller: UIViewController?) -> UINavigationController? {
        guard let controller else { return nil }
        if let stack = controller as? UINavigationController { return stack }
        return controller.children.lazy.compactMap { stack(in: $0) }.first
    }

    private static func photo(_ page: Int) -> CommonsPhoto {
        CommonsPhoto(
            pin: CommunityPhotoPin(
                capturedAt: Date(timeIntervalSince1970: 1_600_000_000),
                coordinate: CLLocationCoordinate2D(latitude: 47 + Double(page) / 100, longitude: 13)
            ),
            fileURL: URL(filePath: "/tmp/community-commons/a/commons-\(page).jpeg"),
            credit: CommonsPhotoCredit(
                author: nil,
                license: HikePhotoLicense(
                    name: "CC0",
                    url: nil,
                    sourceURL: URL(string: "https://commons.wikimedia.org/wiki/File:\(page).jpg")
                        ?? URL(filePath: "/")
                )
            )
        )
    }

    @Test("a group of photographs is brought into view once a push, through a turn and Back from a photograph")
    func aGroupIsRevealedOncePerPush() async throws {
        let group = [Self.photo(1), Self.photo(2)]
        presentation.showCommonsPhotos(group)
        let upright = try host()
        await settle(upright, on: "Photos")
        #expect(mapController.showRegionRequest == 1, "precondition: the group is brought into view as it opens")
        takeDown(upright)

        presentation.layout = .sidePanel
        let turned = try host()
        defer { takeDown(turned) }
        await settle(turned, on: "Photos")
        #expect(mapController.showRegionRequest == 1, "a turn must leave the camera where the hiker has it")

        // What a tile does — see `MapSheet+CommonsPhotos.swift`.
        presentation.path.append(.commonsPhoto(Self.photo(2)))
        await settle(turned, on: "Photo")
        #expect(mapController.revealedSpot?.latitude == Self.photo(2).pin.coordinate?.latitude)
        let withThePhoto = mapController.showRegionRequest
        presentation.path.removeLast()
        await settle(turned, on: "Photos")
        #expect(mapController.showRegionRequest == withThePhoto, "Back from a photograph must not move the map")

        presentation.path.removeAll()
        await settleDelegateHop(until: "the group is popped") {
            turned.layoutIfNeeded()
            return Self.stack(in: turned.rootViewController)?.viewControllers.count == 1
        }
        presentation.showCommonsPhotos(group)
        await settle(turned, on: "Photos")
        #expect(mapController.showRegionRequest == withThePhoto + 1, "opened again, it is brought into view again")
    }

    @Test("the trail maker frames its drawing once a push, through a turn")
    func theMakerFramesItsDrawingOncePerPush() async throws {
        maker.draft.append(CLLocationCoordinate2D(latitude: 47, longitude: 13), named: "Hut")
        maker.draft.append(CLLocationCoordinate2D(latitude: 47.01, longitude: 13), named: "Summit")
        presentation.path = [.trailDraft]
        let upright = try host()
        await settle(upright, on: "New Trail")
        #expect(mapController.showRegionRequest == 1, "precondition: the drawing is framed as the maker opens")
        takeDown(upright)

        presentation.layout = .sidePanel
        let turned = try host()
        defer { takeDown(turned) }
        await settle(turned, on: "New Trail")
        #expect(mapController.showRegionRequest == 1, "a turn must leave the camera where the hiker has it")
    }
}
