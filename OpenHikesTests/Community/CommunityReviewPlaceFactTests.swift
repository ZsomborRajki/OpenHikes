//
//  CommunityReviewPlaceFactTests.swift
//  OpenHikesTests
//
//  A saved hike shows a place's facts, so its review does.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftUI
import Testing

@MainActor
@Suite("Review: what a place says of itself")
struct CommunityReviewPlaceFactTests {
    /// Wide enough for a label beside its value, and as tall as it needs.
    private static let width: CGFloat = 390

    /// The place section of a review whose one place has `value` for `kind`.
    private func picture(_ kind: TrailPlaceFact.Kind, _ value: String?, element: Int64 = 42) throws -> Picture {
        let pending = CommunityPendingSubmission.stub()
        let session = CommunityHikeReviewSession(pending: pending, queue: CommunityReviewQueue(transport: nil))
        let first = try #require(Fixture.ridgeRoute.first)
        let place = TrailPlace(
            latitude: first.latitude,
            longitude: first.longitude,
            name: "Hut",
            osm: TrailPlaceOSM(
                elementType: "node",
                elementID: element,
                facts: value.map { [TrailPlaceFact(kind: kind, value: $0)] } ?? []
            )
        )
        return try Picture(of: VStack {
            CommunityReviewPlaceSection(places: [place], route: Fixture.ridgeRoute, review: session)
        }
        .frame(width: Self.width)
        .fixedSize(horizontal: false, vertical: true))
    }

    /// The last character is the only one that differs, so a value cut short
    /// reads the same.
    @Test("every fact is drawn, to its last character", arguments: TrailPlaceFact.Kind.allCases)
    func everyFact(_ kind: TrailPlaceFact.Kind) throws {
        let value = "https://example.org/" + String(repeating: "path ", count: 40)

        let drawn = try picture(kind, value + "a")

        #expect(try drawn.rgba == picture(kind, value + "a").rgba, "a render is the same twice")
        #expect(try drawn.rgba != picture(kind, value + "b").rgba)
        #expect(try drawn.height > picture(kind, nil).height)
    }

    @Test("the OpenStreetMap element the facts are said to be of is drawn")
    func element() throws {
        #expect(try picture(.website, nil, element: 42).rgba != picture(.website, nil, element: 43).rgba)
    }
}
