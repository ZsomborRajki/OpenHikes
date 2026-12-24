//
//  PendingRecordingFixStoreFilesTests.swift
//  OpenHikesSharedTests
//
//  What the store does with each state its files can be in: missing,
//  unreadable, of another format, and another recording's.
//

import Foundation
@testable import OpenHikesShared
import Testing

@Suite("Pending recording fixes, file by file")
struct PendingRecordingFixStoreFilesTests {
    private static let fixesName = "pending-fixes.json"
    private static let samplingName = "widget-sampling.json"
    private static let garbage = Data("not JSON".utf8)
    private static let start = Date(timeIntervalSince1970: 1_750_000_000)
    private static let interval: TimeInterval = 15 * 60

    /// A store in a directory of its own, and that directory.
    private func withStore(_ body: (PendingRecordingFixStore, URL) throws -> Void) throws {
        let root = SharedStoreSandbox.makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        try body(PendingRecordingFixStore(directory: root), root)
    }

    private func recordingURL(in root: URL) -> URL {
        root.appendingPathComponent(SharedStoreSandbox.recordingFileName)
    }

    private func names(in root: URL) throws -> Set<String> {
        try Set(FileManager.default.contentsOfDirectory(atPath: root.path))
    }

    private func claim(_ store: PendingRecordingFixStore, _ session: UUID) throws -> Bool {
        try store.claimSample(sessionID: session, at: Self.start, minimumInterval: Self.interval)
    }

    // MARK: No file

    @Test("with no files every call answers as empty and leaves none behind")
    func missingFiles() throws {
        try withStore { store, root in
            let recording = recordingURL(in: root)

            #expect(try store.load().isEmpty)
            #expect(try !store.append(.sample(), validatingRecordingAt: recording))
            try store.remove(ids: [UUID()])
            try store.clearRecordingState(recordingURL: recording)
            try store.clearRecordingState(recordingURL: recording, sessionID: UUID())

            #expect(try names(in: root) == ["pending-fixes.lock"])
        }
    }

    @Test("emptying the queue and the claims removes their files")
    func emptiedFilesAreRemoved() throws {
        try withStore { store, root in
            let session = UUID()
            let fix = SharedRecordingFix.sample(sessionID: session)
            try store.append(fix)
            #expect(try claim(store, session))
            #expect(try names(in: root) == ["pending-fixes.lock", Self.fixesName, Self.samplingName])

            try store.remove(ids: [fix.id])
            #expect(try names(in: root) == ["pending-fixes.lock", Self.samplingName])

            try store.clearRecordingState(recordingURL: recordingURL(in: root), sessionID: session)
            #expect(try names(in: root) == ["pending-fixes.lock"])
        }
    }

    // MARK: An unreadable file

    @Test("an unreadable queue is reported to every caller and kept as it is")
    func unreadableQueueIsKept() throws {
        try withStore { store, root in
            let session = UUID()
            let queue = root.appendingPathComponent(Self.fixesName)
            let recording = recordingURL(in: root)
            #expect(try claim(store, session))
            try store.saveRecording(SharedStoreSandbox.recordingSnapshot(sessionID: session), to: recording)
            try Self.garbage.write(to: queue)

            #expect(throws: (any Error).self) { try store.load() }
            #expect(throws: (any Error).self) { try store.append(.sample()) }
            #expect(throws: (any Error).self) {
                try store.append(.sample(sessionID: session), validatingRecordingAt: recording)
            }
            #expect(throws: (any Error).self) { try store.remove(ids: [UUID()]) }
            #expect(throws: (any Error).self) {
                try store.clearRecordingState(recordingURL: recording, sessionID: session)
            }

            #expect(try Data(contentsOf: queue) == Self.garbage)
            #expect(try !claim(store, session), "the claim outlives a clear that failed on the queue")
            #expect(!FileManager.default.fileExists(atPath: recording.path), "the snapshot goes first")

