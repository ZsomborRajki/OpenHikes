//
//  SharedPayloadShapeTests.swift
//  OpenHikesSharedTests
//
//  A golden record of what each App Group payload looks like on disk. For a
//  deliberate change see *Schema and migration policy* in `AGENTS.md`.
//
//  - `JSONEncoder` omits a `nil` optional entirely, so a rename of one a
//    fixture leaves unset would slip past. Every optional is set on purpose.
//  - An array is described by its first element, so none in a fixture is empty.
//  - A bare `JSONEncoder` writes a `Date` as a number, so a change of
//    `dateEncodingStrategy` fails here too.
//  - A `Double` becoming an `Int` is not caught: `JSONEncoder` writes
//    `Double(3)` as `3`. The compiler is the gate for that one, in the
//    fixtures.
//
//  ``TrailBasemapSet`` carries no version, because an undecodable manifest is
//  only rendered again. That is a full MapKit render of every variant and
//  appearance, so its shape is held here all the same.
//

import Foundation
@testable import OpenHikesShared
import Testing

@Suite("Shared payload shape")
struct SharedPayloadShapeTests {
    @Test("the trail snapshot's on-disk shape is unchanged")
    func trailSnapshotShapeIsUnchanged() throws {
        try expectShape(
            of: PayloadShapeFixture.trailSnapshot,
            named: "SharedTrailSnapshot",
            versionedBy: "SharedTrailSnapshot.currentSchemaVersion",
            matches: [
                "elevationGainMeters: number",
                "elevationHighMeters: number",
                "elevationLossMeters: number",
                "elevationLowMeters: number",
                "elevationProfileMeters[]: number",
                "elevationProfilePauseIndices[]: number",
                "hikeID: string",
                "liveFix.coordinate.latitude: number",
                "liveFix.coordinate.longitude: number",
                "liveFix.distanceAlongRouteMeters: number",
                "liveFix.elevationMeters: number",
                "liveFix.offRouteMeters: number",
                "liveFix.timestamp: number",
                "pauseIndices[]: number",
                "polyline[].latitude: number",
                "polyline[].longitude: number",
                "schemaVersion: number",
                "tintHex: string",
                "title: string",
                "totalDistanceMeters: number",
                "updatedAt: number",
                "walk.activeSeconds: number",
                "walk.ascentLeftMeters: number",
                "walk.coveredFraction: number",
                "walk.furthestDistanceMeters: number",
                "walk.metersLeft: number",
                "walk.secondsLeft: number",
                "walk.startedAt: number",
                "walk.state: string",
            ]
        )
    }

    @Test("the recording snapshot's on-disk shape is unchanged")
    func recordingSnapshotShapeIsUnchanged() throws {
        try expectShape(
            of: PayloadShapeFixture.recordingSnapshot,
            named: "SharedRecordingSnapshot",
            versionedBy: "SharedRecordingSnapshot.currentSchemaVersion",
            matches: [
                "averageSpeedMetersPerSecond: number",
                "distanceMeters: number",
                "elapsedSeconds: number",
                "elevationGainMeters: number",
                "isCapturingFixes: bool",
                "pauseIndices[]: number",
                "pointCount: number",
                "polyline[].latitude: number",
                "polyline[].longitude: number",
                "schemaVersion: number",
                "sessionID: string",
                "startedAt: number",
                "updatedAt: number",
            ]
        )
    }

    /// It carries no version, as an element of the bare array the widget
    /// appends to, so this is the only guard it has.
    @Test("the pending recording fix's on-disk shape is unchanged")
    func recordingFixShapeIsUnchanged() throws {
        try expectShape(
            of: PayloadShapeFixture.recordingFix,
            named: "SharedRecordingFix",
            versionedBy: nil,
            matches: [
                "course: number",
                "elevation: number",
                "horizontalAccuracy: number",
                "id: string",
                "latitude: number",
                "longitude: number",
                "sessionID: string",
                "speed: number",
                "timestamp: number",
            ]
        )
    }

    @Test("the basemap manifest's on-disk shape is unchanged")
    func basemapSetShapeIsUnchanged() throws {
        try expectShape(
            of: PayloadShapeFixture.basemapSet,
            named: "TrailBasemapSet",
            versionedBy: nil,
            matches: [
                "coverage.height: number",
                "coverage.originX: number",
                "coverage.originY: number",
                "coverage.width: number",
                "generatedAt: number",
                "hikeID: string",
                "images[].appearance: string",
                "images[].fileName: string",
                "images[].pixelHeight: number",
                "images[].pixelWidth: number",
                "images[].variant: string",
                "images[].visibleRect.height: number",
                "images[].visibleRect.originX: number",
                "images[].visibleRect.originY: number",
                "images[].visibleRect.width: number",
            ]
        )
    }

    /// A property left unset in the fixture would be absent from both the shape
    /// and the expectation, and the two would agree about a key that is never
    /// checked.
    @Test(
        "every stored property reaches the encoded shape",
        arguments: PayloadShapeFixture.everyPayload
    )
    func everyStoredPropertyIsInTheShape(payload: PayloadShapeFixture.Named) throws {
        let keys = try PayloadShape.topLevelKeys(of: payload.value)
        let declared = Mirror(reflecting: payload.value).children.compactMap(\.label)
        let missing = declared.filter { !keys.contains($0) }.sorted()

        #expect(
            missing.isEmpty,
            Comment(rawValue: """
            \(payload.name) has stored properties that never reach its encoded shape: \
            \(missing.joined(separator: ", ")).

            Either the fixture in PayloadShapeFixture leaves them nil — JSONEncoder \
            omits a nil optional entirely, so the shape test above cannot see them and \
            a rename would slip past it — or the type has grown custom CodingKeys, \
            which on a cross-process payload is itself worth a second look.

            Populate them in the fixture and add them to the expected shape.
            """)
        )
    }
}
