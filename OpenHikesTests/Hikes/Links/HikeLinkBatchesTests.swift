//
//  HikeLinkBatchesTests.swift
//  OpenHikesTests
//

@testable import OpenHikes
import Testing

@Suite("Stopping links in batches")
struct HikeLinkBatchesTests {
    private static let ids = (0..<401).map { "link\($0)" }

    @Test("the ids go in batches of the largest size, every one of them")
    func batches() async {
        var sizes: [Int] = []
        let result = await HikeLinkBatches.withdraw(Self.ids) { batch in
            sizes.append(batch.count)
            return HikeLinkWithdrawal(gone: Set(batch))
        }
        #expect(sizes == [200, 200, 1])
        #expect(result == HikeLinkWithdrawal(gone: Set(Self.ids)))
    }

    @Test("a failure stops the remaining batches and keeps even a partial deletion")
    func stopsAtAFailure() async {
        var calls = 0
        let result = await HikeLinkBatches.withdraw(Self.ids) { batch in
            calls += 1
            if calls == 2 {
                return HikeLinkWithdrawal(gone: Set(batch.prefix(1)), failure: .unreachable)
            }
            return HikeLinkWithdrawal(gone: Set(batch))
        }
        #expect(calls == 2)
        #expect(result.gone == Set(Self.ids.prefix(201)))
        #expect(result.failure == .unreachable)
    }
}
