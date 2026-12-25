//
//  MergedCommunityTransport+Titles.swift
//  OpenHikes
//
//  A name typed in the map's search field, asked of both sources: CloudKit's
//  published hikes by title, and OpenStreetMap's routes by name around the map.
//  The rules in `MergedCommunityTransport.swift`'s header hold here too.
//

import Foundation

nonisolated extension MergedCommunityTransport {
    @concurrent
    func listings(
        matching query: String,
        near area: CommunitySearchArea?,
        limit: Int,
        excluding: Set<String>,
        firstHalf: @Sendable ([CommunityListing]) async -> Void
    ) async throws -> CommunityNearbyAnswer {
        // Every route may go up early, with or without its line: a match is a
        // row in the search results, and the map draws none until one is
        // opened.
        let (publishedAnswer, curatedAnswer) = await race(
            published: {
                await attempt {
                    try await published.listings(
                        matching: query,
                        near: area,
                        limit: limit,
                        excluding: excluding,
                        firstHalf: { _ in /* one source has no first half */ }
                    ).listings
                }
            },
            curated: {
                // This half cannot fail, only miss a square.
                let listing = await curated.trails(matching: query, near: area, limit: limit)
                return CuratedAttempt(trails: listing.trails, outage: nil, gap: listing.gap)
            },
            early: { trails in
                CommunityNearbyAnswer(
                    listings: trails.prefix(max(0, limit)).map { CommunityListing(curated: $0, editedAt: .now) }
                )
            },
            firstHalf: { await firstHalf($0.listings) }
        )
        let (rows, failure) = merge(
            published: publishedAnswer,
            curated: curatedAnswer.trails,
            limit: limit
        )
        if let failure { throw failure }
        // Not sorted again: the published half is newest first and the curated
        // half best match first, which is also the order the limit was spent
        // in.
        //
        // The curated half reads the squares and the rows it already has and
        // asks Overpass nothing, so the one thing it can report is a square it
        // could not read
        // (``CuratedTrailSourcing/trails(matching:near:limit:)``).
        return CommunityNearbyAnswer(
            listings: rows,
            curated: curatedAnswer.gap.map(CuratedTrailOutcome.partial) ?? .trails(curatedAnswer.trails.count)
        )
    }
}
