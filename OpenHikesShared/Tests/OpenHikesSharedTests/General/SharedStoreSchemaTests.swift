//
//  SharedStoreSchemaTests.swift
//  OpenHikesSharedTests
//
//  What a key that another build added, renamed, retyped or dropped does to a
//  file the App Group carries. A snapshot's version covers only a change that
//  raised it; for any other, what `JSONDecoder` tolerates decides. The tests
//  write the JSON that build would have produced and read it back through
//  SharedStore.
//

import Foundation
@testable import OpenHikesShared
import Testing

@Suite("Shared store schema evolution")
struct SharedStoreSchemaTests {
    // MARK: What is safe

    /// What lets a build add a field without raising the version.
    @Test("a key the reader has never heard of is ignored")
    func unknownKeyIsIgnored() throws {
        try withSharedStoreSandbox { root in
            let snapshot = SharedStoreSandbox.trailSnapshot()
            var object = try SharedStoreSandbox.encodedObject(snapshot)
            object["surfaceBreakdown"] = ["gravel": 0.6, "asphalt": 0.4]
            object["difficultyGrade"] = "T2"
            try SharedStoreSandbox.write(object, to: root.appendingPathComponent(SharedStoreSandbox.trailFileName))

            #expect(SharedStore.load() == snapshot)
        }
    }

    /// Why such a field is added as an optional: a file written before it has no
    /// such key.
    @Test("an optional key that is absent decodes as absent")
    func absentOptionalKeyDecodes() throws {
        try withSharedStoreSandbox { root in
            var object = try SharedStoreSandbox.encodedObject(SharedStoreSandbox.trailSnapshot())
            object.removeValue(forKey: "elevationGainMeters")
            object.removeValue(forKey: "elevationHighMeters")
            try SharedStoreSandbox.write(object, to: root.appendingPathComponent(SharedStoreSandbox.trailFileName))

            let loaded = try #require(SharedStore.load())
            #expect(loaded.elevationGainMeters == nil)
            #expect(loaded.elevationHighMeters == nil)
            #expect(loaded.totalDistanceMeters == 8420)
        }
    }

    // MARK: What is not

    @Test("a required key that changed type reads as no trail at all")
    func retypedKeyReadsAsNothing() throws {
        try withSharedStoreSandbox { root in
            var object = try SharedStoreSandbox.encodedObject(SharedStoreSandbox.trailSnapshot())
            object["totalDistanceMeters"] = "8420 m"
            try SharedStoreSandbox.write(object, to: root.appendingPathComponent(SharedStoreSandbox.trailFileName))

            #expect(SharedStore.load() == nil)
        }
    }

    /// A coordinate looks safe to tidy up, being small, and it is in every point
    /// of the line and in the live fix.
    @Test("renaming a key on a nested type takes the whole snapshot with it")
    func renamedNestedKeyReadsAsNothing() throws {
        try withSharedStoreSandbox { root in
            var object = try SharedStoreSandbox.encodedObject(SharedStoreSandbox.trailSnapshot())
            let polyline = try #require(object["polyline"] as? [[String: Any]])
            object["polyline"] = polyline.map { point -> [String: Any] in
                var renamed = point
                renamed["lat"] = renamed.removeValue(forKey: "latitude")
                return renamed
            }
            try SharedStoreSandbox.write(object, to: root.appendingPathComponent(SharedStoreSandbox.trailFileName))

            #expect(SharedStore.load() == nil)
        }
    }

    // MARK: What a rename costs beyond a blank widget

