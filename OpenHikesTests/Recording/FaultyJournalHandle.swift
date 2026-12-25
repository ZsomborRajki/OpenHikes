//
//  FaultyJournalHandle.swift
//  OpenHikesTests
//
//  A journal's open file that fails when a test says so, for the suites of the
//  journal and of the recorder that writes to it.
//

import Foundation
@testable import OpenHikes
import Synchronization

/// The failures the next calls on a ``FaultyJournalHandle`` make. Each is used
/// up as it fires, except ``refuseWrites(_:)``.
nonisolated final class JournalFaults: Sendable {
    private struct Pending {
        var shortWrite: Int?
        var synchronize = false
        var truncations = 0
        var opens = 0
        var refusal: CocoaError.Code?
        var refusedByteCounts: [Int] = []
    }

    private let pending = Mutex(Pending())

    /// How much each refused write was asked to write.
    var refusedByteCounts: [Int] { pending.withLock { $0.refusedByteCounts } }

    /// What a journal opens its file with.
    func open(_ url: URL) throws -> any TrackJournalHandle {
        if takeOpen() { throw CocoaError(.fileReadUnknown) }
        return try FaultyJournalHandle(url: url, faults: self)
    }

    func failOpens(_ count: Int) {
        pending.withLock { $0.opens = count }
    }

    /// Fails every write with `code` from now on, or none with `nil`.
    func refuseWrites(_ code: CocoaError.Code? = .fileWriteOutOfSpace) {
        pending.withLock { $0.refusal = code }
    }

    func shortenNextWrite(keeping byteCount: Int) {
        pending.withLock { $0.shortWrite = byteCount }
    }

    func failNextSynchronize() {
        pending.withLock { $0.synchronize = true }
    }

    func failTruncations(_ count: Int) {
        pending.withLock { $0.truncations = count }
    }

    private func takeOpen() -> Bool {
        pending.withLock { state in
            guard state.opens > 0 else { return false }
            state.opens -= 1
            return true
        }
    }

    func refusal(of byteCount: Int) -> CocoaError.Code? {
        pending.withLock { state in
            if state.refusal != nil { state.refusedByteCounts.append(byteCount) }
            return state.refusal
        }
    }

    func takeShortWrite() -> Int? {
        pending.withLock { state in
            defer { state.shortWrite = nil }
            return state.shortWrite
        }
    }

    func takeSynchronize() -> Bool {
        pending.withLock { state in
            defer { state.synchronize = false }
            return state.synchronize
        }
    }

    func takeTruncation() -> Bool {
        pending.withLock { state in
            guard state.truncations > 0 else { return false }
            state.truncations -= 1
            return true
        }
    }
}

/// A real file handle that fails the way a full disk does: a write that puts
/// part of its bytes in the file before it throws, and a `synchronize()` that
/// throws after all of them went out.
nonisolated private final class FaultyJournalHandle: TrackJournalHandle {
    private let file: FileHandle
    private let faults: JournalFaults

    init(url: URL, faults: JournalFaults) throws {
        file = try FileHandle(forWritingTo: url)
        self.faults = faults
    }

    func seekToEnd() throws -> UInt64 {
        try file.seekToEnd()
    }

    func write(contentsOf data: Data) throws {
        if let code = faults.refusal(of: data.count) { throw CocoaError(code) }
        guard let kept = faults.takeShortWrite() else {
            try file.write(contentsOf: data)
            return
        }
        try file.write(contentsOf: data.prefix(kept))
        throw CocoaError(.fileWriteOutOfSpace)
    }

    func synchronize() throws {
        try file.synchronize()
        if faults.takeSynchronize() { throw CocoaError(.fileWriteUnknown) }
    }

    func truncate(atOffset offset: UInt64) throws {
        if faults.takeTruncation() { throw CocoaError(.fileWriteUnknown) }
        try file.truncate(atOffset: offset)
    }

    func close() throws {
        try file.close()
    }
}
