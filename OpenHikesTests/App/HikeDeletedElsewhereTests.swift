//
//  HikeDeletedElsewhereTests.swift
//  OpenHikesTests
//
//  What is left on this device of a hike the hiker deleted on another one: no
//  selection, no screen, no walk and no id for the next launch. The deletion
//  is made as `SelectedLineStoreWatchTests` has iCloud's import make one, and
//  the screens are the sheet's own, in a window.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import OpenHikesShared
import SwiftData
import SwiftUI
import Testing
import UIKit

@MainActor
@Suite("Hike deleted elsewhere")
struct HikeDeletedElsewhereTests {
    /// What the hiker is in the middle of.
    enum Screen: String, CaseIterable, Sendable {
        case hike = "the hike"
        case placeForm = "Edit Place"
        case placesAround = "Places Around Trail"
        case routeEdit = "Edit Route"
        case walk = "a walk's summary"
        /// With no screen of the hike's own under it.
        case walkFromHistory = "a walk opened from History"
    }

    private static let place = TrailPlace(latitude: 47.605, longitude: 12.98, name: "Boathouse", symbol: .shelter)

    private let container: ModelContainer
    private let model: OpenHikesModel
    private let defaults = Scratch.defaults()
    private let tiles = TileSandbox()
    private let photos = PhotoStoreSandbox()
    private let shown = Shown()
    private let presentation: SheetPresentation
    private let highlight = RouteHighlight()

    private var context: ModelContext { container.mainContext }

