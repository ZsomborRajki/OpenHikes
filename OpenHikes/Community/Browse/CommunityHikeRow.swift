//
//  CommunityHikeRow.swift
//  OpenHikes
//
//  One published hike or curated route in a list, drawn as a hike's own row is:
//  one accessibility element with one label, led by its line on a tile of its
//  own color (``TrailLineTile``). What tells the two kinds apart is said in the
//  subtitle.
//

import Foundation
import OpenHikesData
import SwiftUI

struct CommunityHikeRow: View {
    let listing: CommunityListing
    /// Whether this hike is already in the library, which the row says.
    var isImported: Bool
    /// Where the row's line is read from. `nil` for a row with no line to wait
    /// for, a submission in the review queue. Handed on and never read here:
    /// see ``CommunityRowMark``.
    var browser: CommunityBrowser?

    var body: some View {
        TrailListRow(
            title: listing.title,
            badge: isImported ? TrailListBadge(title: String(localized: "Saved"), tint: listing.tint) : nil,
            subtitle: Self.subtitle(of: listing),
            spokenSubtitle: Self.subtitle(of: listing, isSpoken: true),
            identifier: "community-hike-row"
        ) {
            CommunityRowMark(listing: listing, browser: browser)
        }
    }

    /// "5.2 km · by Anna · 3 photos", or "5.2 km · Loop · Red waymark 411",
    /// with the parts that have nothing to say left out.
    ///
    /// - Parameters:
    ///   - isSpoken: For VoiceOver, with the length's unit in words.
    ///   - locale: A test seam: the length is regional.
    static func subtitle(
        of listing: CommunityListing,
        isSpoken: Bool = false,
        locale: Locale = .autoupdatingCurrent
    ) -> String {
        // A curated route whose line was refused has no distance, and *0 m*
        // would be false. See ``CommunityListing/drawnDistanceMeters``.
        var parts: [String] = []
        if let meters = listing.drawnDistanceMeters {
            parts.append(
                isSpoken
                    ? HikeFormat.spokenLength(meters, locale: locale)
                    : HikeFormat.length(meters, locale: locale)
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
        return parts.joined(separator: isSpoken ? ", " : " · ")
    }
}

/// What a shared hike's row leads with: its line, or a route symbol until the
/// line has arrived and where none is coming.
///
/// The leaf that reads the line, so that the row and the list do not: a
/// published hike's lands a moment after its row. See
/// ``CommunityBrowser/rowSketch(of:)``.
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
