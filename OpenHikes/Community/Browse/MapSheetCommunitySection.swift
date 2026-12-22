//
//  MapSheetCommunitySection.swift
//  OpenHikes
//
//  The shared hikes, where the hiker's own list already is.
//
//  Split out of `MapSheetHikes.swift` rather than living beside the rest of
//  the sheet, for the reason `OpenHikesView+Photos.swift` is split out of its
//  own view: this is a self-contained half of one screen, and the file it came
//  from is already the one place `@Query` lands. Nothing about the split is
//  behavioural — these are still members of ``MapSheetHikes``, inlined into
//  its body like any other computed property, and the render-isolation note in
//  that file's header covers them.
//
//  What is here is the *Community* half of ``MapSheetList``: its picker, its
//  list, and the three things that list can say when it has no rows.
//
//  It has been all three shapes this feature has had, and the differences
//  matter. The *Nearby* chip was a mode with nothing to say for itself: it
//  swapped the hikes list for a list of published ones, and the same records
//  appeared under two different headings depending on how they had been found.
//  The section that replaced it put the shared hikes under the hiker's own in
//  one list, which fixed that and bought a new problem — the shared half sat
//  below a library that only ever gets longer, so the hiker scrolled past
//  everything they had already walked to reach the hikes they had not.
//
//  So: two lists, and a picker that says which one is showing. What keeps that
//  from being the chip again is that the picker is *labelled on both sides*
//  and the heading is not a control — nothing is a mode you can be in without
//  being told. The energy bargain is unchanged and is now carried by the tab
//  itself: until *Community* is selected nothing about this feature reaches
//  the network, and leaving the tab ends the session — see
//  ``CommunityBrowser/startBrowsing()`` and ``CommunityBrowser/stopBrowsing()``.
//

import OpenHikesData
import OpenHikesShared
import SwiftUI

/// Which of the sheet's two lists is showing.
///
/// Deliberately not a `@State` of its own. The *Community* tab and the browse
/// session are the same thing — selecting the tab is the opt-in, leaving it
/// ends the session — so a separate flag could only ever disagree with
/// ``CommunityBrowser/isBrowsing`` about which list the hiker is looking at.
/// It also means the map's *Search this area* pill can follow the tab without
/// anything in SwiftUI telling it to: the pill already observes the browser.
enum MapSheetList: Hashable {
    case community
    case mine
}

