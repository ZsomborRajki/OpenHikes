//
//  HikeRecorderTests+OpenCamera.swift
//  OpenHikesTests
//
//  A recording that ends while the camera is open, from the watch, Siri or
//  Control Center. The camera cannot run in a test, so these make the
//  recording screen's claim, ask for the camera, end the recording, withdraw
//  the claim as the screen does, and hand the frame over the way
//  `attachCapturedPhoto` does.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import RealModule
import SwiftData
import Testing

extension HikeRecorderTests {
    /// The camera opened over a recording of three fixes, ten seconds apart.
    private struct OpenCamera {
        let recorder: HikeRecorder
        let controller: PhotoCaptureController
        let photos = PhotoStoreSandbox()
        let claim: Int
        let hikeID: UUID
        /// The moment of the second fix.
        let shutter: Date

        /// What the recording screen does once the recorder has no hike.
        @MainActor
        func screenLetsGo() {
            #expect(recorder.currentHike == nil)
            controller.detach(token: claim)
        }

        /// *Use Photo*, or `nil` where nothing takes the photograph.
        @MainActor
        func usePhoto(takenAt shutter: Date?) async -> HikePhoto? {
            guard let filing = controller.currentSubject(shutter: shutter) else { return nil }
            return await HikePhotoImport.add(
                captured: CapturedFrame(image: SamplePhoto.image(), capturedAt: shutter),
                to: filing.hike,
                coordinate: await filing.pin(atShutter: shutter),
                mirroredBy: nil,
                placeID: filing.placeID,
                store: photos.store
            )
        }
    }

    private func openCamera(
        fixCount: Int = 3,
        storageIsDurable: Bool = true
    ) async throws -> OpenCamera {
        let recorder = makeRecorder(storageIsDurable: storageIsDurable)
        await recorder.start()
        let firstLatitude = 47.63
        let step = 0.0002
        var moments: [Date] = []
        for index in 0..<fixCount {
            moments.append(clock.now)
            source.deliver(fix(latitude: firstLatitude + Double(index) * step))
            clock.advance(by: 10)
        }
        let hike = try #require(recorder.currentHike)
        let controller = PhotoCaptureController()
        let claim = controller.attach(to: hike) { recorder.photoCoordinate(atShutter: $0) }
        controller.requestCamera()
        return OpenCamera(
            recorder: recorder,
            controller: controller,
            claim: claim,
            hikeID: hike.id,
            shutter: moments.count > 1 ? moments[1] : clock.now
        )
    }

    /// The Stop the watch, Siri and Control Center share.
    private func stopFromElsewhere(_ recorder: HikeRecorder) async throws -> StoppedRecordingReport {
        try await HikeIntentCoordinator(
            recorder: recorder,
            container: container,
            clock: clock.read
        ).stopRecording()
    }

