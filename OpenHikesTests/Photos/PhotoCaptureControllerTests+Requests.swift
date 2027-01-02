//
//  PhotoCaptureControllerTests+Requests.swift
//  OpenHikesTests
//
//  What the camera or the picker files under once the screen that opened it
//  has let the pill go.
//

import CoreLocation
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
}
