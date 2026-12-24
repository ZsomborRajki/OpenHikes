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
    private let journals = Scratch.path()
    /// Follows every recording that begins, whatever is on the sheet. So once
    /// it has, the sheet has heard of the start as well.
    private let witness = MapController()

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
            hikeRecorder: HikeRecorder(
                container: container,
                source: StubRecordingLocationSource(),
                defaults: Scratch.defaults(),
                journalDirectory: journals,
                automaticallyRecovers: false
            ),
            locationManager: LocationManager(manager: DormantLocationSource()),
            weatherManager: WeatherManager(widgetPublisher: .inert),
            defaults: Scratch.defaults()
        )
    }

    /// The sheet's stack in a window of its own.
    private func host() throws -> HostedWindow {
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
        let onRecording = SheetPresentation(detent: .medium)
        onRecording.path = [.recording]
        let witnessed = sheet.modifier(RecordingStartFollow(
            recorder: model.hikeRecorder,
            presentation: onRecording,
            mapController: witness
        ))
        return try HostedWindow(witnessed.modelContainer(container).environment(model))
    }

    /// Waits for the screen titled `title` to be the one that has appeared on
    /// top, and for what it asked as it came up.
    private func settle(_ window: HostedWindow, on title: String) async {
        await window.settle(until: "\(title) is the screen on top") {
            guard let stack = Self.stack(in: window.root), stack.transitionCoordinator == nil,
                  let top = stack.topViewController, top.navigationItem.title == title else { return false }
            return top.viewIfLoaded?.window === window.window
        }
        await settleDelegateHop()
    }

    /// Waits for the recording's bar to offer `button`, which is the recorder's
    /// phase drawn.
    private func settle(_ window: HostedWindow, onBarOffering button: String) async {
        await window.settle(until: "the bar offers \(button)") {
            let bar = Self.stack(in: window.root)?.topViewController?.navigationItem
            let items = bar?.trailingItemGroups.flatMap(\.barButtonItems) ?? []
            return items.contains { $0.accessibilityLabel == button || $0.title == button }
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
        defer { upright.dismiss() }
        await settle(upright, on: "Photos")
        #expect(mapController.askedSpot != nil, "precondition: the group is brought into view as it opens")
        #expect(mapController.command?.id == 1)
        upright.dismiss()

        presentation.layout = .sidePanel
        let turned = try host()
        defer { turned.dismiss() }
        await settle(turned, on: "Photos")
        #expect(mapController.command?.id == 1, "a turn must leave the camera where the hiker has it")

        // What a tile does — see `MapSheet+CommonsPhotos.swift`.
        presentation.path.append(.commonsPhoto(Self.photo(2)))
        await settle(turned, on: "Photo")
        #expect(mapController.askedSpot?.latitude == Self.photo(2).pin.coordinate?.latitude)
        let withThePhoto = try #require(mapController.command?.id)
        presentation.path.removeLast()
        await settle(turned, on: "Photos")
        #expect(mapController.command?.id == withThePhoto, "Back from a photograph must not move the map")

        presentation.path.removeAll()
        await turned.settle(until: "the group is popped") {
            Self.stack(in: turned.root)?.viewControllers.count == 1
        }
        presentation.showCommonsPhotos(group)
        await settle(turned, on: "Photos")
        #expect(mapController.askedSpot != nil)
        #expect(mapController.command?.id == withThePhoto + 1, "opened again, it is brought into view again")
    }

    @Test("Places Around Trail frames the trail once a push, through a turn and Back from Add Place")
    func placesAroundFramesTheTrailOncePerPush() async throws {
        let hike = Fixture.hike(in: container.mainContext)
        presentation.path = [.placesAround(hike)]
        let upright = try host()
        defer { upright.dismiss() }
        await settle(upright, on: "Places Around Trail")
        #expect(mapController.askedToFitRoute, "precondition: the trail is framed as the screen opens")
        #expect(mapController.command?.id == 1)
        upright.dismiss()

        presentation.layout = .sidePanel
        let turned = try host()
        defer { turned.dismiss() }
        await settle(turned, on: "Places Around Trail")
        #expect(mapController.command?.id == 1, "a turn must leave the map where the hiker has it")

        // What a press on the map does: see `MapSheet+Places.swift`.
        let spot = HikePlaceSpot(CLLocationCoordinate2D(latitude: 47, longitude: 13))
        presentation.path.append(.newPlace(hike, spot))
        await settle(turned, on: "New Place")
        presentation.path.removeLast()
        await settle(turned, on: "Places Around Trail")
        #expect(mapController.command?.id == 1, "Back from Add Place must not move the map")

        presentation.path.removeAll()
        await turned.settle(until: "the screen is popped") {
            Self.stack(in: turned.root)?.viewControllers.count == 1
        }
        presentation.path = [.placesAround(hike)]
        await settle(turned, on: "Places Around Trail")
        #expect(mapController.askedToFitRoute)
        #expect(mapController.command?.id == 2, "opened again, it frames the trail again")
    }

    /// The recording is under way before the screen is pushed, as from the
    /// map's record button.
    @Test("the recording's screen has the map follow once a push, through a turn and Back from Add Place")
    func theRecordingIsFollowedOncePerPush() async throws {
        await model.hikeRecorder.start()
        let hike = try #require(model.hikeRecorder.currentHike)
        presentation.path = [.recording]
        let upright = try host()
        defer { upright.dismiss() }
        await settle(upright, on: "Record Hike")
        #expect(mapController.askedToFollowUser, "precondition: the map follows as the screen opens")
        #expect(mapController.command?.id == 1)
        upright.dismiss()

        presentation.layout = .sidePanel
        let turned = try host()
        defer { turned.dismiss() }
        await settle(turned, on: "Record Hike")
        #expect(mapController.command?.id == 1, "a turn must leave the map where the hiker has it")

        // What *Places Nearby* and a press on its map do: see
        // `MapSheet+Places.swift`.
        presentation.path.append(.placesNearby(hike))
        await settle(turned, on: "Places Nearby")
        let spot = HikePlaceSpot(CLLocationCoordinate2D(latitude: 47, longitude: 13))
        presentation.path.append(.newPlace(hike, spot))
        await settle(turned, on: "New Place")
        #expect(mapController.command?.id == 1, "the map must stay under the new place's pin")
        presentation.path.removeLast()
        await settle(turned, on: "Places Nearby")
        presentation.path.removeLast()
        await settle(turned, on: "Record Hike")
        #expect(mapController.command?.id == 1, "Back must leave the map where the hiker has it")

        presentation.path.removeAll()
        await turned.settle(until: "the screen is popped") {
            Self.stack(in: turned.root)?.viewControllers.count == 1
        }
        presentation.path = [.recording]
        await settle(turned, on: "Record Hike")
        #expect(mapController.askedToFollowUser)
        #expect(mapController.command?.id == 2, "opened again, it has the map follow again")
    }

    @Test("a recording that begins on its screen is followed, and not again at a Resume")
    func aRecordingBegunOnItsScreenIsFollowed() async throws {
        let recorder = model.hikeRecorder
        presentation.path = [.recording]
        let window = try host()
        defer { window.dismiss() }
        await settle(window, on: "Record Hike")
        let onOpening = try #require(mapController.command?.id)

        await recorder.start()
        #expect(recorder.phase == .waitingForFix, "precondition: the recording has begun")
        await window.settle(until: "the map is asked to follow the recording") {
            mapController.command?.id == onOpening + 1
        }
        #expect(mapController.askedToFollowUser)

        await settle(window, onBarOffering: "Pause")
        recorder.pause()
        await settle(window, onBarOffering: "Resume")
        await recorder.resume()
        await settle(window, onBarOffering: "Pause")
        #expect(mapController.command?.id == onOpening + 1, "a Resume must leave the map where the hiker has it")
    }

    /// The Live Activity can open the screen while the launch still reads the
    /// journal of the recording it shows.
    @Test("a recording recovered under its open screen is not followed a second time")
    func aRecoveredRecordingIsFollowedOnce() async throws {
        try await TrackJournal(directory: journals).start(sessionID: UUID(), startedAt: .now)
        presentation.path = [.recording]
        let window = try host()
        defer { window.dismiss() }
        await settle(window, on: "Record Hike")
        let onOpening = try #require(mapController.command?.id)

        await model.hikeRecorder.recoverOpenSession()
        #expect(model.hikeRecorder.isActive, "precondition: the recording was recovered")
        await settle(window, onBarOffering: "Pause")
        #expect(mapController.command?.id == onOpening, "the map must stay where the hiker has it")
    }

    /// As Control Center can begin one, with *Add Place* still open for the
    /// walk it has just stopped.
    @Test("a recording that begins under another screen leaves the map alone")
    func aRecordingBegunUnderAnotherScreenIsNotFollowed() async throws {
        let hike = Fixture.hike(in: container.mainContext)
        presentation.path = [.recording]
        let window = try host()
        defer { window.dismiss() }
        await settle(window, on: "Record Hike")
        let onOpening = try #require(mapController.command?.id)

        let spot = HikePlaceSpot(CLLocationCoordinate2D(latitude: 47, longitude: 13))
        presentation.path.append(.newPlace(hike, spot))
        await settle(window, on: "New Place")
        await model.hikeRecorder.start()
        await window.settle(until: "the window hears of the start") { witness.command != nil }
        #expect(mapController.command?.id == onOpening, "the map must stay under the new place's pin")

        presentation.path.removeLast()
        await settle(window, on: "Record Hike")
        #expect(mapController.command?.id == onOpening, "Back must leave the map where the hiker has it")
    }

    @Test("the trail maker frames its drawing once a push, through a turn")
    func theMakerFramesItsDrawingOncePerPush() async throws {
        maker.draft.append(CLLocationCoordinate2D(latitude: 47, longitude: 13), named: "Hut")
        maker.draft.append(CLLocationCoordinate2D(latitude: 47.01, longitude: 13), named: "Summit")
        presentation.path = [.trailDraft]
        let upright = try host()
        defer { upright.dismiss() }
        await settle(upright, on: "New Trail")
        #expect(mapController.askedRegion != nil, "precondition: the drawing is framed as the maker opens")
        #expect(mapController.command?.id == 1)
        upright.dismiss()

        presentation.layout = .sidePanel
        let turned = try host()
        defer { turned.dismiss() }
        await settle(turned, on: "New Trail")
        #expect(mapController.command?.id == 1, "a turn must leave the camera where the hiker has it")
    }
}
