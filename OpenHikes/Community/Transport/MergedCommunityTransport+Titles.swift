//
//  MergedCommunityTransport+Titles.swift
//  OpenHikes
//
//  A name typed in the map's search field, asked of both sources: CloudKit's
//  published hikes by title, and OpenStreetMap's routes by name around the
//  map. Split from `MergedCommunityTransport.swift` for length; the file
//  header there holds for this too, its fourth rule above all: neither half
//  is held for the other.
//

import Foundation
import OpenHikesData

nonisolated extension MergedCommunityTransport {
    @concurrent
    func listings(
        matching query: String,
        near area: CommunitySearchArea?,
        limit: Int,
        excluding: Set<String>
    ) async throws -> [CommunityListing] {
        try await listings(
            matching: query,
            near: area,
            limit: limit,
            excluding: excluding,
            firstHalf: { _ in /* the caller waits for the whole answer */ }
        ).listings
    }

    @concurrent
    func listings(
        matching query: String,
        near area: CommunitySearchArea?,
        limit: Int,
        excluding: Set<String>,
        firstHalf: @Sendable ([CommunityListing]) async -> Void
    ) async throws -> CommunityNearbyAnswer {
        // Both halves at once, with whichever lands first handed up while the
        // other is still out — see the file header's fourth rule, which the
        // search field keeps as *Search this area* does.
        let (publishedAnswer, curatedAnswer) = await bothTitleHalves(
            matching: query,
            near: area,
            limit: limit,
            excluding: excluding,
            firstHalf: firstHalf
        )
        let (rows, failure) = merge(
            published: publishedAnswer,
            curated: curatedAnswer.trails,
            limit: limit
        )
        if let failure { throw failure }
        // No re-sort: the two halves are ordered by different things. The
        // published half is newest first and the curated half best match
        // first, and each stays in its own order behind the other — which is
        // also the order the limit was spent in.
        //
        // No outage to report from the curated half, and none to report
        // *about*: it is the rows the last area search already brought back
        // and the pre-built squares around `area`, so it asks Overpass nothing
        // and cannot be rate-limited. A square it could not read is the one
        // thing it says, as a part, so the same text can be asked again. See
        // ``CuratedTrailSourcing/trails(matching:near:limit:)``.
        return CommunityNearbyAnswer(
            listings: rows,
            curated: curatedAnswer.gap.map(CuratedTrailOutcome.partial) ?? .trails(curatedAnswer.trails.count)
        )
    }
}

// MARK: - Both halves

// `nonisolated` for the reason the extensions next door spell it.
nonisolated private extension MergedCommunityTransport {
    /// Both halves of a typed name, asked side by side, with the first to
    /// land holding rows handed to `firstHalf` while the other is still out:
    /// ``bothHalves(near:limit:excluding:scope:firstHalf:)``'s rule, for the
    /// search field.
    ///
    /// The published rows go up whenever nothing has gone up before them, and
    /// the routes only while CloudKit is still out, since once it has
    /// answered the merge is next. Every route goes up, lineless or not: a
    /// match is a row in the search results, and the map draws none of them
    /// until one is opened.
    func bothTitleHalves(
        matching query: String,
        near area: CommunitySearchArea?,
        limit: Int,
        excluding: Set<String>,
        firstHalf: @Sendable ([CommunityListing]) async -> Void
    ) async -> (published: PublishedAttempt, curated: CuratedListing) {
        await withTaskGroup(of: TitleHalf.self) { group in
            group.addTask {
                .published(
                    await attempt {
                        try await published.listings(matching: query, near: area, limit: limit, excluding: excluding)
                    }
                )
            }
            group.addTask { .curated(await curated.trails(matching: query, near: area, limit: limit)) }
            var publishedAnswer: PublishedAttempt = ([], nil)
            var curatedAnswer = CuratedListing(trails: [])
            var publishedLanded = false
            var handedUp = false
            for await half in group {
                let early: [CommunityListing]
                switch half {
                case .published(let attempt):
                    publishedAnswer = attempt
                    publishedLanded = true
                    early = attempt.rows
                case .curated(let listing):
                    curatedAnswer = listing
                    early = publishedLanded
                        ? []
                        : listing.trails.prefix(max(0, limit)).map { CommunityListing(curated: $0, editedAt: .now) }
                }
                guard !handedUp, !early.isEmpty else { continue }
                handedUp = true
                await firstHalf(early)
            }
            return (publishedAnswer, curatedAnswer)
        }
    }

    /// One half of a typed name, as it lands — see
    /// ``bothTitleHalves(matching:near:limit:excluding:firstHalf:)``. The
    /// curated half cannot fail, only miss a square, so it is the listing.
    nonisolated enum TitleHalf: Sendable {
        case published(PublishedAttempt)
        case curated(CuratedListing)
    }
}