            try store.clearRecordingState(recordingURL: recording)
            #expect(try store.load().isEmpty)
        }
    }

    @Test("unreadable claims refuse a sample and are kept until everything is cleared")
    func unreadableClaimsAreKept() throws {
        try withStore { store, root in
            let session = UUID()
            let claims = root.appendingPathComponent(Self.samplingName)
            let recording = recordingURL(in: root)
            try store.append(.sample(sessionID: session))
            try Self.garbage.write(to: claims)

            #expect(throws: (any Error).self) { try claim(store, session) }
            #expect(throws: (any Error).self) {
                try store.clearRecordingState(recordingURL: recording, sessionID: session)
            }

            #expect(try Data(contentsOf: claims) == Self.garbage)
            #expect(try store.load().isEmpty, "the queue is cleared before the claims are read")

            try store.clearRecordingState(recordingURL: recording)
            #expect(try claim(store, session))
        }
    }

    @Test("a fix offered against an unreadable snapshot throws, says which key, and queues nothing")
    func unreadableSnapshotRefusesAFix() throws {
        try withStore { store, root in
            let recording = recordingURL(in: root)
            let session = UUID()
            var object = try SharedStoreSandbox.encodedObject(
                SharedStoreSandbox.recordingSnapshot(sessionID: session)
            )
            object.removeValue(forKey: "sessionID")
            try SharedStoreSandbox.write(object, to: recording)

            let (_, diagnostics) = withSharedStoreDiagnostics {
                #expect(throws: (any Error).self) {
                    try store.append(.sample(sessionID: session), validatingRecordingAt: recording)
                }
            }

            #expect(diagnostics == [
                .decodeFailed(
                    file: SharedStoreSandbox.recordingFileName,
                    detail: "missing key 'sessionID' at root"
                ),
            ])
            #expect(try store.load().isEmpty)
            #expect(FileManager.default.fileExists(atPath: recording.path))
        }
    }

    @Test("clearing every session removes a snapshot without reading it")
    func clearingEverythingReadsNothing() throws {
        try withStore { store, root in
            let recording = recordingURL(in: root)
            for name in [SharedStoreSandbox.recordingFileName, Self.fixesName, Self.samplingName] {
                try Self.garbage.write(to: root.appendingPathComponent(name))
            }

            let (_, diagnostics) = try withSharedStoreDiagnostics {
                try store.clearRecordingState(recordingURL: recording)
            }

            #expect(diagnostics.isEmpty)
            #expect(try names(in: root) == ["pending-fixes.lock"])
        }
    }

    // MARK: A file of another version

    @Test("a snapshot of another version takes no fix, is reported, and goes with the recording")
    func otherVersionSnapshot() throws {
        try withStore { store, root in
            let recording = recordingURL(in: root)
            let session = UUID()
            var object = try SharedStoreSandbox.encodedObject(
                SharedStoreSandbox.recordingSnapshot(sessionID: session)
            )
            object["schemaVersion"] = 2
            try SharedStoreSandbox.write(object, to: recording)
            let refusal = SharedStoreDiagnostic.unsupportedSchemaVersion(
                file: SharedStoreSandbox.recordingFileName,
                found: 2,
                supported: 1
            )

            let (accepted, onAppend) = try withSharedStoreDiagnostics {
                try store.append(.sample(sessionID: session), validatingRecordingAt: recording)
            }
            #expect(!accepted)
            #expect(onAppend == [refusal])
            #expect(FileManager.default.fileExists(atPath: recording.path))

            // Not this session's id: a version this build cannot read names none.
            let (_, onClear) = try withSharedStoreDiagnostics {
                try store.clearRecordingState(recordingURL: recording, sessionID: UUID())
            }
            #expect(onClear == [refusal])
            #expect(!FileManager.default.fileExists(atPath: recording.path))
        }
    }

    // MARK: Another recording's session

    @Test("clearing one recording leaves another's snapshot, fixes and claim")
    func otherSessionSurvives() throws {
        try withStore { store, root in
            let recording = recordingURL(in: root)
            let ended = UUID()
            let live = UUID()
            let liveFix = SharedRecordingFix.sample(sessionID: live)
            try store.saveRecording(SharedStoreSandbox.recordingSnapshot(sessionID: live), to: recording)
            try store.append(.sample(sessionID: ended))
            try store.append(liveFix)
            #expect(try claim(store, ended))
            #expect(try claim(store, live))

            try store.clearRecordingState(recordingURL: recording, sessionID: ended)

            #expect(try store.load() == [liveFix])
            #expect(FileManager.default.fileExists(atPath: recording.path))
            #expect(try !claim(store, live))
            #expect(try claim(store, ended))
        }
    }

    @Test("a fix is queued only for the recording that is capturing, and once")
    func appendIsHeldToTheLiveRecording() throws {
        try withStore { store, root in
            let recording = recordingURL(in: root)
            let session = UUID()
            let fix = SharedRecordingFix.sample(sessionID: session)
            try store.saveRecording(SharedStoreSandbox.recordingSnapshot(sessionID: session), to: recording)

            #expect(try !store.append(.sample(), validatingRecordingAt: recording))
            #expect(try store.append(fix, validatingRecordingAt: recording))
            #expect(try store.append(fix, validatingRecordingAt: recording))
            #expect(try store.load() == [fix])

            try store.saveRecording(
                SharedStoreSandbox.recordingSnapshot(sessionID: session, isCapturingFixes: false),
                to: recording
            )
            #expect(try !store.append(.sample(sessionID: session), validatingRecordingAt: recording))
            #expect(try store.load() == [fix])
        }
    }

    // MARK: What an error says

    @Test("a lock that cannot be opened says why")
    func lockFailureSaysWhy() throws {
        try withStore { store, root in
            try FileManager.default.createDirectory(
                at: root.appendingPathComponent("pending-fixes.lock"),
                withIntermediateDirectories: false
            )
            #expect {
                try store.load()
            } throws: { error in
                error.localizedDescription.contains("Is a directory")
            }
        }
    }

    @Test("an unreadable file's error is the decoder's own")
    func unreadableFileSaysWhy() throws {
        try withStore { store, root in
            try Self.garbage.write(to: root.appendingPathComponent(Self.fixesName))
            let decoding = #expect(throws: DecodingError.self) {
                try JSONDecoder().decode([SharedRecordingFix].self, from: Self.garbage)
            }
            #expect {
                try store.load()
            } throws: { error in
                error.localizedDescription == decoding?.localizedDescription
            }
        }
    }
}
