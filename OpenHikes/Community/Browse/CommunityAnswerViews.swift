//
//  CommunityAnswerViews.swift
//  OpenHikes
//
//  What the *Community* list says about its answer as a whole.
//
//  Views of their own rather than members of ``MapSheetHikes``, because each
//  reads what changes while the rows stay as they are:
//  ``CommunityBrowser/state``, ``CommunityBrowser/areaName`` and
//  ``CommunityBrowser/isTooFarOut``. Read in the list's body, each would build
//  every row again.
//

import SwiftUI

/// The place the rows are about, and whether more are coming. See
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
    /// there is a name for where.
    private var title: String {
        guard let areaName = browser.areaName else {
            return String(localized: "Community Hikes")
        }
        return String(localized: "Near \(areaName)")
    }
}

/// What stands between the heading and rows that are on screen: that the last
/// search failed, and why the pill on the map cannot be tapped. Usually
/// neither.
struct CommunityAnswerNotices: View {
    let browser: CommunityBrowser

    var body: some View {
        // The rows are kept when a refresh fails, so without this the list
        // looks as if it had answered.
        if case .failed(let failure) = browser.state {
            failureRow(failure)
        }
        if browser.isTooFarOut {
            Text("Zoom in to search somewhere else.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .listRowSeparator(.hidden)
        }
    }

    /// Not the empty state's wording: the rows below are real.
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

/// Says which of the empty answers this is: too far out to ask, a failure, a
/// search still running, or an area with nothing in it.
struct CommunityEmptyRow: View {
    let browser: CommunityBrowser

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // Before the state: too far out, nothing was asked, and both *No
            // community hikes here* and a spinner would be untrue.
            if browser.isTooFarOut {
                Text("Zoom in to look here")
                    .font(.subheadline.weight(.medium))
                // No figure: it would copy
                // ``CommunityQueryPolicy/maximumRadiusMeters`` into a string,
                // and owe the hiker their own units.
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
