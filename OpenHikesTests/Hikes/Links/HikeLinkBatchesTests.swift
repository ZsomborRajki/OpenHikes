//
//  HikeLinkBatchesTests.swift
//  OpenHikesTests
//
//  Stopping a hike's links in batches one CloudKit request takes, so no
//  number of links can make them impossible to stop.
//

import Foundation
@testable import OpenHikes
import Testing

@Suite("Stopping links in batches")
struct HikeLinkBatchesTests {
    private static let ids = (0..<10).map { "link\($0)" }

    @Test("the ids go in batches of the largest size, every one of them")
    func batches() async {
        var sizes: [Int] = []
        let result = await HikeLinkBatches.withdraw(Self.ids, largest: 4) { batch in
            sizes.append(batch.count)
            return HikeLinkWithdrawal(gone: Set(batch))
        }
        #expect(sizes == [4, 4, 2])
        #expect(result == HikeLinkWithdrawal(gone: Set(Self.ids)))
    }

    @Test("a batch the server says is too large is halved until it is taken")
    func halves() async {
        var sizes: [Int] = []
        let result = await HikeLinkBatches.withdraw(Self.ids, largest: 10) { batch throws(HikeLinkBatches.Refusal) in
            sizes.append(batch.count)
            guard batch.count <= 3 else { throw .tooMany }
            return HikeLinkWithdrawal(gone: Set(batch))
        }
        #expect(sizes == [10, 5, 2, 3, 5, 2, 3])
        #expect(result.gone == Set(Self.ids))
        #expect(result.failure == nil)
    }

    @Test("a batch that fails stops the rest, and keeps what the batches before it took away")
    func stopsAtAFailure() async {
        var calls = 0
        let result = await HikeLinkBatches.withdraw(Self.ids, largest: 4) { batch throws(HikeLinkBatches.Refusal) in
            calls += 1
            guard calls < 2 else { throw .failed(.unreachable) }
            return HikeLinkWithdrawal(gone: Set(batch))
        }
        #expect(calls == 2)
        #expect(result.gone == Set(Self.ids.prefix(4)))
        #expect(result.failure == .unreachable)
    }

    @Test("one id the server still refuses as too many is a failure, not a loop")
    func singleTooMany() async {
        let result = await HikeLinkBatches.withdraw(["only"], largest: 4) { _ throws(HikeLinkBatches.Refusal) in
            throw .tooMany
        }
        #expect(result == HikeLinkWithdrawal(gone: [], failure: .unavailable))
    }
}
