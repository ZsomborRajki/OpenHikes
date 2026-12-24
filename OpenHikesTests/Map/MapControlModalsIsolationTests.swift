//
//  MapControlModalsIsolationTests.swift
//  OpenHikesTests
//
//  Raising what a map control opens must run the modifier that presents it,
//  and neither the root view, which draws the map, nor the sheet's contents.
//

@testable import OpenHikes
import OpenHikesData
import SwiftData
import SwiftUI
import Testing
import UIKit

@MainActor
@Suite("Map control modals isolation")
struct MapControlModalsIsolationTests {
    private let model: OpenHikesModel
    private let tiles = TileSandbox()
    private let modals = MapControlModals()
    private let passes = BodyCounter()

    init() throws {
        let container = try Fixture.modelContainer()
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
                photoStore: PhotoStoreSandbox().store,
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
    }

    /// Each is raised with a card counted in front, so that nothing goes up:
    /// *Map Modes* and the forecast ask the network once they are on screen.
    /// The alert then goes up, which shows that the modifiers were running.
    @Test("raising one runs neither the view that attaches them nor the sheet's contents")
    func raisingLeavesTheRootAlone() async throws {
        let window = try HostedWindow(RootProbe(modals: modals, model: model, passes: passes))
        defer { window.dismiss() }
        await window.settle(until: "the probe rendered") { passes.count > 0 }
        let before = passes.count

        modals.cardDidAppear()
        for control in MapControl.all {
            modals[keyPath: control.flag] = true
            window.render()
            #expect(passes.count == before, "\(control.name) raised")
            modals[keyPath: control.flag] = false
            window.render()
            #expect(passes.count == before, "\(control.name) lowered")
        }
        modals.cardDidDisappear()

        modals.showsLocationAccess = true
        await window.settle(until: "the alert went up") { window.showsAlert }
        modals.showsLocationAccess = false
        await window.settle(until: "the alert came down") { !window.showsAlert }
        #expect(passes.count == before)
    }

    /// The control: without it, the count above could stand still for a
    /// reason that has nothing to do with where a flag is read.
    @Test("a binding built in the root view's own body runs that body")
    func aBindingBuiltInTheRootRunsIt() async throws {
        let window = try HostedWindow(BindingInRootProbe(modals: modals, passes: passes))
        defer { window.dismiss() }
        await window.settle(until: "the probe rendered") { passes.count > 0 }
        let before = passes.count

        modals.showsLocationAccess = true
        await window.settle(until: "the root ran again") { passes.count > before }
    }
}

/// Attaches the modals to a stand-in for the sheet's contents, as the root
/// view does.
private struct RootProbe: View {
    let modals: MapControlModals
    let model: OpenHikesModel
    let passes: BodyCounter

    var body: some View {
        passes.record()
        return ContentsProbe(passes: passes)
            .mapControlModals(modals, model: model)
    }
}

private struct ContentsProbe: View {
    let passes: BodyCounter

    var body: some View {
        passes.record()
        return Text(verbatim: "Sheet")
    }
}

/// What the root view must not do.
private struct BindingInRootProbe: View {
    let modals: MapControlModals
    let passes: BodyCounter

    var body: some View {
        passes.record()
        return Text(verbatim: "Sheet").locationAccessAlert(
            .whileUsing,
            isPresented: modals.binding(Bindable(modals).showsLocationAccess, for: .mapSheet)
        )
    }
}

private extension HostedWindow {
    var showsAlert: Bool { root?.presentedViewController is UIAlertController }
}