    /// Worse than a blank widget: a fix is checked against the snapshot's
    /// session, so the widget's own fixes stop reaching the app. Appending
    /// throws where `loadRecording()` answers `nil`.
    @Test("a renamed recording key stops the widget's fixes reaching the app")
    func renamedRecordingKeyBreaksFixAppend() throws {
        try withSharedStoreSandbox { root in
            let session = UUID()
            var object = try SharedStoreSandbox.encodedObject(
                SharedStoreSandbox.recordingSnapshot(sessionID: session)
            )
            object["recordingID"] = object.removeValue(forKey: "sessionID")
            try SharedStoreSandbox.write(
                object,
                to: root.appendingPathComponent(SharedStoreSandbox.recordingFileName)
            )

            #expect(SharedStore.loadRecording() == nil)
            #expect(throws: (any Error).self) {
                try SharedStore.appendPendingRecordingFix(.sample(sessionID: session))
            }
        }
    }

    @Test("an undecodable recording snapshot cannot outlive the recording it describes")
    func undecodableRecordingSnapshotIsCleared() throws {
        try withSharedStoreSandbox { root in
            let url = root.appendingPathComponent(SharedStoreSandbox.recordingFileName)
            let session = UUID()
            var object = try SharedStoreSandbox.encodedObject(
                SharedStoreSandbox.recordingSnapshot(sessionID: session)
            )
            object["recordingID"] = object.removeValue(forKey: "sessionID")
            try SharedStoreSandbox.write(object, to: url)

            try SharedStore.clearRecording(sessionID: session)

            #expect(!FileManager.default.fileExists(atPath: url.path))
        }
    }

    @Test("a readable snapshot for another session still survives the clear")
    func otherSessionsSnapshotSurvivesTheClear() throws {
        try withSharedStoreSandbox { root in
            let url = root.appendingPathComponent(SharedStoreSandbox.recordingFileName)
            let snapshot = SharedStoreSandbox.recordingSnapshot()
            try SharedStore.saveRecording(snapshot)

            try SharedStore.clearRecording(sessionID: UUID())

            #expect(FileManager.default.fileExists(atPath: url.path))
            #expect(SharedStore.loadRecording() == snapshot)
        }
    }

    // MARK: The version

    @Test("a payload this build writes announces this build's version")
    func writesTheCurrentVersion() throws {
        try withSharedStoreSandbox { root in
            SharedStore.save(SharedStoreSandbox.trailSnapshot())
            try SharedStore.saveRecording(SharedStoreSandbox.recordingSnapshot())

            let trail = try SharedStoreSandbox.readObject(
                at: root.appendingPathComponent(SharedStoreSandbox.trailFileName)
            )
            let recording = try SharedStoreSandbox.readObject(
                at: root.appendingPathComponent(SharedStoreSandbox.recordingFileName)
            )
            #expect(trail["schemaVersion"] as? Int == SharedTrailSnapshot.currentSchemaVersion)
            #expect(recording["schemaVersion"] as? Int == SharedRecordingSnapshot.currentSchemaVersion)
        }
    }

    @Test("unversioned snapshots are refused", arguments: [false, true])
    func unversionedPayloadIsRefused(recording: Bool) throws {
        try withSharedStoreSandbox { root in
            let file = recording ? SharedStoreSandbox.recordingFileName : SharedStoreSandbox.trailFileName
            var object = try recording
                ? SharedStoreSandbox.encodedObject(SharedStoreSandbox.recordingSnapshot())
                : SharedStoreSandbox.encodedObject(SharedStoreSandbox.trailSnapshot())
            object.removeValue(forKey: "schemaVersion")
            try SharedStoreSandbox.write(object, to: root.appendingPathComponent(file))

            let (refused, diagnostics) = withSharedStoreDiagnostics {
                recording ? SharedStore.loadRecording() == nil : SharedStore.load() == nil
            }
            #expect(refused)
            #expect(diagnostics == [
                .decodeFailed(file: file, detail: "missing key 'schemaVersion' at root"),
            ])
        }
    }

    @Test("a version that is not a number is refused rather than assumed")
    func nonNumericVersionIsRefused() throws {
        try withSharedStoreSandbox { root in
            var object = try SharedStoreSandbox.encodedObject(SharedStoreSandbox.trailSnapshot())
            object["schemaVersion"] = "two"
            try SharedStoreSandbox.write(object, to: root.appendingPathComponent(SharedStoreSandbox.trailFileName))

            let (loaded, diagnostics) = withSharedStoreDiagnostics { SharedStore.load() }
            #expect(loaded == nil)
            #expect(diagnostics.count == 1)
            #expect(diagnostics.first?.summary.contains("schemaVersion") == true)
        }
    }

    @Test("widget fixes require the current recording format", arguments: [0, 2])
    func mismatchedRecordingCannotAcceptFixes(version: Int) throws {
        try withSharedStoreSandbox { root in
            let session = UUID()
            var object = try SharedStoreSandbox.encodedObject(
                SharedStoreSandbox.recordingSnapshot(sessionID: session)
            )
            object["schemaVersion"] = version
            try SharedStoreSandbox.write(
                object,
                to: root.appendingPathComponent(SharedStoreSandbox.recordingFileName)
            )

            #expect(try !SharedStore.appendPendingRecordingFix(.sample(sessionID: session)))
            #expect(try SharedStore.loadPendingRecordingFixes().isEmpty)
        }
    }

    // MARK: What the diagnostic reads like

    @Test("every refusal names the file and the cause in one line")
    func diagnosticsReadAsSentences() {
        #expect(
            SharedStoreDiagnostic
                .decodeFailed(file: "trail-snapshot.json", detail: "missing key 'title' at root")
                .summary == "trail-snapshot.json could not be decoded: missing key 'title' at root"
        )
        #expect(
            SharedStoreDiagnostic
                .unsupportedSchemaVersion(file: "recording-snapshot.json", found: 4, supported: 1)
                .summary == """
                recording-snapshot.json uses unsupported schema v4; this build reads v1
                """
        )
    }
}
