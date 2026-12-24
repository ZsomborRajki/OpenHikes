//
//  SeededCommunityTransportTests.swift
//  OpenHikesTests
//
//  The stand-in database the community UI suite is built on. It lives in the
//  app, behind `#if DEBUG`, because that suite drives the app from outside the
//  process. A broken seed would otherwise be read as a broken screen: a queue
//  that answers `notPermitted` for the wrong scenario looks like a missing
//  review section.
//
//  What is held is what each scenario *means*. Titles and distances only where
//  its argument depends on them.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import RealModule
import Testing

/// Not `Fixture`, which this bundle already has.
private typealias Seed = SeededCommunityFixture

@Suite("Seeded community transport")
struct SeededCommunityTransportTests {
    // MARK: Which launches get one

    /// A launch that names no scenario gets `nil`, so the real database stays
    /// untouched.
    @Test("only a named scenario produces a transport")
    func scenariosAreOptIn() {
        #expect(SeededCommunityTransport.Scenario(argument: nil) == nil)
        #expect(SeededCommunityTransport.Scenario(argument: "") == nil)
        #expect(SeededCommunityTransport.Scenario(argument: "Seeded") == nil)
        #expect(SeededCommunityTransport.Scenario(argument: "seeded") == .seeded)

        for scenario in SeededCommunityTransport.Scenario.allCases {
            #expect(SeededCommunityTransport.Scenario(argument: scenario.rawValue) == scenario)
        }
    }

    /// Exact sets, because a scenario that stopped serving rows would leave the
    /// suites that name it green against an empty list.
    @Test("eight scenarios serve rows, two serve a queue and five serve curated trails")
    func scenarioCapabilities() {
        let serving = SeededCommunityTransport.Scenario.allCases.filter(\.servesListings)
        #expect(
            Set(serving) == [
                .seeded, .published, .declined, .reviewing, .reviewingCutShort, .curated, .showcase, .commons,
            ]
        )

        let queueing = SeededCommunityTransport.Scenario.allCases.filter(\.servesQueue)
        #expect(Set(queueing) == [.reviewing, .reviewingCutShort])

