//
//  CommunityAnswerViews.swift
//  OpenHikes
//
//  What the *Community* list says about its answer as a whole: where the rows
//  are from, whether more are coming, why a search failed or cannot be asked,
//  and what stands in place of rows when there are none.
//
//  Views of their own rather than members of ``MapSheetHikes``, because each
//  reads what changes while the rows stay as they are: a search changes
//  ``CommunityBrowser/state`` twice, a place's name lands after the rows it
//  is about, and a zoom moves ``CommunityBrowser/isTooFarOut``. Read in the
//  list's body, each of those would build every row again.
//

import SwiftUI

/// The place the rows are about, and whether more are coming.
///
/// Naming the area is what tells a hiker who has panned, or who opened the
/// app somewhere they were not yesterday, which "here" the rows are from. See
/// ``CommunityAreaNaming``.
struct CommunityAnswerHeading: View {
    let browser: CommunityBrowser

    var body: some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .accessibilityAddTraits(.isHeader)
            if browser.isSearching {
                ProgressView()
                    .accessibilityLabel("Loading community hikes")
            }
            Spacer(minLength: 0)
        }
        .textCase(nil)
    }

    /// "Community Hikes", or "Near Esztergom" once something has answered and
    /// MapKit has a name for where.
    ///
    /// Just the place, because the picker above it has already said
    /// *Community*. One string rather than two `Text`s so it is one spoken
    /// phrase: a heading read as two elements is read as two headings.
    private var title: String {
        guard let areaName = browser.areaName else {
            return String(localized: "Community Hikes")
        }
        return String(localized: "Near \(areaName)")
    }
}

/// What stands between the heading and rows that are on screen: that the last
/// search failed, and why the pill above the map has gone quiet. Neither,
/// most of the time, and then no row at all.
struct CommunityAnswerNotices: View {
    let browser: CommunityBrowser

    var body: some View {
        // The rows are kept when a refresh fails, so without this the list
        // looks as if it had simply answered.
        if case .failed(let failure) = browser.state {
            failureRow(failure)
        }
        // Above ``CommunityQueryPolicy/maximumRadiusMeters`` there is nothing
        // worth asking and the *Search this area* pill is disabled. The pill
        // stays on screen, so this is what says why it cannot be tapped.
        if browser.isTooFarOut {
            Text("Zoom in to search somewhere else.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .listRowSeparator(.hidden)
        }
    }

    /// Deliberately not the empty state's wording. Nothing here is missing:
    /// the rows below are real and were true when they arrived, so this says
    /// what did not happen rather than what is not there.
    private func failureRow(_ failure: CommunityFailure) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label {
                Text(failure.localizedDescription)
                    .font(.subheadline.weight(.medium))
            } icon: {
                Image(systemName: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }
            Text("These are the hikes from the last search that worked.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Button("Try Again") { browser.searchVisibleArea() }
                .glassButtonStyle()
                .padding(.top, 2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .listRowSeparator(.hidden)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("community-refresh-failure")
    }
}

/// Says which of the empty answers this is.
///
/// A failure, a search that is still running and an area with nothing in it
/// all draw no rows, and telling them apart is the difference between "there
/// are none here" and "this did not work", which is the one the hiker can do
/// something about.
struct CommunityEmptyRow: View {
    let browser: CommunityBrowser

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // Before the state, deliberately. Zoomed out past the ceiling
            // nothing was asked, so *No community hikes here* would be a claim
            // about an area nobody looked at — and a spinner, for a hiker who
            // opted in while looking at a country, would be a promise of an
            // answer that is never coming.
            if browser.isTooFarOut {
                Text("Zoom in to look here")
                    .font(.subheadline.weight(.medium))
                // No figure: the distance is
                // ``CommunityQueryPolicy/maximumRadiusMeters``'s, and spelling
                // it here would put a number in a string beside the constant
                // that owns it, and would owe the hiker their own units.
                Text("This is wider than a search reaches.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                stateRow
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .listRowSeparator(.hidden)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("community-nearby-empty")
    }

    @ViewBuilder private var stateRow: some View {
        switch browser.state {
        case .failed(let failure):
            Text(failure.localizedDescription)
                .font(.subheadline.weight(.medium))
            if let suggestion = failure.recoverySuggestion {
                Text(suggestion)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Button("Try Again") { browser.searchVisibleArea() }
                .glassButtonStyle()
                .padding(.top, 2)
        case .loading, .refreshing:
            Text("Looking for community hikes…")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        case .idle, .loaded:
            Text("No community hikes here")
                .font(.subheadline.weight(.medium))
            Text("Move the map and tap Search This Area to look somewhere else.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }
}
