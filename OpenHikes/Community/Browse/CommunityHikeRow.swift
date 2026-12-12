//
//  CommunityHikeRow.swift
//  OpenHikes
//
//  One published hike, in the search results.
//
//  Drawn to ``HikeRow``'s contract rather than merely to look like it: one
//  accessibility element with one label, the identifier on the leaf, and
//  everything decorative hidden. `AccessibilityUITests` and
//  `AccessibilityLabelUITests` enforce that for every composite row in the
//  app, and a new one is not an exception.
//
//  What it says that a local row does not is who walked it and whether it is
//  already in the library — the two things that decide whether the hiker
//  taps it.
//
//  It leads with what a local row leads with: its own line on a tile of its
//  own colour (``TrailLineTile``). It was a symbol in a circle, a signpost
//  for a curated route and a walker for somebody's hike, and the owner asked
//  for the two lists to lead alike. What told the two kinds apart is still
//  said in words, in the subtitle: who walked it, or its shape and waymark.
//

import Foundation
import SwiftUI

struct CommunityHikeRow: View {
    let listing: CommunityListing
    /// True when this hike has already been imported. Drawn rather than
    /// hidden: a hiker who imported a trail last week and meets it again in
    /// a search is better served by "Saved" than by an import that silently
    /// does nothing.
    var isImported: Bool
    /// Where the row's line is read from: the browser that listed it. `nil`
    /// for a row with no line to wait for, a submission in the review queue.
    ///
    /// Held and handed on, never read here: the line is read by
    /// ``CommunityRowMark``, so an outline landing redraws the tile alone.
    var browser: CommunityBrowser?

    var body: some View {
        TrailListRow(
            title: listing.title,
            // The listing's colour, which is what ``HikeRow`` does with its own
            // status capsule: the badge belongs to the row it is in, and a row
            // whose tile and capsule disagree reads as two things.
            badge: isImported ? TrailListRow.Badge(title: String(localized: "Saved"), tint: listing.tint) : nil,
            subtitle: subtitle,
            identifier: "community-hike-row"
        ) {
            CommunityRowMark(listing: listing, browser: browser)
        }
    }

    /// "5.2 km · by Anna · 3 photos", or "5.2 km · Loop · Red waymark 411",
    /// with the parts that have nothing to say left out rather than rendered
    /// empty.
    ///
    /// The author is prefixed in the string rather than given its own line
    /// because the row is one spoken element either way, and "by Anna" is how
    /// a person reads a credit — "Anna" alone next to a distance is a second
    /// place name.
    ///
    /// A curated route's two extra parts are chosen for what a hiker decides
    /// on rather than for what OpenStreetMap happens to carry most of: whether
    /// they end up back at the car, and what to follow on the ground. Both are
    /// short enough to sit inside the one line the row spends, which is why
    /// the rest of what a route knows — its maintainer, its two ends, its
    /// website — waits for the screen that has room for it.
    private var subtitle: String {
        // The distance leads when there is one, and is simply absent when
        // there is not: a curated row whose line Overpass refused still has a
        // name, a shape and a waymark to decide on, and *0 m* beside them
        // would be the one part of the row that is false. See
        // ``CommunityListing/drawnDistanceMeters``.
        var parts: [String] = []
        if let meters = listing.drawnDistanceMeters {
            parts.append(
                Measurement(value: meters, unit: UnitLength.meters)
                    .formatted(.measurement(width: .abbreviated, usage: .road))
            )
        }
        if !listing.authorName.isEmpty {
            parts.append(String(localized: "by \(listing.authorName)"))
        }
        if let facts = listing.curatedFacts {
            if let shape = facts.shape { parts.append(shape.displayName) }
            if let waymark = facts.waymark { parts.append(waymark.displayName) }
        }
        if listing.photoCount > 0 {
            parts.append(
                String(localized: "\(listing.photoCount) photos")
            )
        }
        return parts.joined(separator: " · ")
    }
}

/// What a shared hike's row leads with: its line, as a hike's own row does.
///
/// The leaf that reads the line, so that the row and the list that builds it
/// do not: the outlines land a moment after the rows, in a request of their
/// own (``CommunityBrowser/rowSketch(of:)``).
///
/// Until a row's line has arrived the tile carries a route symbol, and keeps
/// it where no line is coming: a hike found by its name alone, a curated
/// route whose line was refused, a submission waiting for review. The same
/// symbol for a curated route and a shared hike, because once the lines are
/// up the tiles are alike too.
struct CommunityRowMark: View {
    /// The symbol the map's own route button wears.
    private static let routeSymbol = "point.topleft.down.to.point.bottomright.curvepath"

    let listing: CommunityListing
    let browser: CommunityBrowser?

    var body: some View {
        TrailLineTile(sketch: browser?.rowSketch(of: listing.id), tint: listing.tint) {
            TrailLineTileSymbol(systemName: Self.routeSymbol)
        }
    }
}
