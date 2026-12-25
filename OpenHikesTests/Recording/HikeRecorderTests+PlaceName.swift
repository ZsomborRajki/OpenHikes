//
//  HikeRecorderTests+PlaceName.swift
//  OpenHikesTests
//
//  The town a recording's name begins with: the one it started in, asked about
//  once, at the walk's first fix. See `HikeRecorder+PlaceName.swift`.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import RealModule
import Testing

final class StubRecordingPlaceNaming: RecordingPlaceNaming {
    /// What every question is answered with: `nil` for a lookup that failed or
    /// found nothing.
    var city: String?
    /// Closed, every answer waits.
    let gate = TestGate(isOpen: true)
    private(set) var askedCoordinates: [CLLocationCoordinate2D] = []
    /// How many answers have been handed back. The recorder keeps or drops an
    /// answer in the turn it arrives in, so once this moves a test can say that
    /// one was dropped.
    private(set) var answerCount = 0

    init(city: String?) {
        self.city = city
    }

    func cityName(at coordinate: CLLocationCoordinate2D) async -> String? {
        askedCoordinates.append(coordinate)
        await gate.wait()
        answerCount += 1
        return city
    }
}

extension HikeRecorderTests {
    private func settleStartPlace(of recorder: HikeRecorder) async {
        await settleDelegateHop(until: "the town the walk started in to answer") {
            recorder.startPlaceName != nil
        }
    }

    private func name(_ beginning: String, on date: Date) -> String {
        beginning + RecordingTitle.separator + RecordingTitle.day(date)
    }

    @Test("a walk no trail named is named for the town it started in")
    func aWalkIsNamedForTheTownItStartedIn() async throws {
        let recorder = makeRecorder(placeNames: StubRecordingPlaceNaming(city: "Budapest"))
        await recorder.start()
        source.deliver(fix(latitude: 47.63))
        clock.advance(by: 60)
        source.deliver(fix(latitude: 47.631))
        await settleStartPlace(of: recorder)

        let startedAt = try #require(recorder.sessionStartedAt)
        let townsName = name("Budapest", on: startedAt)
        #expect(await recorder.suggestedTitle() == townsName)
        // Held, not written: the draft is renamed when the hike is saved.
        let draft = try #require(recorder.currentHike)
        #expect(draft.title == HikeRecorder.defaultTitle(for: draft.date))

        let hike = try await recorder.stop()

        #expect(hike.title == townsName)
        #expect(hike.customName == nil, "nobody typed this name")
    }

    @Test("the trail a walk followed stands after the town it started in")
    func theTrailStandsAfterTheTown() async throws {
        let recorder = makeRecorder(placeNames: StubRecordingPlaceNaming(city: "Budapest"))
        await recorder.start()
        walk(recorder, to: 47.63, on: "Ridge Path")
        walk(recorder, to: 47.631, on: "Ridge Path")
        walk(recorder, to: 47.632, on: "Ridge Path")
        await settleDelegateHop(until: "the town to answer") {
            recorder.startPlaceName != nil
        }

        let startedAt = try #require(recorder.sessionStartedAt)
        let offered = name("Budapest – Ridge Path", on: startedAt)
        #expect(await recorder.suggestedTitle() == offered)
        let hike = try await recorder.stop()
        #expect(hike.title == offered)
    }

    @Test("a name the hiker typed outranks the town's")
    func aTypedNameOutranksTheTown() async throws {
        let recorder = makeRecorder(placeNames: StubRecordingPlaceNaming(city: "Budapest"))
        await recorder.start()
        source.deliver(fix(latitude: 47.63))
        clock.advance(by: 60)
        source.deliver(fix(latitude: 47.631))
        await settleStartPlace(of: recorder)

        let hike = try await recorder.stop(customName: "Sunday Walk")

        #expect(hike.displayTitle == "Sunday Walk")
        #expect(hike.title == name("Budapest", on: hike.date))
    }

    @Test("a start with no town to name it keeps the time of day")
    func aStartWithNoTownKeepsTheTimeOfDay() async throws {
        let places = StubRecordingPlaceNaming(city: nil)
        let recorder = makeRecorder(placeNames: places)
        await recorder.start()
        source.deliver(fix(latitude: 47.63))
        clock.advance(by: 60)
        source.deliver(fix(latitude: 47.631))
        await settleDelegateHop(until: "the geocoder to answer") {
            places.answerCount > 0
        }

        #expect(await recorder.suggestedTitle() == nil)
        let hike = try await recorder.stop()
        #expect(hike.title == HikeRecorder.defaultTitle(for: hike.date))
    }

