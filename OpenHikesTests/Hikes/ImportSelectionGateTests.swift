//
//  ImportSelectionGateTests.swift
//  OpenHikesTests
//
//  "Import selection gate", split out of SheetRouteTests.swift so that a file
//  declares one @Suite.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

@Suite("Import selection gate")
struct ImportSelectionGateTests {
    @Test("an unchanged import may select its persisted hike")
    func currentImportMaySelect() {
        let gate = ImportSelectionGate()
        let token = gate.token(selectedHikeID: nil, path: [])

        #expect(
            gate.permits(
                token: token,
                selectedHikeID: nil,
                path: [],
                currentRecordingHikeID: nil,
                recordingPresented: false
            )
        )
    }

    @Test("a newer selection or navigation action invalidates the import")
    func newerActionWins() {
        var gate = ImportSelectionGate()
        let staleToken = gate.token(selectedHikeID: nil, path: [])

        gate.invalidate()

        #expect(
            !gate.permits(
                token: staleToken,
                selectedHikeID: nil,
                path: [],
                currentRecordingHikeID: nil,
                recordingPresented: false
            )
        )
    }

    @Test("recording ownership prevents an import from stealing selection")
    func recordingWins() {
        let gate = ImportSelectionGate()
        let token = gate.token(selectedHikeID: nil, path: [])

        #expect(
            !gate.permits(
                token: token,
                selectedHikeID: nil,
                path: [],
                currentRecordingHikeID: UUID(),
                recordingPresented: false
            )
        )
        #expect(
            !gate.permits(
                token: token,
                selectedHikeID: nil,
                path: [],
                currentRecordingHikeID: nil,
                recordingPresented: true
            )
        )
    }

    @Test("a directly changed selection is rejected before SwiftUI callbacks run")
    func changedContextWinsImmediately() {
        let gate = ImportSelectionGate()
        let token = gate.token(selectedHikeID: nil, path: [])

        #expect(
            !gate.permits(
                token: token,
                selectedHikeID: UUID(),
                path: [],
                currentRecordingHikeID: nil,
                recordingPresented: false
            )
        )
    }

    /// *Places Nearby* is the recording's screen one push further in, so an
    /// import finishing under it is landing on the walk.
    @Test("places nearby is the recording's screen")
    @MainActor
    func placesNearbyIsTheRecording() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)

        #expect(ImportSelectionGate().destination(for: [.recording, .placesNearby(hike)]) == .screen(.recording))
    }

    /// A tile of a Commons group's grid opens a photograph over it, and an
    /// import finishing after that push must not take the map.
    @Test("a Commons group's grid and a photograph opened over it are different screens")
    func commonsGroupIsItsOwnScreen() {
        let pages = (1...2).compactMap { URL(string: "https://commons.wikimedia.org/wiki/File:\($0).jpg") }
        let photos = pages.map { page in
            CommonsPhoto(
                pin: CommunityPhotoPin(capturedAt: .distantPast, coordinate: nil),
                fileURL: URL(filePath: "/tmp/\(page.lastPathComponent)"),
                credit: CommonsPhotoCredit(
                    author: nil,
                    license: HikePhotoLicense(name: "CC0", url: nil, sourceURL: page)
                )
            )
        }
        let gate = ImportSelectionGate()
        let grid: [SheetRoute] = [.commonsPhotos(photos)]
        let token = gate.token(selectedHikeID: nil, path: grid)

        #expect(gate.destination(for: grid) == .screen(.commonsPhotos(photos)))
        #expect(
            !gate.permits(
                token: token,
                selectedHikeID: nil,
                path: grid + [.commonsPhoto(photos[0])],
                currentRecordingHikeID: nil,
                recordingPresented: false
            )
        )
    }

    /// A push from a hike's screen to one about the same hike is no move, so
    /// an import begun on either still lands on that hike.
    @Test("a hike's screens are that hike's to an import")
    @MainActor
    func aHikesScreensAreTheHikes() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let walk = HikeWalk(
            hikeID: hike.id,
            startedAt: .now,
            endedAt: .now,
            activeSeconds: 600,
            coveredIntervals: [0, 500],
            furthestDistanceMeters: 500,
            routeDistanceMeters: 1000,
            endReason: .ended
        )
        context.insert(walk)
        let spot = HikePlaceSpot(CLLocationCoordinate2D(latitude: 47.6, longitude: 12.9))
        let screens: [SheetRoute] = [
            .hike(hike), .newPlace(hike, spot), .place(hike, UUID()), .placesAround(hike), .routeEdit(hike),
            .routeStyle(hike), .walk(walk),
        ]

        for screen in screens {
            #expect(ImportSelectionGate().destination(for: [screen]) == .hike(hike.id), "\(screen)")
        }
    }

    @Test("a screen that is no hike's, opened while a file is read, keeps the map from the import")
    @MainActor
    func anOpenedScreenKeepsTheMap() {
        let gate = ImportSelectionGate()
        let token = gate.token(selectedHikeID: nil, path: [])
        let screens: [SheetRoute] = [
            .communityHike(.stub()), .offlineCountries, .pendingPhotos(.stub()), .pendingSubmission(.stub()),
            .recording, .totals, .trailDraft,
        ]

        for screen in screens {
            #expect(
                !gate.permits(
                    token: token,
                    selectedHikeID: nil,
                    path: [screen],
                    currentRecordingHikeID: nil,
                    recordingPresented: false
                ),
                "\(screen)"
            )
        }
    }
}