    init() throws {
        // On disk, as the app opens them: see `SelectedLineStoreWatchTests`.
        container = try Scratch.container()
        presentation = SheetPresentation(detent: .medium)
        model = OpenHikesModel(
            container: container,
            backgroundTracker: BackgroundTrailTracker(
                container: container,
                monitor: StubLocationMonitor(),
                regionMonitor: FakeTrailRegionMonitor(),
                defaults: Scratch.defaults(),
                basemaps: TrailBasemapRenderer()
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
            // With no tracker: a walk's end would clear the host app's widget.
            walkSession: TrailWalkSession(context: container.mainContext),
            defaults: defaults
        )
    }

    /// A hike with a place and a walk, saved and selected as a tap selects it.
    private func selectedHike(titled title: String = "Deleted elsewhere") async throws -> Hike {
        let hike = Fixture.hike(in: context, title: title, route: RouteEditChecksTests.saved)
        hike.addPlace(Self.place, in: context)
        let walk = Fixture.walk(of: hike)
        context.insert(walk)
        walk.hike = hike
        try await RemoteChangeLog.save(context, settling: hike)
        select(hike)
        await settleDelegateHop(until: "the hike is followed") { model.selectedLineStoreWatch.isSettled }
        return hike
    }

    private func select(_ hike: Hike?) {
        shown.hike = hike
        model.selectedHikeDidChange(to: hike)
    }

    private func deleteElsewhere(_ hikeID: UUID) async throws {
        try await SelectedLineStoreWatchTests.saveElsewhere(hikeID, in: container) { stored in
            stored.modelContext?.delete(stored)
        }
    }

    /// The map's sheet, with what `OpenHikesView` keeps around it.
    private func host() throws -> HostedWindow {
        try HostedWindow(
            RootStandIn(
                shown: shown,
                presentation: presentation,
                highlight: highlight,
                photoPins: PhotoMapPinController(store: photos.store)
            )
            .modelContainer(container)
            .environment(model)
        )
    }

    private func open(_ screen: Screen, of hike: Hike, in window: HostedWindow) async throws {
        let walk = try #require(hike.walks?.first)
        presentation.path = switch screen {
        case .hike: [.hike(hike)]
        case .placeForm: [.hike(hike), .place(hike, Self.place.id)]
        case .placesAround: [.hike(hike), .placesAround(hike)]
        case .routeEdit: [.hike(hike), .routeEdit(hike)]
        case .walk: [.hike(hike), .walk(walk)]
        case .walkFromHistory: [.walk(walk)]
        }
        let depth = presentation.path.count + 1
        await window.settle(until: "\(screen.rawValue) is on top") { window.openScreens == depth }
        switch screen {
        case .placeForm:
            let session = presentation.session(for: .place(hike, Self.place.id)) { HikePlaceEditSession() }
            let draft = HikePlaceDraft(editing: Self.place)
            draft.name = "Ferry"
            session.edit = draft
            await window.settle(until: "the form is up") { window.root?.presentedViewController != nil }
        case .routeEdit:
            await window.settle(until: "Edit Route has its line") { model.routeTrim.session?.line != nil }
            let session = try #require(model.routeTrim.session)
            session.move(.end, to: RouteEditChecksTests.savedDistances[6])
            #expect(session.hasChanges, "precondition: a cut nobody saved")
        case .hike, .placesAround, .walk, .walkFromHistory:
            break
        }
    }

    @Test("its screens close with nothing written, and nothing goes on holding it", arguments: Screen.allCases)
    func itsScreensClose(screen: Screen) async throws {
        let hike = try await selectedHike()
        let hikeID = hike.id
        let window = try host()
        defer { window.dismiss() }
        try await open(screen, of: hike, in: window)
        #expect(defaults.string(forKey: SettingsKey.lastSelectedHikeID) == hikeID.uuidString)

        try await deleteElsewhere(hikeID)

        await window.settle(until: "the library is all that is left") {
            presentation.path.isEmpty && window.isAtTheRoot && window.root?.presentedViewController == nil
        }
        #expect(shown.hike == nil)
        #expect(defaults.string(forKey: SettingsKey.lastSelectedHikeID) == nil, "or the next launch tracks it")
        try context.save()
        #expect(try ModelContext(container).fetchCount(FetchDescriptor<Hike>()) == 0)
        #expect(try ModelContext(container).fetchCount(FetchDescriptor<TrailPoint>()) == 0)
        #expect(try ModelContext(container).fetchCount(FetchDescriptor<HikeWalk>()) == 0)
    }

    @Test("a photograph of it closes with its screen")
    func anOpenPhotographCloses() async throws {
        let hike = try await selectedHike()
        let window = try host()
        defer { window.dismiss() }
        try await open(.hike, of: hike, in: window)
        presentation.photoGallery.open(at: .hike(UUID())) { Color.black }
        #expect(presentation.photoGallery.isOpen, "precondition")

        try await deleteElsewhere(hike.id)

        await window.settle(until: "the library is all that is left") {
            presentation.path.isEmpty && window.isAtTheRoot
        }
        #expect(!presentation.photoGallery.isOpen)
    }

    @Test("the walk along it ends, with no row to keep")
    func itsWalkEnds() async throws {
        let hike = try await selectedHike()
        #expect(model.walkSession.start(hike: hike, profile: RouteProfile(route: hike.route)))
        let window = try host()
        defer { window.dismiss() }

        try await deleteElsewhere(hike.id)

        await window.settle(until: "the walk and the selection are gone") {
            model.walkSession.walkedHikeID == nil && shown.hike == nil
        }
        #expect(!model.walkSession.canStartByHand(hike))
        let sidecar = try HikeLocalState.fetchExisting(for: hike.id, in: ModelContext(container))
        #expect(sidecar?.walkInProgress != nil, "kept with its sidecar, for a hike that comes back")
    }

    @Test("a widget pinned to it has nothing left to draw", .enabled(if: SharedStoreProbe.isAvailable))
    func itsWidgetIsCleared() async throws {
        let hike = try await selectedHike()
        let hikeID = hike.id
        SharedStore.saveTrailSnapshot(
            SharedTrailSnapshot(
                hikeID: hikeID,
                title: "Pinned",
                tintHex: "#34C759",
                totalDistanceMeters: 1000,
                polyline: [.init(latitude: 47.5, longitude: 11), .init(latitude: 47.51, longitude: 11)]
            )
        )
        defer { SharedStore.clearTrailSnapshot(for: hikeID) }
        try #require(SharedStore.hasTrailSnapshot(for: hikeID))

        try await deleteElsewhere(hikeID)

        await settleDelegateHop(until: "the hike is found gone") { !hike.isAttached }
        #expect(!SharedStore.hasTrailSnapshot(for: hikeID))
    }

    @Test("a Save in Edit Route that is under way as the hike goes writes nothing")
    func aSaveUnderWayWritesNothing() async throws {
        let hike = try await selectedHike()
        let hikeID = hike.id
        let window = try host()
        defer { window.dismiss() }
        try await open(.routeEdit, of: hike, in: window)
        let session = try #require(model.routeTrim.session)
        let line = ShownLine()
        line.show(hike, selection: model.selectedLine, followedBy: model.selectedLineStoreWatch)
        _ = await line.landedLine()
        var target = RouteTrimSession.Destination(hike: hike, context: context, health: nil, line: line)
        target.settle = {
            await #expect(throws: Never.self) { try await deleteElsewhere(hikeID) }
            await line.settle()
        }

        #expect(await !session.save(to: target, tappedOn: session.sourcesRevision))

        #expect(session.refusal == nil)
        #expect(hike.routeEditData == nil)
        await window.settle(until: "the library is all that is left") {
            presentation.path.isEmpty && window.isAtTheRoot
        }
    }

    @Test("a hike that is only shown, with another one selected, closes and leaves the selection")
    func aHikeThatIsNotSelectedCloses() async throws {
        let hike = try await selectedHike()
        let other = Fixture.hike(in: context, title: "Selected")
        try await RemoteChangeLog.save(context, settling: other)
        select(other)
        await settleDelegateHop(until: "the other hike is followed") { model.selectedLineStoreWatch.isSettled }
        let window = try host()
        defer { window.dismiss() }
        try await open(.hike, of: hike, in: window)

        try await deleteElsewhere(hike.id)

        await window.settle(until: "the library is all that is left") {
            presentation.path.isEmpty && window.isAtTheRoot
        }
        #expect(shown.hike == other)
        #expect(defaults.string(forKey: SettingsKey.lastSelectedHikeID) == other.id.uuidString)
    }

    @Test("another hike's deletion closes nothing")
    func anotherHikesDeletionClosesNothing() async throws {
        let other = Fixture.hike(in: context, title: "Deleted")
        let hike = try await selectedHike(titled: "Still here")
        let window = try host()
        defer { window.dismiss() }
        try await open(.walk, of: hike, in: window)
        let path = presentation.path
        let checks = model.selectedLineStoreWatch.completedChecks

        try await deleteElsewhere(other.id)
        await window.settle(until: "the store has been looked at") {
            model.selectedLineStoreWatch.completedChecks > checks && model.selectedLineStoreWatch.isSettled
        }

        #expect(presentation.path == path)
        #expect(shown.hike == hike)
        #expect(hike.isAttached)
    }

    // MARK: The next launch

    @Test("a launch lets go of the stored hike when it is gone, and keeps its id when the store cannot be read")
    func aLaunchLetsGoOfAStoredHikeThatIsGone() async throws {
        let hike = try await selectedHike()
        let stored = hike.id.uuidString
        #expect(model.lastSelectedHike { _ in hike } === hike)

        #expect(model.lastSelectedHike { _ in throw CocoaError(.fileReadUnknown) } == nil)
        #expect(defaults.string(forKey: SettingsKey.lastSelectedHikeID) == stored, "a failed read says nothing")

        #expect(model.lastSelectedHike { _ in nil } == nil)
        #expect(defaults.string(forKey: SettingsKey.lastSelectedHikeID) == nil)
    }
}

/// The selection, which `OpenHikesView` keeps in its state.
@Observable
private final class Shown {
    var hike: Hike?
}

private struct RootStandIn: View {
    @Environment(OpenHikesModel.self) private var model
    let shown: Shown
    let presentation: SheetPresentation
    let highlight: RouteHighlight
    let photoPins: PhotoMapPinController
    @State private var walkHighlight = WalkHighlight()
    @State private var mapController = MapController()
    @State private var photoCapture = PhotoCaptureController()