        // A launch that names none of these gets no curated source, so no suite
        // reaches Overpass by default.
        let curating = SeededCommunityTransport.Scenario.allCases.filter(\.servesCuratedTrails)
        #expect(Set(curating) == [.curated, .curatedAlone, .curatedThenUnreachable, .showcase, .commons])
    }

    @Test("the curated routes can be served with nothing published beside them")
    func curatedAloneServesOnlyRoutes() async throws {
        let published = try await Seed.nearby(.curatedAlone)
        #expect(published.isEmpty)
        #expect(!SeededCuratedTrailSource().served.isEmpty)
    }

    /// One answer and then none, so that the failure lands over rows.
    @Test("the routes answer one search, and the next finds no signal")
    func curatedThenUnreachableFailsTheSecondSearch() async throws {
        let transport = MergedCommunityTransport(
            published: Seed.transport(.curatedThenUnreachable),
            curated: SeededCuratedTrailSource(answersOnce: true)
        )
        let area = CommunitySearchArea(coordinate: Seed.anywhere, radiusMeters: 10_000)

        let first = try await transport.listings(near: area, limit: 25, excluding: [], scope: .withCuratedTrails)
        #expect(first.listings.count(where: { $0.isCurated }) == 2)
        #expect(first.listings.count == 2)

        await #expect(throws: CommunityFailure.unreachable) {
            _ = try await transport.listings(near: area, limit: 25, excluding: [], scope: .withCuratedTrails)
        }
    }

    /// The App Store frame's list.
    @Test("the showcase serves its own two walks, along lines mapped on the ground")
    func showcaseServesMappedWalks() async throws {
        let listings = try await Seed.nearby(.showcase)
        #expect(
            Set(listings.map(\.title)) == [
                SeededCommunityTransport.showcaseKuehrointTitle,
                SeededCommunityTransport.showcaseMalerwinkelTitle,
            ]
        )
        for listing in listings {
            let route = SeededCommunityTransport.showcaseRoute(of: listing)
            // A bundled file, where the generator makes two dozen points.
            #expect(route.count > 50, "\(listing.title) follows a mapped path")
            let start = try #require(route.first)
            #expect(start.latitude.isApproximatelyEqual(to: listing.latitude, absoluteTolerance: 1e-6))
            #expect(listing.distanceMeters > 2000)
        }
    }

    @Test("the walk to the alm comes back to the landing")
    func kuehrointWalkIsAnOutAndBack() async throws {
        let listings = try await Seed.nearby(.showcase)
        let walk = try #require(listings.first { $0.title == SeededCommunityTransport.showcaseKuehrointTitle })
        let route = SeededCommunityTransport.showcaseRoute(of: walk)
        let start = try #require(route.first)
        let end = try #require(route.last)
        #expect(start.latitude.isApproximatelyEqual(to: end.latitude, absoluteTolerance: 1e-6))
        #expect(start.longitude.isApproximatelyEqual(to: end.longitude, absoluteTolerance: 1e-6))
        #expect(walk.distanceMeters.isApproximatelyEqual(to: 10_000, absoluteTolerance: 200))
    }

    @Test("the showcase's waymarked routes are OpenStreetMap's own, with their tags")
    func showcaseTrailsAreRealRelations() {
        let trails = SeededCuratedTrailSource(showcase: true).served
        #expect(
            Set(trails.map(\.relationID)) == [
                SeededCuratedTrailSource.gotzenalmRelationID,
                SeededCuratedTrailSource.watzmannhausRelationID,
            ]
        )
        for trail in trails {
            #expect(trail.route.count > 50)
            #expect(trail.tags["osmc:symbol"]?.hasPrefix("red:red:white_bar") == true)
        }
        // Every other scenario keeps the pair whose ids no real relation has.
        #expect(SeededCuratedTrailSource().served.map(\.relationID).allSatisfy { $0 > 4_000_000 })
    }

    // MARK: Browsing

    @Test("a seeded database answers with all three hikes")
    func seededListingsAreServed() async throws {
        let listings = try await Seed.nearby(.seeded)
        #expect(listings.count == 3)
        #expect(
            Set(listings.map(\.title)) == [
                SeededCommunityTransport.ridgeTitle,
                SeededCommunityTransport.lakeTitle,
                SeededCommunityTransport.scrambleTitle,
            ]
        )
    }

    /// Two rows go and one stays, so an emptied list cannot pass for an applied
    /// block.
    @Test("two of the three hikes share an author, and one does not")
    func blockingLeavesExactlyOneRow() async throws {
        let remaining = try await Seed.nearby(
            .seeded,
            excluding: [SeededCommunityTransport.blockableAuthorID]
        )
        #expect(remaining.count == 1)
        #expect(remaining.first?.title == SeededCommunityTransport.lakeTitle)
        #expect(remaining.first?.blockableAuthorID == SeededCommunityTransport.otherAuthorID)
    }

    /// A typed search proves something only if the query cannot match the rows
    /// it is supposed to leave out.
    @Test("no two published titles share a word a search could match")
    func titlesAreSearchablyDistinct() async throws {
        let listings = try await Seed.nearby(.seeded)
        let words = listings.map { Set($0.title.lowercased().split(separator: " ")) }
        for (index, first) in words.enumerated() {
            for other in words[(index + 1)...] {
                #expect(first.isDisjoint(with: other))
            }
        }
    }

    @Test("a search matches on title, case-insensitively, and excludes blocks")
    func searchMatchesTitles() async throws {
        let transport = Seed.transport(.seeded)
        let hits = try await transport.listings(
            matching: "lakeside",
            near: nil,
            limit: 50,
            excluding: []
        )
        #expect(hits.map(\.title) == [SeededCommunityTransport.lakeTitle])

        let blocked = try await transport.listings(
            matching: SeededCommunityTransport.ridgeTitle,
            near: nil,
            limit: 50,
            excluding: [SeededCommunityTransport.blockableAuthorID]
        )
        #expect(blocked.isEmpty)

        let nothing = try await transport.listings(
            matching: "no hike is called this",
            near: nil,
            limit: 50,
            excluding: []
        )
        #expect(nothing.isEmpty)
    }

    @Test("the empty scenario answers, with nothing in it")
    func emptyScenarioServesNoRows() async throws {
        #expect(try await Seed.nearby(.empty).isEmpty)
        let searched = try await Seed.transport(.empty)
            .listings(matching: SeededCommunityTransport.ridgeTitle, near: nil, limit: 50, excluding: [])
        #expect(searched.isEmpty)
    }

    /// `unreachable` and not `unavailable`, because the scenario is there to
    /// put *Try Again* under a test.
    @Test("the failing scenario refuses every read the same way")
    func failingScenarioIsUnreachable() async {
        let transport = Seed.transport(.failing)
        await #expect(throws: CommunityFailure.unreachable) {
            _ = try await Seed.nearby(.failing)
        }
        await #expect(throws: CommunityFailure.unreachable) {
            _ = try await transport.listings(matching: "ridge", near: nil, limit: 50, excluding: [])
        }
        await #expect(throws: CommunityFailure.unreachable) {
            _ = try await transport.outlines(for: SeededCommunityTransport.seededListings)
        }
        await #expect(throws: CommunityFailure.unreachable) {
            _ = try await transport.reviewQueue()
        }
    }

    // MARK: Outlines

    /// The map draws only what survives the real encoder and decoder.
    @Test("an outline survives the encoder it is drawn through")
    func outlinesSurviveTheRoundTrip() async throws {
        let listings = try await Seed.nearby(.seeded)
        let outlines = try await Seed.transport(.seeded).outlines(for: listings)

        #expect(outlines.count == listings.count)
        for listing in listings {
            let outline = try #require(outlines[listing.id])
            #expect(outline.count >= 2, "a line needs two points to be drawn")
        }
    }

    @Test("a database with no rows in it has no outlines either")
    func emptyScenarioHasNoOutlines() async throws {
        let outlines = try await Seed.transport(.empty)
            .outlines(for: SeededCommunityTransport.seededListings)
        #expect(outlines.isEmpty)
    }

    // MARK: Opening a hike

    /// The pins and the files describe each other by index, and
    /// `photosOnRecord` decides whether a reviewer may rewrite the set at all.
    @Test("a downloaded hike's photographs are real files its pins agree with")
    func detailIsConsistent() async throws {
        let directory = try Seed.scratch()
        defer { try? FileManager.default.removeItem(at: directory) }

        let listing = try #require(
            SeededCommunityTransport.seededListings
                .first { $0.title == SeededCommunityTransport.ridgeTitle }
        )
        let detail = try await Seed.transport(.seeded)
            .detail(for: listing, downloadingInto: directory)

        #expect(detail.isConsistent)
        #expect(detail.hasEveryPhoto)
        #expect(detail.photoFileURLs.count == SeededCommunityTransport.photographedCount)
        #expect(detail.route.count >= 2)
        #expect(detail.trackDescription?.isEmpty == false)

        for url in detail.photoFileURLs {
            let size = try FileManager.default
                .attributesOfItem(atPath: url.path)[.size] as? Int ?? 0
            #expect(size > 0, "a photograph a real decode has to read")
        }
    }

    /// So that an import that carries no pictures is covered too.
    @Test("a hike published without photographs downloads without any")
    func detailWithoutPhotographs() async throws {
        let directory = try Seed.scratch()
        defer { try? FileManager.default.removeItem(at: directory) }

        let listing = try #require(
            SeededCommunityTransport.seededListings
                .first { $0.title == SeededCommunityTransport.lakeTitle }
        )
        let detail = try await Seed.transport(.seeded)
            .detail(for: listing, downloadingInto: directory)

        #expect(detail.photoFileURLs.isEmpty)
        #expect(detail.photoPins.isEmpty)
        #expect(detail.isConsistent)
    }

    /// The failure a taken-down hike gives, which the preview's error state is
    /// written for.
    @Test("opening a hike from an empty database is a hike that is gone")
    func detailFromEmptyScenarioIsGone() async throws {
        let directory = try Seed.scratch()
        defer { try? FileManager.default.removeItem(at: directory) }

        let listing = try #require(SeededCommunityTransport.seededListings.first)
        await #expect(throws: CommunityFailure.noLongerAvailable) {
            _ = try await Seed.transport(.empty)
                .detail(for: listing, downloadingInto: directory)
        }
    }

    // MARK: Sharing

    @Test("submitting returns an id derived from the hike")
    func submitAnswersWithAnID() async throws {
        let hikeID = UUID()
        let id = try await Seed.transport(.seeded).submit(Seed.draft(hikeID: hikeID))
        #expect(id.contains(hikeID.uuidString))
    }

    @Test("a hike with no route is refused before the database is reached")
    func submittingNothingIsRefused() async {
        await #expect(throws: CommunityFailure.nothingToShare) {
            _ = try await Seed.transport(.seeded).submit(Seed.draft(route: []))
        }
        // The same under the failing scenario: the route is checked before the
        // database is asked.
        await #expect(throws: CommunityFailure.nothingToShare) {
            _ = try await Seed.transport(.failing).submit(Seed.draft(route: []))
        }
    }

    @Test("a broken database cannot be submitted to")
    func submittingToABrokenDatabaseFails() async {
        await #expect(throws: CommunityFailure.notSignedIn) {
            _ = try await Seed.transport(.failing).submit(Seed.draft())
        }
    }
}
