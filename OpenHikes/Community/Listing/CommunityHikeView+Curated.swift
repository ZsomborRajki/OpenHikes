//
//  CommunityHikeView+Curated.swift
//  OpenHikes
//
//  The two sections a curated route has and a published hike does not: what
//  OpenStreetMap says about it, and the linked credit it is owed.
//

import SwiftUI

extension CommunityHikeView {
    /// What the signpost at the trailhead says: how a hiker recognizes this
    /// path on the ground. Absent when there is nothing in it.
    @ViewBuilder var trailFactsSection: some View {
        if let facts = listing.curatedFacts, !facts.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("On the Trail")
                    .font(.headline)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityAddTraits(.isHeader)
                if let waymark = facts.waymark {
                    DetailRow(label: "Waymark", value: waymark.displayName)
                }
                if let shape = facts.shape {
                    DetailRow(label: "Route", value: shape.displayName)
                }
                if let journey = facts.journey {
                    DetailRow(label: "Between", value: journey)
                }
                if let via = facts.via {
                    DetailRow(label: "Via", value: via)
                }
                if let maintainer = facts.maintainer {
                    DetailRow(label: "Maintained by", value: maintainer)
                }
                if let website = facts.website {
                    Link("More about this route", destination: website)
                        .font(.subheadline)
                        .accessibilityIdentifier("community-trail-website")
                }
            }
            .accessibilityIdentifier("community-trail-facts")
        }
    }

    /// The credit ODbL requires, which has to be *linked*: see
    /// ``TileAttribution``. Also where a wrong trail is corrected, since a
    /// curated route has no Report.
    @ViewBuilder var curatedAttribution: some View {
        if let relationID = listing.relationID {
            VStack(alignment: .leading, spacing: 4) {
                Text("This route is mapped by OpenStreetMap contributors.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                if let url = URL(
                    string: "https://www.openstreetmap.org/relation/\(relationID)"
                ) {
                    Link("View or correct it on OpenStreetMap", destination: url)
                        .font(.footnote)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityIdentifier("community-osm-attribution")
        }
    }
}