    private var selection: Binding<Hike?> {
        Binding(get: { shown.hike }, set: { hike in
            shown.hike = hike
            model.selectedHikeDidChange(to: hike)
        })
    }

    var body: some View {
        MapSheet(
            selectedHike: selection,
            presentation: presentation,
            highlight: highlight,
            walkHighlight: walkHighlight,
            mapController: mapController,
            photoCapture: photoCapture,
            photoPins: photoPins,
            placePins: model.placePins,
            trailMaker: model.trailMaker
        )
        .task {
            for await hikeID in model.hikesFoundGone.events() {
                model.letGo(ofDeletedHike: hikeID, selectedHike: selection, sheet: presentation, highlight: highlight)
            }
        }
    }
}

private extension HostedWindow {
    var openScreens: Int? { stack?.viewControllers.count }

    /// Whether the stack is back at its root with no pop under way: a pop that
    /// outlives its test draws a hike whose container has gone.
    var isAtTheRoot: Bool {
        guard let stack else { return false }
        return stack.viewControllers.count == 1 && stack.transitionCoordinator == nil
    }

    private var stack: UINavigationController? {
        func search(_ controller: UIViewController) -> UINavigationController? {
            controller as? UINavigationController ?? controller.children.lazy.compactMap(search).first
        }
        return root.flatMap(search)
    }
}
