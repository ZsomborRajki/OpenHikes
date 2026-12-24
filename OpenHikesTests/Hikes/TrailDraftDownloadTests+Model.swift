//
//  TrailDraftDownloadTests+Model.swift
//  OpenHikesTests
//
//  The same through a real `OpenHikesModel`: the maker hears of an area from
//  the one that opens the downloads.
//

@testable import OpenHikes
import Testing

extension TrailDraftDownloadTests {
    @Test("the maker hears from the app's model that an area has come down")
    func theModelTellsTheMaker() async throws {
        let container = try Fixture.modelContainer()
        let tiles = TileSandbox()
        let photos = PhotoStoreSandbox()
        let ground = Ground()
        let model = OpenHikesModel(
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
                journalDirectory: Scratch.path(),
                automaticallyRecovers: false
            ),
            locationManager: LocationManager(manager: DormantLocationSource()),
            weatherManager: WeatherManager(widgetPublisher: .inert),
            routingGraphProvider: ground.provider,
            defaults: Scratch.defaults()
        )
        let maker = model.trailMaker
        maker.setEditing(true)
        Self.draw(on: maker)
        await settleDelegateHop(until: "the leg to have no path") {
            maker.draft.legs.first?.snap == .unmapped(.noPathBetween)
        }

        ground.install()
        model.offlineCountries.downloadsDidOpen()

        await settleDelegateHop(until: "the leg to follow the area's path") { maker.draft.legs.first?.snap == .snapped }
    }
}