    @Test("the town is asked about once, for the walk's first fix")
    func theTownIsAskedAboutOnce() async throws {
        let places = StubRecordingPlaceNaming(city: "Budapest")
        let recorder = makeRecorder(placeNames: places)
        await recorder.start()
        source.deliver(fix(latitude: 47.63, longitude: 19.05))
        clock.advance(by: 60)
        source.deliver(fix(latitude: 47.631, longitude: 19.05))
        recorder.pause()
        clock.advance(by: 300)
        await recorder.resume()
        source.deliver(fix(latitude: 47.6312, longitude: 19.05))
        // A question a later fix asked would be in by the end of the save.
        _ = try await recorder.stop()

        let asked = try #require(places.askedCoordinates.first)
        #expect(places.askedCoordinates.count == 1)
        #expect(asked.latitude.isApproximatelyEqual(to: 47.63, absoluteTolerance: 1e-7))
        #expect(asked.longitude.isApproximatelyEqual(to: 19.05, absoluteTolerance: 1e-7))
    }

    /// It does not name the next walk either, which asks for itself.
    @Test("an answer that lands after its walk was discarded names nothing")
    func aLateAnswerNamesNothing() async throws {
        let places = StubRecordingPlaceNaming(city: "Budapest")
        places.gate.close()
        let recorder = makeRecorder(placeNames: places)
        await recorder.start()
        source.deliver(fix(latitude: 47.63))
        await settleDelegateHop(until: "the town to be asked about") {
            places.askedCoordinates.count == 1
        }
        await recorder.discard()

        places.gate.open()
        await settleDelegateHop(until: "the late answer to land") {
            places.answerCount == 1
        }
        #expect(await recorder.suggestedTitle() == nil)

        places.city = "Szentendre"
        await recorder.start()
        source.deliver(fix(latitude: 47.67))
        await settleStartPlace(of: recorder)

        let startedAt = try #require(recorder.sessionStartedAt)
        #expect(await recorder.suggestedTitle() == name("Szentendre", on: startedAt))
        #expect(places.askedCoordinates.count == 2)
    }

    @Test("a recovered walk asks again about the point it started at")
    func aRecoveredWalkAsksAboutItsStart() async throws {
        try await leaveJournal(fixes: [(47.5, 19.05), (47.501, 19.05)], every: 60)

        let places = StubRecordingPlaceNaming(city: "Budapest")
        let recorder = makeRecorder(placeNames: places)
        await recorder.recoverOpenSession()
        await settleStartPlace(of: recorder)

        let asked = try #require(places.askedCoordinates.first)
        #expect(asked.latitude.isApproximatelyEqual(to: 47.5, absoluteTolerance: 1e-7))
        #expect(asked.longitude.isApproximatelyEqual(to: 19.05, absoluteTolerance: 1e-7))

        clock.advance(by: 60)
        source.deliver(fix(latitude: 47.502, longitude: 19.05))
        let hike = try await recorder.stop()

        #expect(places.askedCoordinates.count == 1, "the fix after a recovered start is not another start")
        #expect(hike.title == name("Budapest", on: hike.date))
    }

    @Test("a stop alert left as it opened saves the name it showed, though the town answers while it is up")
    func anUntouchedStopAlertSavesTheNameItShowed() async throws {
        let places = StubRecordingPlaceNaming(city: "Budapest")
        places.gate.close()
        let recorder = makeRecorder(placeNames: places)
        await recorder.start()
        source.deliver(fix(latitude: 47.63))
        clock.advance(by: 60)
        source.deliver(fix(latitude: 47.631))
        await settleDelegateHop(until: "the town to be asked about") {
            places.askedCoordinates.count == 1
        }
        // With no trail and no town yet, the alert shows the draft's own name.
        #expect(await recorder.suggestedTitle() == nil)
        let shown = try #require(recorder.currentHike?.title)

        places.gate.open()
        await settleStartPlace(of: recorder)
        // The field as the alert hands it over: see ``RecordingStopName``.
        let hike = try await recorder.stop(
            customName: RecordingStopName.typed(shown, over: shown),
            offeredTitle: shown
        )

        #expect(hike.title == shown)
        #expect(hike.customName == nil, "nobody typed this name")
    }
}