extension MapSheetHikes {
    /// The picker, bound to the browse session rather than to state of its own.
    ///
    /// Selecting *Community* is the one request nobody confirms twice, and
    /// selecting *My Hikes* takes the results, the pins and the route lines
    /// with it: a list that is not on screen has no business holding the map's
    /// answer to a question the hiker has moved on from.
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
                    // The same opt-in covers both lists, because it is the
                    // same tap: selecting *Community* is what the repository's
                    // rule about reaching the network is about, and the queue
                    // asks once a launch behind it, again only after a read
                    // that answered nothing. See ``CommunityReviewQueue``.
                    review.startBrowsing()
                    // And the first-run tip about this tab has made its point.
                    tips?.used(CommunityTabTip())
                case .mine:
                    community.stopBrowsing()
                    review.stopBrowsing()
                }
            }
        )
    }

    /// The hiker's own copies of published hikes, keyed by the listing each
    /// one came from.
    ///
    /// Derived from the query that is already loaded rather than fetched: the
    /// hikes are in memory either way, and a second `@Query` filtered on the
    /// column would be a second invalidation source for this body.
    ///
    /// One dictionary rather than a set of ids, because a row asks two
    /// questions and they have to agree: whether it says *Saved*, and which
    /// screen tapping it opens. See ``openListing(_:)``.
    ///
    /// A pass over every hike, so a list reads it once, into a `let` at the
    /// top of its body, and hands that to each row: read per row, as a field
    /// access would be, it was rows × hikes work on every pass of a list in
    /// the sheet that is always on screen.
    var importedHikes: [String: Hike] {
        CommunityImport.importedByListing(in: hikes)
    }

    /// Applies a drag within one section, and numbers that section's rows.
    ///
    /// Per section rather than across both: the two are different kinds of
    /// answer, and a row dragged out of one and into the other would be
    /// claiming to be something it is not.
    func moveCommunity(
        _ displayed: [CommunityListing],
        from offsets: IndexSet,
        to destination: Int
    ) {
        // On the drop rather than through the drag: a row follows the finger
        // the whole way, so the one moment worth marking is it being let go
        // somewhere new.
        HapticMoment.rowMoved.play()
        var moved = displayed
        moved.move(fromOffsets: offsets, toOffset: destination)
        for (index, listing) in moved.enumerated() {
            community.handOrder[listing.id] = index
        }
    }

    /// Where a tapped listing goes.
    ///
    /// A hike the hiker has already imported opens as *their* hike, not as
    /// the preview of somebody else's. The preview asks whether to keep a
    /// stranger's trail, and a row badged *Saved* has already answered it —
    /// what stood there was a page whose one control read *Open in My Hikes*,
    /// which is a second tap for the thing the first tap asked for.
    ///
    /// The decision itself is ``SheetPresentation/open(_:importedAs:selectedHike:)``,
    /// because the map's shared-hike pins are a second door to the same two
    /// screens and the two must not disagree.
    func openListing(_ listing: CommunityListing) {
        onSelectListing(listing, importedHikes[listing.id])
    }

    /// Published hikes: the *Community* tab's whole list.
    ///
    /// Its own `List` rather than a section of the hiker's own, and it draws
    /// only while browsing — which is the same thing as the tab being
    /// selected. Unreachable entirely when this launch has no transport,
    /// since ``listPicker`` is absent then and nothing can select it: a hosted
    /// suite or UI automation gets the hikes list and no second tab at all,
    /// for the same reason the share button is absent rather than disabled.
    var communityList: some View {
        let imported = importedHikes
        return List {
            // Above everything, the queue included: a walk under way outranks
            // a list — see ``MapSheetHikes/activeHikeSection``.
            activeHikeSection
            Group {
                reviewSection
                answerSection(imported: imported)
                curatedSection(imported: imported)
            }
            // Clear rows, as the hiker's own list has them. A sheet draws a
            // plain list's rows on its glass without asking, but on
            // ``MapSidePanel``, which is no presentation, every section was a
            // white card beside the map. Not the walk under way's row, which
            // brings its own background for its selected tint.
            .listRowBackground(Color.clear)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        // What the side panel stands as tall as — see ``SidePanelFit``.
        .fitsSidePanel(clearance: MapSidePanelLayout.listClearance)
        .environment(\.editMode, communityEditMode)
    }

    /// The way out of the community list's reorder mode, and the only one.
    ///
    /// The hiker's own list puts its *Done* in the sort bar, and that bar is
    /// hidden while the community half is showing — so without this, tapping
    /// *Reorder List* was a one-way door: edit mode makes a row's tap belong
    /// to the `List` rather than to the listing under it, and
    /// ``CommunityBrowser/isReordering`` outlives the sheet and the tab, so
    /// nothing short of relaunching cleared it.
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
    ///
    /// A derived binding rather than a second piece of state: `EditMode` is
    /// what `List` reads, `isReordering` is what the browse session holds, and
    /// two stored values would be one too many to keep in agreement.
    var communityEditMode: Binding<EditMode> {
        Binding(
            get: { community.isReordering ? .active : .inactive },
            set: { community.isReordering = $0 == .active }
        )
    }

    /// What the search has to say as a whole, and the hikes people published
    /// under it.
    ///
    /// Drawn whatever the answer holds, because the heading, the failure and
    /// the zoom line are about the answer and not about either kind of row:
    /// over OpenStreetMap routes alone this section is its heading, with the
    /// routes' own section under it.
    ///
    /// Each of those is a view of its own that reads the browser itself, so a
    /// search starting, failing or getting its place name builds neither this
    /// list nor its rows again. See `CommunityAnswerViews.swift`.
    ///
    /// The published hikes and the routes are two sections rather than one
    /// ranked list, because the two are not the same kind of answer and a
    /// hiker reading a row needs to know which they are looking at: one is
    /// somebody's walk, with their photographs and their description on it,
    /// and the other is a way marked on OpenStreetMap that nobody here has
    /// been down. Ranking them together buried the first kind under the
    /// second wherever a mapped area is dense, which is most places worth
    /// walking.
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

    /// The ways OpenStreetMap knows about, under the walks people shared, with
    /// the credit they are owed under them.
    ///
    /// Absent rather than empty: a heading over nothing is a claim that there
    /// is a kind of answer here when there is not.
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

    /// Walks people published here.
    var sharedListings: [CommunityListing] {
        community.nearbyListings.filter { !$0.isCurated }
    }

    /// Ways OpenStreetMap has, which nobody here has walked.
    var curatedListings: [CommunityListing] {
        community.nearbyListings.filter(\.isCurated)
    }

    /// One listing, as a row that opens it.
    ///
    /// The leaf all four places that list a community hike go through — the
    /// two browse sections and the two suggestion sections — because a row
    /// that opened its listing on a tap in three of them and not the fourth
    /// would be a list where some rows work.
    ///
    /// `imported` is ``importedHikes`` as the list read it for this pass.
    /// The tap still reads its own, once, in ``openListing(_:)``: the badge
    /// and the destination are the same fact, read from the same hikes.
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

    /// The same row, in the lists a hiker is allowed to reorder.
    func communityRow(
        _ listing: CommunityListing,
        imported: [String: Hike]
    ) -> some View {
        communityRowButton(listing, imported: imported)
            // The same offer the hiker's own rows make, for the same reason: a
            // long press is where a hiker looks for "let me move this", and a
            // gesture of our own would fire the button under it instead.
            .contextMenu {
                Button {
                    withAnimation { community.isReordering = true }
                } label: {
                    Label("Reorder List", systemImage: "arrow.up.arrow.down")
                }
            }
    }

    /// Submissions waiting for a person, above the published ones.
    ///
    /// Absent for everybody whose queue is empty, which is everybody who is
    /// not a reviewer — the server decides that, not this view, and there is
    /// no flag anywhere saying which one the hiker is. See
    /// ``CommunityReviewQueue`` for why that is the whole access control and
    /// why a failed load draws nothing rather than a row.
    ///
    /// Above the browse list rather than behind a third segment of
    /// ``listPicker``, because that picker is bound to
    /// ``CommunityBrowser/isBrowsing`` and a third case would need state of
    /// its own — which could then disagree with the browse session about which
    /// list is showing. A section is also the truthful shape: this is work
    /// waiting on the reviewer, and it belongs above the thing they would
    /// otherwise be doing rather than somewhere they have to go and look.
    @ViewBuilder var reviewSection: some View {
        if review.hasWork {
            Section {
                ForEach(review.pending) { pending in
                    Button {
                        onSelectPending(pending)
                    } label: {
                        // The row a published listing gets, drawn from what
                        // publishing would write — so the reviewer sees the
                        // row before deciding whether it should exist.
                        CommunityHikeRow(
                            listing: pending.prospectiveListing,
                            isImported: false
                        )
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
                ForEach(review.pendingPhotos) { pending in
                    Button {
                        onSelectPendingPhotos(pending)
                    } label: {
                        pendingPhotosRow(pending)
                    }
                    .buttonStyle(.plain)
                }
            } header: {
                // On the header rather than the `Section`, and that is not a
                // detail: an identifier on a `Section` is inherited by every
                // element inside it, which silently replaced the rows' own
                // `community-hike-row` and made them unfindable as hikes.
                Text("Pending Review (\(review.workCount))")
                    .accessibilityIdentifier("community-review-section")
            }
        }
    }

    /// One queued contribution, which is deliberately **not** a
    /// ``CommunityHikeRow``.
    ///
    /// That row draws a hike: a title, a distance, a date and a photo count.
    /// A contribution has one of those four — and borrowing the row would mean
    /// inventing the other three, which is exactly the shape
    /// ``CommunityPendingPhotos/prospectiveListing`` warns against being read
    /// as a listing. So this row says the true short thing: somebody's photos,
    /// for a trail, from a walk on a day.
    func pendingPhotosRow(_ pending: CommunityPendingPhotos) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "photo.badge.plus")
                .foregroundStyle(.secondary)
                // Decoration: the label below says which kind of row this is.
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(
                    pending.authorName.isEmpty
                        ? String(localized: "Photos for a trail")
                        : String(localized: "Photos from \(pending.authorName)")
                )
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
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("community-review-photos-row")
    }

    /// The ODbL credit, drawn only when `listings` actually holds a curated
    /// route.
    ///
    /// Conditional is what makes it a credit rather than boilerplate: a list
    /// of hikes people published owes OpenStreetMap nothing. The *linked* form
    /// of the obligation is on the screen a row opens — see
    /// ``CommunityHikeView/curatedAttribution`` and ``TileAttribution``, which
    /// owns the argument for the whole app — because a footer under a
    /// scrolling list is not somewhere a link can be relied on to be seen, and
    /// the credit has to be reachable from the content it is about.
    ///
    /// Taken as a parameter rather than read off ``nearbyListings``, because
    /// the Community tab is not the only place a curated row appears: typing a
    /// name puts one in ``matchingListings``, and the credit is owed wherever
    /// the data is drawn rather than wherever the feature was introduced.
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
    ///
    /// Second of the three deliberately: a trail already in the library is the
    /// one the hiker means when they half-type its name, and a place is a
    /// coarser answer than a hike.
    @ViewBuilder
    func communitySuggestionsSection(imported: [String: Hike]) -> some View {
        if !community.matchingListings.isEmpty {
            Section {
                ForEach(community.matchingListings) { listing in
                    communityRowButton(listing, imported: imported)
                }
            } header: {
                Text("Community Hikes")
            } footer: {
                curatedCredit(for: community.matchingListings)
            }
        }
    }

    /// What the map found, kept visible underneath what the hiker typed.
    ///
    /// Last, because it answers a different question from the one in the
    /// field and must never look like an answer to it. Shown at all because
    /// the alternative was worse: while the section above was a mode, typing
    /// hid the map's results outright, so a query that matched nothing left
    /// the hiker looking at an empty list with eleven shared hikes on the
    /// map behind it.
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