    private func storedHike(_ id: UUID) throws -> Hike? {
        try ModelContext(container).fetch(FetchDescriptor<Hike>(predicate: #Predicate { $0.id == id })).first
    }

    /// On temporary storage too, where the walk is in the list for this launch.
    @Test("a photo used after the recording was stopped elsewhere is on the saved hike", arguments: [true, false])
    func photoLandsOnTheSavedHike(storageIsDurable: Bool) async throws {
        let camera = try await openCamera(storageIsDurable: storageIsDurable)
        guard case .saved = try await stopFromElsewhere(camera.recorder) else {
            Issue.record("the walk was not saved")
            return
        }
        camera.screenLetsGo()
        clock.advance(by: 600)

        let photo = try #require(await camera.usePhoto(takenAt: camera.shutter))

        #expect(photo.capturedAt == camera.shutter)
        let pin = try #require(photo.coordinate)
        #expect(pin.latitude.isApproximatelyEqual(to: 47.6302, absoluteTolerance: 1e-5))
        let stored = try #require(try storedHike(camera.hikeID))
        #expect(!stored.isRecording)
        #expect(stored.photos.map(\.id) == [photo.id])
    }

    /// The Live Activity's Stop asks for the name and then opens the hike,
    /// whose own screen claims the pill with the elevation graph's selection.
    @Test("a walk saved under a new name keeps the photo where it was taken, not where the graph is")
    func photoLandsOnTheRenamedHike() async throws {
        let camera = try await openCamera()
        let hike = try await camera.recorder.stop(customName: "Ridge at Dawn")
        camera.screenLetsGo()
        camera.controller.attach(to: hike) { _ in CLLocationCoordinate2D(latitude: 1, longitude: 1) }

        let photo = try #require(await camera.usePhoto(takenAt: camera.shutter))

        let pin = try #require(photo.coordinate)
        #expect(pin.latitude.isApproximatelyEqual(to: 47.6302, absoluteTolerance: 1e-5))
        let stored = try #require(try storedHike(camera.hikeID))
        #expect(stored.customName == "Ridge at Dawn")
        #expect(stored.photos.map(\.id) == [photo.id])
    }

    /// A hiker standing still gives no new fixes, so the last one is where
    /// they are, however long ago it came.
    @Test("a photo from after the last fix is at the end of the walk", arguments: [1200.0, nil])
    func photoAfterTheLastFixIsAtTheEnd(secondsLater: Double?) async throws {
        let camera = try await openCamera()
        let shutter = secondsLater.map { camera.shutter.addingTimeInterval($0) }
        clock.advance(by: 1200)
        _ = try await stopFromElsewhere(camera.recorder)
        camera.screenLetsGo()

        let photo = try #require(await camera.usePhoto(takenAt: shutter))

        let pin = try #require(photo.coordinate)
        #expect(pin.latitude.isApproximatelyEqual(to: 47.6304, absoluteTolerance: 1e-5))
    }

    /// Nothing says where the hiker has gone since.
    @Test("a photo from long after Stop is on the hike and not on the map")
    func photoLongAfterStopHasNoPin() async throws {
        let camera = try await openCamera()
        _ = try await stopFromElsewhere(camera.recorder)
        camera.screenLetsGo()
        clock.advance(by: 1200)

        let photo = try #require(await camera.usePhoto(takenAt: clock.now))

        #expect(photo.coordinate == nil)
        #expect(try storedHike(camera.hikeID)?.photos.map(\.id) == [photo.id])
    }

    /// The main context goes on holding the row, and a save to it succeeds.
    @Test("a hike saved and then deleted on another device takes no photo")
    func hikeDeletedElsewhereTakesNoPhoto() async throws {
        let camera = try await openCamera()
        _ = try await stopFromElsewhere(camera.recorder)
        camera.screenLetsGo()
        let other = ModelContext(container)
        let id = camera.hikeID
        try other.delete(model: Hike.self, where: #Predicate { $0.id == id })
        try other.save()

        #expect(await camera.usePhoto(takenAt: camera.shutter) == nil)
    }

    @Test("a discarded recording takes no photo")
    func discardedRecordingTakesNoPhoto() async throws {
        let camera = try await openCamera()
        await camera.recorder.discard()
        camera.screenLetsGo()

        #expect(await camera.usePhoto(takenAt: camera.shutter) == nil)
        #expect(try storedHike(camera.hikeID) == nil)
    }

    @Test("a recording that ended empty takes no photo")
    func emptyRecordingTakesNoPhoto() async throws {
        let camera = try await openCamera(fixCount: 1)
        guard case .endedEmpty = try await stopFromElsewhere(camera.recorder) else {
            Issue.record("the recording was not ended empty")
            return
        }
        camera.screenLetsGo()

        #expect(await camera.usePhoto(takenAt: camera.shutter) == nil)
        #expect(try storedHike(camera.hikeID) == nil)
    }

    /// The next recording's screen claims the pill under the camera.
    @Test("a photo goes to the recording it was taken on, not to one begun since")
    func photoGoesToTheRecordingItWasTakenOn() async throws {
        let camera = try await openCamera()
        _ = try await stopFromElsewhere(camera.recorder)
        camera.screenLetsGo()
        clock.advance(by: 60)
        await camera.recorder.start()
        source.deliver(fix(latitude: 47.64))
        let next = try #require(camera.recorder.currentHike)
        camera.controller.attach(to: next) { camera.recorder.photoCoordinate(atShutter: $0) }

        let earlier = try #require(camera.controller.currentSubject(shutter: camera.shutter))
        let later = try #require(camera.controller.currentSubject(shutter: clock.now))

        #expect(earlier.hike.id == camera.hikeID)
        #expect(later.hike.id == next.id)
    }
}
