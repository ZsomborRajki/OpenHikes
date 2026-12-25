//
//  HikePhotoLoaderCancellationTests.swift
//  OpenHikesTests
//
//  What a photo load cancelled mid-decode hands back, which is no picture: the
//  loader's own half of the promise ``showUnlessCancelled(_:show:)`` keeps for
//  the views. ImageIO's decode cannot be cut short, so the store still answers.
//

import Dispatch
@testable import OpenHikes
import OpenHikesData
import Synchronization
import Testing
import UIKit

@Suite("Hike photo loads after cancellation", .timeLimit(.minutes(1)))
struct HikePhotoLoaderCancellationTests {
    /// Reads that wait, once one has begun, until ``open()``: the only way to
    /// be sure a cancellation arrives *during* a decode rather than before it.
    nonisolated final class HeldReads: HikePhotoReading {
        private let entered = Mutex(false)
        private let release = DispatchSemaphore(value: 0)

        /// Whether a read has begun: its decode is under way.
        var isHolding: Bool { entered.withLock { $0 } }

        func open() { release.signal() }

        func thumbnail(for photo: HikePhoto) -> PhotoImage? { read() }
        func displayImage(for photo: HikePhoto) -> PhotoImage? { read() }
        func hasImage(for photo: HikePhoto) -> Bool { true }

        private func read() -> PhotoImage? {
            entered.withLock { $0 = true }
            release.wait()
            return PhotoImage()
        }
    }

    /// The strip's read and the viewer's, which keep the same promise.
    enum Read: String, CaseIterable, Sendable {
        case thumbnail = "the strip's thumbnail"
        case display = "the viewer's picture"

        func load(_ photo: HikePhoto, from reads: HeldReads) async -> PhotoDisplay {
            switch self {
            case .thumbnail: await HikePhotoLoader.thumbnail(for: photo, in: reads)
            case .display: await HikePhotoLoader.display(for: photo, in: reads)
            }
        }
    }

    /// What a cancelled task gets back is ``PhotoDisplay/loading``, the answer
    /// for a load that observed nothing worth showing.
    @Test("a decode cancelled while it ran hands back no picture", arguments: Read.allCases)
    func decodeCancelledInFlightHandsBackNothing(read: Read) async {
        let reads = HeldReads()
        defer { reads.open() }

        let load = Task { await read.load(HikePhoto(), from: reads) }
        await settleDelegateHop(until: "the decode to be under way") { reads.isHolding }
        load.cancel()
        reads.open()
        let answer = await load.value

        if case .loading = answer { return }
        Issue.record("a load cancelled mid-decode handed back \(answer)")
    }
}
