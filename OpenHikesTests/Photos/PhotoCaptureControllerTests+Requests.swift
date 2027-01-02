//
//  PhotoCaptureControllerTests+Requests.swift
//  OpenHikesTests
//
//  What the camera or the picker files under once the screen that opened it
//  has let the pill go.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

extension PhotoCaptureControllerTests {
    enum Source: CaseIterable {
        case camera, library

        @MainActor
        func request(from controller: PhotoCaptureController) {
            switch self {
            case .camera: controller.requestCamera()
            case .library: controller.requestLibrary()
            }
        }
    }

    @Test("what was opened for a hike files under it once its screen has let go", arguments: Source.allCases)
    func requestOutlivesTheClaim(_ source: Source) throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let controller = PhotoCaptureController()
        let token = controller.attach(to: hike) { _ in CLLocationCoordinate2D(latitude: 47.63, longitude: 12.86) }

        source.request(from: controller)
        controller.detach(token: token)

        #expect(controller.isAvailable == false)
        let filing = try #require(controller.currentSubject())
        #expect(filing.hike.id == hike.id)
        #expect(filing.coordinate?.latitude == 47.63)
    }

    @Test("a hike deleted meanwhile takes nothing")
    func requestDoesNotOutliveItsHike() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let controller = PhotoCaptureController()
        let token = controller.attach(to: hike) { _ in nil }

        controller.requestCamera()
        controller.detach(token: token)
        context.delete(hike)
        try context.save()

        #expect(controller.currentSubject() == nil)
    }

    @Test("nor does it put the photo on the hike of the screen behind")
    func deletedHikesPhotoStaysOffAnother() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let controller = PhotoCaptureController()
        controller.attach(to: Fixture.hike(in: context, title: "Behind")) { _ in nil }
        let token = controller.attach(to: hike, depth: 1) { _ in nil }

        controller.requestCamera()
        controller.detach(token: token)
        context.delete(hike)
        try context.save()

        #expect(controller.currentSubject() == nil)
    }

    /// The saved hike's own screen takes the pill from the place's.
    @Test("a photo of a place stays one of it when another screen of its hike takes the pill")
    func photoStaysWithItsPlace() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let placeID = UUID()
        let controller = PhotoCaptureController()
        let token = controller.attach(to: hike, place: placeID, depth: 1) { _ in nil }

        controller.requestCamera()
        controller.detach(token: token)
        controller.attach(to: hike) { _ in nil }

        #expect(controller.currentSubject()?.placeID == placeID)
    }

    @Test("a photo for a saved hike is not taken by a recording begun meanwhile")
    func savedHikeKeepsItsPhoto() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let recording = Fixture.hike(in: context, title: "Recording")
        recording.isRecording = true
        let controller = PhotoCaptureController()
        let token = controller.attach(to: hike) { _ in nil }

        controller.requestCamera()
        controller.detach(token: token)
        controller.attach(to: recording) { _ in nil }

        let filing = try #require(controller.currentSubject(shutter: recording.date.addingTimeInterval(60)))
        #expect(filing.hike.id == hike.id)
    }

    @Test("a closed camera lets go of the hike", arguments: Source.allCases)
    func closedRequestLetsGo(_ source: Source) throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let controller = PhotoCaptureController()
        let token = controller.attach(to: hike) { _ in nil }

        source.request(from: controller)
        controller.detach(token: token)
        controller.requestEnded()

        #expect(controller.currentSubject() == nil)
    }
}
