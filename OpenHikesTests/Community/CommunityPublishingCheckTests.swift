//
//  CommunityPublishingCheckTests.swift
//  OpenHikesTests
//
//  The half of the publishing gate that needs the library
//  (`CommunityPublishingEligibilityTests` holds the rules on their own).
//
//  **A retread has two answers**, by whether the earlier hike is published. A
//  submission still in the queue cannot be opened by anybody, so photographs
//  aimed at it would be invisible until it is published, and for good if it is
//  declined.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

@MainActor
@Suite("Community publishing check")
struct CommunityPublishingCheckTests {
    /// Twelve kilometres due north, dense enough that a sample of it is a
    /// sample of a walk.
    static func line(
        eastOffset: Double = 0,
        meters: Double = 12_000
    ) -> [RouteCoordinate] {
        let baseLatitude = 47.6
        let baseLongitude = 12.87
        let metersPerDegreeLatitude = 111_320.0
        let metersPerDegreeLongitude = metersPerDegreeLatitude * cos(baseLatitude * .pi / 180)
        return (0..<300).map { step in
            let along = meters * Double(step) / 299
            return RouteCoordinate(
                latitude: baseLatitude + along / metersPerDegreeLatitude,
                longitude: baseLongitude + eastOffset / metersPerDegreeLongitude
            )
        }
    }

    static func hike(
        in context: ModelContext,
        title: String,
        route: [RouteCoordinate],
        submissionID: String? = nil,
        listingID: String? = nil
    ) -> Hike {
        Fixture.hike(in: context, title: title, route: route) { hike in
            hike.communitySubmissionID = submissionID
            hike.communityListingID = listingID
        }
    }

    /// The check reads the store, so the hikes are saved first.
    private static func eligibility(
        of hike: Hike,
        in context: ModelContext
    ) async throws -> CommunityPublishingEligibility {
        try context.save()
        return try #require(await CommunityPublishingCheck.eligibility(of: hike, in: context))
    }

    private static func alreadyShared(
        in context: ModelContext,
        excluding hike: Hike
    ) async throws -> [CommunityPublishingCheck.SharedHike] {
        try context.save()
        return try await CommunityPublishingCheck.alreadyShared(
            in: context.container,
            excluding: hike.persistentModelID
        )
    }

    @Test("a first walk in an empty library may be published")
    func firstWalk() async throws {
        let context = try Fixture.modelContext()
        let hike = Self.hike(in: context, title: "Ridge", route: Self.line())

        #expect(try await Self.eligibility(of: hike, in: context) == .eligible)
    }

    /// A hike that was already sent is refused where it is sent
    /// (``CommunityFailure/alreadyShared``), and not as a duplicate of itself.
    @Test("a hike does not retrace itself")
    func neverItself() async throws {
        let context = try Fixture.modelContext()
        let hike = Self.hike(in: context, title: "Ridge", route: Self.line(), submissionID: "sub-1")

        #expect(try await Self.eligibility(of: hike, in: context) == .eligible)
    }

    @Test("a second walk along a published trail offers its photographs to it")
    func retreadOfAPublishedHike() async throws {
        let context = try Fixture.modelContext()
        _ = Self.hike(
            in: context,
            title: "Thumsee Ridge Traverse",
            route: Self.line(),
            submissionID: "sub-1",
            listingID: "listing-1"
        )
        // Twenty metres to one side: two honest recordings of one path.
        let again = Self.hike(in: context, title: "Ridge again", route: Self.line(eastOffset: 20))

        let eligibility = try await Self.eligibility(of: again, in: context)
        #expect(eligibility.reason == .retreads(title: "Thumsee Ridge Traverse"))
        // The *earlier* hike's, because that is the trail the pictures are
        // joining.
        #expect(eligibility.photoTarget?.listingID == "listing-1")
        #expect(eligibility.photoTarget?.title == "Thumsee Ridge Traverse")
        // Their own hike, so there is nobody to credit.
        #expect(eligibility.photoTarget?.authorName == nil)
    }

    @Test("a private hike in the library is not something to be a duplicate of")
    func unsharedHikesAreNotCandidates() async throws {
        let context = try Fixture.modelContext()
        _ = Self.hike(in: context, title: "Private ridge", route: Self.line())
        let again = Self.hike(in: context, title: "Ridge again", route: Self.line(eastOffset: 20))

        #expect(try await Self.eligibility(of: again, in: context) == .eligible)
    }

