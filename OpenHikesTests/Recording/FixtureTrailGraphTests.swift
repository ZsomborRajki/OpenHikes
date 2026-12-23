//
//  FixtureTrailGraphTests.swift
//  OpenHikesTests
//

@testable import OpenHikes
import Testing

@Suite("Fixture trail graph")
struct FixtureTrailGraphTests {
    @Test("a way through a point the graph does not have is an issue, not a hole nobody sees")
    func missingPointIsAnIssue() {
        withKnownIssue {
            let graph = TrailGraph(
                points: [1: (47.6300, 12.8600), 2: (47.6306, 12.8600)],
                ways: [FixtureWay(id: 10, through: [1, 2, 3])]
            )
            #expect(graph.edges.map(\.toNodeID) == [2])
        } matching: { issue in
            issue.comments.contains("way 10 runs through a point the graph does not have")
        }
    }
}
