//
//  MapSheetCommunitySection.swift
//  OpenHikes
//
//  The *Community* half of ``MapSheetList``: its picker, its list and the rows
//  in it. These are members of ``MapSheetHikes``, inlined into its body, so
//  what changes while the rows stay is read by views of its own: see
//  `CommunityAnswerViews.swift`.
//
//  Selecting the tab is what opts the hiker in. Until then nothing here reaches
//  the network.
//

import OpenHikesData
import OpenHikesShared
import SwiftUI

/// Which of the sheet's two lists is showing. Read off
/// ``CommunityBrowser/isBrowsing`` and never stored: selecting the tab and the
/// browse session are one thing, and the map's pill follows it from there.
enum MapSheetList: Hashable {
    case community
    case mine
}

extension MapSheetHikes {
    /// The picker, bound to the browse session.
    var listPicker: some View {
        Picker("Hikes to show", selection: selectedListBinding) {
            Text("My Hikes").tag(MapSheetList.mine)
            Text("Community").tag(MapSheetList.community)
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier("hike-list-picker")
    }

    var selectedListBinding: Binding<MapSheetList> {
        Binding(
            get: { community.isBrowsing ? .community : .mine },
            set: { selection in
                switch selection {
                case .community:
                    community.startBrowsing()
                    // The review queue asks behind the same tap, once a launch.
                    // See ``CommunityReviewQueue``.
                    review.startBrowsing()
                    tips?.used(CommunityTabTip())
                case .mine:
                    community.stopBrowsing()
                    review.stopBrowsing()
                }
            }
        )
    }

    /// The hiker's own copies of published hikes, by the listing each came
    /// from. Derived from the query already loaded: a second `@Query` would be
    /// a second thing that invalidates this body.
    ///
    /// A pass over every hike, so a list reads it once, into a `let` at the top
    /// of its body. Read per row, it is rows × hikes work on every pass.
    var importedHikes: [String: Hike] {
        CommunityImport.importedByListing(in: hikes)
    }

    /// Applies a drag within one section, and numbers that section's rows.
    /// Never across the two, which are different kinds of answer.
    func moveCommunity(
        _ displayed: [CommunityListing],
        from offsets: IndexSet,
        to destination: Int
    ) {
        HapticMoment.rowMoved.play()
        var moved = displayed
        moved.move(fromOffsets: offsets, toOffset: destination)
        for (index, listing) in moved.enumerated() {
            community.handOrder[listing.id] = index
        }
    }

    /// Opens a tapped listing: the hiker's own copy if there is one, and the
    /// preview otherwise.
    /// ``SheetPresentation/open(_:importedAs:selectedHike:)`` decides, for the
    /// map's pins as well.
    func openListing(_ listing: CommunityListing) {
        onSelectListing(listing, importedHikes[listing.id])
    }

    /// The *Community* tab's whole list. Unreachable when this launch has no
    /// transport, because ``listPicker`` is absent then.
    var communityList: some View {
        let imported = importedHikes
        return List {
            // Above everything: a walk under way outranks a list. See
            // ``MapSheetHikes/activeHikeSection``.
            activeHikeSection
            Group {
                reviewSection
                answerSection(imported: imported)
                curatedSection(imported: imported)
            }
            // Clear rows, or on ``MapSidePanel``, which is no presentation,
            // every section is a white card. Not the walk under way's, which
            // brings its own background.
            .listRowBackground(Color.clear)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .fitsSidePanel(clearance: MapSidePanelLayout.listClearance)
        .environment(\.editMode, communityEditMode)
    }

    /// The way out of the community list's reorder mode, and the only one: the
    /// hiker's own list has its *Done* in the sort bar, which is hidden here,
    /// and ``CommunityBrowser/isReordering`` outlives the sheet and the tab.
    @ViewBuilder var communityReorderBar: some View {
        if community.isReordering {
            HStack(spacing: 8) {
                DoneReorderingButton(identifier: "community-order-done-button") {
                    community.isReordering = false
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal)
        }
    }

    /// The browser's reorder flag, as the environment wants it.
    var communityEditMode: Binding<EditMode> {
        Binding(
            get: { community.isReordering ? .active : .inactive },
            set: { community.isReordering = $0 == .active }
        )
    }

    /// What the search has to say as a whole, and the hikes people published
    /// under it. Drawn whatever the answer holds, because the heading, the
    /// failure and the zoom line are about the answer.
    ///
    /// The routes are a section of their own under this one. Ranked together,
    /// somebody's walk would be buried under marked ways wherever the ground is
    /// well mapped.
    func answerSection(imported: [String: Hike]) -> some View {
        let listings = community.arranged(sharedListings)
        return Section {
            if community.nearbyListings.isEmpty {
                CommunityEmptyRow(browser: community)
            } else {
                CommunityAnswerNotices(browser: community)
            }
            ForEach(listings) { listing in
                communityRow(listing, imported: imported)
            }
            .onMove { offsets, destination in
                moveCommunity(listings, from: offsets, to: destination)
            }
        } header: {
            CommunityAnswerHeading(browser: community)
        }
    }

    /// The ways OpenStreetMap has, under the walks people shared, with the
    /// credit they are owed. Absent when there are none.
    @ViewBuilder
    func curatedSection(imported: [String: Hike]) -> some View {
        let listings = community.arranged(curatedListings)
        if !listings.isEmpty {
            Section {
                ForEach(listings) { listing in
                    communityRow(listing, imported: imported)
                }
                .onMove { offsets, destination in
                    moveCommunity(listings, from: offsets, to: destination)
                }
            } header: {
                HStack(spacing: 8) {
                    Text("From OpenStreetMap")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 0)
                }
                .textCase(nil)
            } footer: {
                curatedCredit(for: listings)
            }
        }
    }

    var sharedListings: [CommunityListing] {
        community.nearbyListings.filter { !$0.isCurated }
    }

    var curatedListings: [CommunityListing] {
        community.nearbyListings.filter(\.isCurated)
    }

    /// One listing, as a row that opens it: every list of community hikes
    /// builds its rows here. `imported` is ``importedHikes`` as the list read
    /// it for this pass.
    func communityRowButton(
        _ listing: CommunityListing,
        imported: [String: Hike]
    ) -> some View {
        Button {
            openListing(listing)
        } label: {
            CommunityHikeRow(
                listing: listing,
                isImported: imported[listing.id] != nil,
                browser: community
            )
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    func communityRow(
        _ listing: CommunityListing,
        imported: [String: Hike]
    ) -> some View {
        communityRowButton(listing, imported: imported)
            // A menu, because a long-press gesture of our own would fire the
            // button under it.
            .contextMenu {
                Button {
                    withAnimation { community.isReordering = true }
                } label: {
                    Label("Reorder List", systemImage: "arrow.up.arrow.down")
                }
            }
    }

    /// Submissions waiting for a person, above the published ones, under what
    /// the last decisions left to say. Absent for everybody whose queue is
    /// empty, which is everybody who is not a reviewer: the server decides
    /// that. See ``CommunityReviewQueue``.
    @ViewBuilder var reviewSection: some View {
        CommunityReviewOutcomeSection(queue: review)
        if !review.waiting.isEmpty || review.waiting.mayHaveMore {
            Section {
                ForEach(review.waiting.hikes) { pending in
                    CommunityReviewRow(submissionID: pending.submissionID, queue: review) {
                        onSelectPending(pending)
                    } label: {
                        // Drawn from what publishing would write, so the
                        // reviewer sees the row before deciding whether it
                        // should exist.
                        CommunityHikeRow(
                            listing: pending.prospectiveListing,
                            isImported: false
                        )
                    }
                }
                ForEach(review.waiting.photographs) { pending in
                    CommunityReviewRow(submissionID: pending.photoSubmissionID, queue: review) {
                        onSelectPendingPhotos(pending)
                    } label: {
                        pendingPhotosRow(pending)
                    }
                }
            } header: {
                // On the header and not on the `Section`: every element inside
                // a section inherits its identifier, which would replace the
                // rows' own.
                Text("Pending Review (\(review.waiting.count))")
                    .accessibilityIdentifier("community-review-section")
            } footer: {
                if review.waiting.mayHaveMore {
                    Text("There may be more to review than this list shows.")
                }
            }
        }
    }

    /// One queued contribution. Not a ``CommunityHikeRow``, which draws a
    /// title, a distance and a photo count that a contribution does not have.
    /// See ``CommunityPendingPhotos/prospectiveListing``.
    func pendingPhotosRow(_ pending: CommunityPendingPhotos) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "photo.badge.plus")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(CommunityUploadKind.photos.reviewTitle(pending.authorName))
                    .font(.body)
                Text(
                    pending.isCurated
                        ? String(
                            localized: """
                            For an OpenStreetMap trail · \
                            \(pending.takenOn.formatted(date: .abbreviated, time: .omitted))
                            """
                        )
                        : String(
                            localized: """
                            For a shared hike · \
                            \(pending.takenOn.formatted(date: .abbreviated, time: .omitted))
                            """
                        )
                )
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("community-review-photos-row")
    }

    /// The ODbL credit, drawn only when `listings` holds a curated route. The
    /// *linked* form of it is on the screen a row opens: see
    /// ``CommunityHikeView/curatedAttribution``.
    @ViewBuilder
    func curatedCredit(for listings: [CommunityListing]) -> some View {
        if listings.contains(where: \.isCurated) {
            Text("Trail routes from OpenStreetMap contributors.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .textCase(nil)
                .accessibilityIdentifier("community-osm-credit")
        }
    }

    /// Community matches in the search results, between the hiker's own hikes
    /// and MapKit's places.
    @ViewBuilder
    func communitySuggestionsSection(imported: [String: Hike]) -> some View {
        if !community.titleSearch.matchingListings.isEmpty {
            Section {
                ForEach(community.titleSearch.matchingListings) { listing in
                    communityRowButton(listing, imported: imported)
                }
            } header: {
                Text("Community Hikes")
            } footer: {
                curatedCredit(for: community.titleSearch.matchingListings)
            }
        }
    }

    /// What the map found, kept under what the hiker typed. Last, because it
    /// does not answer the words in the field.
    @ViewBuilder
    func nearbySuggestionsSection(imported: [String: Hike]) -> some View {
        if community.isBrowsing, !community.nearbyListings.isEmpty {
            Section {
                ForEach(community.nearbyListings) { listing in
                    communityRowButton(listing, imported: imported)
                }
            } header: {
                Text("Near Here")
            } footer: {
                curatedCredit(for: community.nearbyListings)
            }
        }
    }
}