    /// It may be about to become the listing that a second copy would
    /// duplicate.
    @Test("a submission awaiting review counts, and offers nothing to attach to")
    func awaitingReviewCounts() async throws {
        let context = try Fixture.modelContext()
        _ = Self.hike(in: context, title: "Sent yesterday", route: Self.line(), submissionID: "sub-1")
        let again = Self.hike(in: context, title: "Same walk", route: Self.line())

        let eligibility = try await Self.eligibility(of: again, in: context)
        #expect(eligibility == .refused(.retreads(title: "Sent yesterday")))
        #expect(eligibility.photoTarget == nil)
    }

    @Test("a waiting hike that was reset no longer refuses a new recording of its trail")
    func resetHikeStopsCounting() async throws {
        let context = try Fixture.modelContext()
        let sent = Self.hike(in: context, title: "Sent yesterday", route: Self.line(), submissionID: "sub-1")
        let again = Self.hike(in: context, title: "Same walk", route: Self.line())
        #expect(try await !Self.eligibility(of: again, in: context).isEligible)

        #expect(CommunityWaitingCheck.forget(.route, submissionID: "sub-1", of: sent))

        #expect(try await Self.eligibility(of: again, in: context) == .eligible)
    }

    @Test("another walk nearby is not a duplicate")
    func nearbyIsNotDuplicate() async throws {
        let context = try Fixture.modelContext()
        _ = Self.hike(in: context, title: "East ridge", route: Self.line(), submissionID: "sub-1")
        let west = Self.hike(in: context, title: "West ridge", route: Self.line(eastOffset: 600))

        #expect(try await Self.eligibility(of: west, in: context) == .eligible)
    }

    /// Provenance is answered before anything is fetched, so an import costs no
    /// pass over the library.
    @Test("an import is refused without consulting the library")
    func importsShortCircuit() async throws {
        let context = try Fixture.modelContext()
        _ = Self.hike(in: context, title: "Thumsee", route: Self.line(), submissionID: "sub-1")
        let saved = Fixture.hike(in: context, title: "Thumsee", route: Self.line()) { hike in
            hike.importedFromListingID = "listing-1"
            hike.importedAuthorName = "Anna"
        }

        let eligibility = try await Self.eligibility(of: saved, in: context)
        #expect(eligibility.reason == .savedFromTheCommunity(author: "Anna"))
        // The listing it was saved from, and not the hike it also retraces.
        #expect(eligibility.photoTarget?.listingID == "listing-1")
    }

    /// A tripwire. `Fixture.ridgeRoute` is about 1.11 km, a hundred metres
    /// clear of the floor, and every suite that shares a hike uses it. Trimmed,
    /// or under a higher floor, it would turn a dozen publisher tests red with
    /// nothing saying why.
    @Test("the shared route fixture clears the publishing floor")
    func fixtureClearsTheFloor() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)

        #expect(
            hike.distanceMeters >= CommunityPublishingEligibility.minimumDistanceMeters,
            """
            the shared fixture is \(hike.distanceMeters) m against a floor of \
            \(CommunityPublishingEligibility.minimumDistanceMeters) m
            """
        )
    }

    @Test("only hikes with a submission are candidates, and never the hike itself")
    func candidates() async throws {
        let context = try Fixture.modelContext()
        _ = Self.hike(in: context, title: "Sent", route: Self.line(), submissionID: "sub-1")
        _ = Self.hike(in: context, title: "Private", route: Self.line())
        let subject = Self.hike(in: context, title: "Subject", route: Self.line(), submissionID: "sub-2")

        let candidates = try await Self.alreadyShared(in: context, excluding: subject)
        #expect(candidates.map(\.title) == ["Sent"])
        // Waiting for review, so there is no listing yet.
        #expect(candidates.map(\.listingID) == [nil])
    }

    /// Read off the same row as the title, so that the two are never about
    /// different hikes.
    @Test("a published candidate carries the listing a contribution would use")
    func candidatesCarryTheirListing() async throws {
        let context = try Fixture.modelContext()
        _ = Self.hike(
            in: context,
            title: "Sent",
            route: Self.line(),
            submissionID: "sub-1",
            listingID: "listing-1"
        )
        let subject = Self.hike(in: context, title: "Subject", route: Self.line())

        let candidates = try await Self.alreadyShared(in: context, excluding: subject)
        #expect(candidates.map(\.listingID) == ["listing-1"])
    }
}
