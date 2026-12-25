//
//  CommunityShareStateTests.swift
//  OpenHikesTests
//
//  What a tap on the community button does, over every combination of the four
//  values a hike decides it from, with the glyph drawn beside it: a button
//  must not say one thing and do another. And which taps wait for the hike's
//  line.
//

import Foundation
@testable import OpenHikes
import Testing

@MainActor
@Suite("Community share state")
struct CommunityShareStateTests {
    /// The four values, before anything is decided from them.
    struct Inputs: Equatable {
        var unfinished: CommunityUploadKind?
        var publication: CommunityUploadState
        var eligibility: CommunityPublishingEligibility
        var contribution: CommunityUploadState

        var state: CommunityShareState {
            CommunityShareState(
                publication: publication,
                eligibility: eligibility,
                contribution: contribution,
                unfinished: unfinished
            )
        }
    }

    /// One answer, and every combination that has to get it.
    struct Row: CustomTestStringConvertible {
        let testDescription: String
        var unfinished: CommunityUploadKind?
        var publications = CommunityShareStateTests.everyState
        var eligibilities = CommunityShareStateTests.everyEligibility
        var contributions = CommunityShareStateTests.everyState
        let tap: CommunityShareTap
        let symbol: String
        let needsLine: Bool

        var inputs: [Inputs] {
            CommunityShareStateTests.combinations(
                unfinished: [unfinished],
                publications: publications,
                eligibilities: eligibilities,
                contributions: contributions
            )
        }
    }

    private static let target = CommunityPhotoTarget(
        listingID: "listing-1",
        title: "Königssee",
        authorName: "Anna"
    )

    private static let everyState: [CommunityUploadState] = [.notShared, .awaitingReview, .published]

    private static let photographsOnly: [CommunityPublishingEligibility] = [
        .photographsOnly(target, because: .savedFromOpenStreetMap),
        .photographsOnly(target, because: .savedFromTheCommunity(author: "Anna")),
        .photographsOnly(target, because: .retreads(title: "Königssee")),
    ]

    private static let nowhereToGo: [CommunityPublishingEligibility] = [
        .refused(.tooShort(meters: 420)),
        .refused(.retreads(title: "Königssee")),
        .refused(.savedFromOpenStreetMap),
        .refused(.savedFromTheCommunity(author: nil)),
    ]

    private static let everyEligibility = [.eligible] + photographsOnly + nowhereToGo

    private static let rows: [Row] = [
        Row(
            testDescription: "never sent, and may go",
            publications: [.notShared],
            eligibilities: [.eligible],
            tap: .shareForm,
            symbol: "person.2",
            needsLine: true
        ),
        Row(
            testDescription: "never sent, and refused",
            publications: [.notShared],
            eligibilities: nowhereToGo,
            tap: .shareForm,
            symbol: "person.2.slash",
            needsLine: true
        ),
        Row(
            testDescription: "only the photographs can go",
            publications: [.notShared],
            eligibilities: photographsOnly,
            contributions: [.notShared],
            tap: .photoForm(target),
            symbol: "photo.badge.plus",
            needsLine: false
        ),
        Row(
            testDescription: "the photographs are waiting",
            publications: [.notShared],
            eligibilities: photographsOnly,
            contributions: [.awaitingReview],
            tap: .waitingPhotosMenu,
            symbol: "hourglass",
            needsLine: false
        ),
        Row(
            testDescription: "the photographs are live",
            publications: [.notShared],
            eligibilities: photographsOnly,
            contributions: [.published],
            tap: .photographsMenu(target),
            symbol: "photo.badge.checkmark",
            needsLine: false
        ),
        Row(
            testDescription: "the hike is waiting",
            publications: [.awaitingReview],
            tap: .waitingMenu,
            symbol: "hourglass",
            needsLine: false
        ),
        Row(
            testDescription: "the hike is live",
            publications: [.published],
            contributions: [.notShared],
            tap: .publishedMenu(.notShared),
            symbol: "person.2.fill",
            needsLine: false
        ),
        Row(
            testDescription: "the hike is live, its photographs waiting",
            publications: [.published],
            contributions: [.awaitingReview],
            tap: .publishedMenu(.awaitingReview),
            symbol: "person.2.fill",
            needsLine: false
        ),
        Row(
            testDescription: "the hike and its photographs are live",
            publications: [.published],
            contributions: [.published],
            tap: .publishedMenu(.published),
            symbol: "person.2.fill",
            needsLine: false
        ),
        Row(
            testDescription: "the hike's upload is unfinished",
            unfinished: .route,
            tap: .finishMenu,
            symbol: "exclamationmark.icloud",
            needsLine: false
        ),
        Row(
            testDescription: "the photographs' upload is unfinished, going to a saved trail",
            unfinished: .photos,
            eligibilities: photographsOnly,
            tap: .finishPhotosMenu(target),
            symbol: "exclamationmark.icloud",
            needsLine: false
        ),
        Row(
            testDescription: "the photographs' upload is unfinished, going where only the hike's listing can say",
            unfinished: .photos,
            eligibilities: [.eligible] + nowhereToGo,
            tap: .finishPhotosMenu(nil),
            symbol: "exclamationmark.icloud",
            needsLine: false
        ),
    ]

    private static func combinations(
        unfinished: [CommunityUploadKind?],
        publications: [CommunityUploadState],
        eligibilities: [CommunityPublishingEligibility],
        contributions: [CommunityUploadState]
    ) -> [Inputs] {
        unfinished.flatMap { kind in
            publications.flatMap { publication in
                eligibilities.flatMap { eligibility in
                    contributions.map { contribution in
                        Inputs(
                            unfinished: kind,
                            publication: publication,
                            eligibility: eligibility,
                            contribution: contribution
                        )
                    }
                }
            }
        }
    }

    @Test("a tap does what the button says", arguments: await rows)
    func tapMatchesTheButton(row: Row) {
        for inputs in row.inputs {
            #expect(inputs.state.tap == row.tap, "\(inputs)")
            #expect(CommunityShareButtonAppearance(inputs.state).symbol == row.symbol, "\(inputs)")
        }
    }

    /// - Parameter points: How many the line has, or `nil` before it is read.
    @Test("a tap is held back only for a line it sends", arguments: [nil, 0, 1, 2])
    func onlyTheShareFormWaitsForTheLine(points: Int?) throws {
        let line = ShownLine()
        if let points {
            let hike = Fixture.hike(in: try Fixture.modelContext())
            let selection = ShownLineTests.selection()
            let read = line.show(hike, selection: selection.lines, followedBy: selection.watch)
            let route = Array(Fixture.ridgeRoute.prefix(points))
            line.land(SelectedLine.Line(route: route, distanceMeters: 0), from: read)
        }
        try #require(line.current?.route.count == points)

        for row in Self.rows {
            let isHeldBack = row.needsLine && (points ?? 0) < 2
            for inputs in row.inputs {
                #expect(inputs.state.tap.isFormDisabled(by: line) == isHeldBack, "\(inputs)")
            }
        }
    }

    @Test("every combination is in the table, once")
    func tableIsComplete() {
        let listed = Self.rows.flatMap(\.inputs)
        let all = Self.combinations(
            unfinished: [nil, .route, .photos],
            publications: Self.everyState,
            eligibilities: Self.everyEligibility,
            contributions: Self.everyState
        )
        #expect(listed.count == all.count)
        for inputs in all {
            #expect(listed.count { $0 == inputs } == 1, "\(inputs)")
        }
    }
}
