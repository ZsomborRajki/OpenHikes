//
//  MapSheetHikes.swift
//  OpenHikes
//
//  Everything in the sheet that reads a `Hike`, and nothing that doesn't.
//
//  `@Query` invalidates on any write to the queried type, whatever field, and
//  a hike's tint and width sliders write at touch frequency. Held here, the
//  query re-runs the rows and not `MapSheet`'s navigation stack, which
//  `SheetQueryIsolationTests` measures.
//

import Foundation
import MapKit
import OpenHikesData
import OpenHikesShared
import SwiftData
import SwiftUI

struct MapSheetHikes: View, Equatable {
    /// How much of the drawn route's color the row carries.
    private static let selectedHikeHighlightOpacity: Double = 0.28
    private static let actionGlyphSize: CGFloat = SortMenuMetrics.height
    /// Every hike this hiker has, newest first. Read by the community section
    /// too, for which published hikes are already in the library.
    @Query(sort: \Hike.date, order: .reverse) var hikes: [Hike]
    /// Only for the container a background sweep opens its own context on: see
    /// ``HikeListMetrics``. Nothing here writes through it.
    @Environment(\.modelContext) private var modelContext
    /// The first-run tips, told whether ``hikes`` holds a hike.
    @Environment(\.appTips) var tips
    /// Keeps the matching-hike ranking across body passes.
    @State private var hikeSearch = HikeSearch()
    /// The hike a swipe has asked to delete, while the dialog is up. One dialog
    /// for the list, not one a row.
    @State private var pendingDeletion: Hike?
    /// Whether the list is in reorder mode, which `List` needs before it lets a
    /// row be dragged.
    @State private var editMode: EditMode = .inactive
    /// Bumped to have the list arrange itself again: the hand-made order is on
    /// ``HikeLocalState/listOrder``, in a store no `@Query` here observes.
    @State private var orderRevision = 0
    /// Which order the list is in, unless the hiker has dragged a row. From
    /// ``StoredSettings``, because `@AppStorage` would re-run this list on every
    /// write to the app's defaults.
    private var sortID: String { settings.hikeListSort }

    let searchText: String
    let isSearchFocused: Bool
    /// True at the smallest detent, where only the search field shows.
    let isCompact: Bool
    var completer: SearchCompleter
    /// Read for which hike is being recorded, and never for its phase, which the
    /// row under way reads itself.
    var recorder: HikeRecorder
    /// Read for which hike is being walked, on the same terms, so a fix never
    /// reaches this body.
    var walkSession: TrailWalkSession
    /// Only the two result lists, whether the tab is open and whether its rows
    /// are being reordered are read here. The rest is read by the views in
    /// `CommunityAnswerViews.swift`.
    var community: CommunityBrowser
    /// Submissions waiting for a person: empty for everybody but a reviewer.
    var review: CommunityReviewQueue
    var settings: StoredSettings
    /// Whether the list is the hiker's *History*. Only the switch is read here.
    var history: ShownHistory
    /// The hike rather than its id, so the id is read here and not in
    /// `MapSheet`'s body: reading a `@Model` property depends on every write to
    /// that hike.
    let selectedHike: Hike?
    private var selectedHikeID: UUID? { selectedHike?.id }
    let onOpen: (Hike) -> Void
    /// A hike tapped in the search results.
    let onSelectResult: (Hike) -> Void
    let onSelectCompletion: (MKLocalSearchCompletion) -> Void
    /// Runs the typed query against MapKit, as Return does.
    let onSubmitQuery: () -> Void
    /// A published hike tapped in the results, with the hiker's own copy of it
    /// when they have one.
    let onSelectListing: (CommunityListing, Hike?) -> Void
    var onSelectPending: (CommunityPendingSubmission) -> Void = { _ in /* no-op default */ }
    var onSelectPendingPhotos: (CommunityPendingPhotos) -> Void = { _ in /* no-op default */ }
    var onOpenTotals: () -> Void = { /* no-op default */ }
    /// A walk tapped in the history, with the trail it was along.
    var onOpenWalk: (HikeWalk, Hike?) -> Void = { _, _ in /* no-op default */ }
    /// The surviving hikes go with the doomed one, because freeing its tiles
    /// means asking which are still claimed elsewhere.
    let onDelete: (Hike, [Hike]) -> Void
    /// Opens the takedown request for a shared hike. Offered from the delete
    /// dialog because the record names the request needs are on the `Hike` row
    /// and nowhere else.
    var onWithdraw: (Hike) -> Void = { _ in /* no-op default */ }
    let onImport: () -> Void

    /// Lets `.equatable()` skip this subtree, a row a hike, when nothing it draws
    /// from has changed.
    ///
    /// The closures are left out: they are new on each pass, and everything they
    /// write to is reached through a property wrapper whose storage outlives any
    /// one copy of the sheet, so an older one does what a newer one does. The
    /// controllers are the same instances every time, and their contents are
    /// observed here.
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.searchText == rhs.searchText
            && lhs.isSearchFocused == rhs.isSearchFocused
            && lhs.isCompact == rhs.isCompact
            && lhs.selectedHike === rhs.selectedHike
            && lhs.completer === rhs.completer
            && lhs.recorder === rhs.recorder
            && lhs.walkSession === rhs.walkSession
            && lhs.community === rhs.community
            && lhs.review === rhs.review
            && lhs.settings === rhs.settings
            && lhs.history === rhs.history
    }

    var body: some View {
        // Results show only while the field is focused, so an unfocused pass
        // ranks nothing, and a focused one reuses the last ranking unless the
        // query or the hikes changed.
        let matchingHikes = isSearchFocused ? hikeSearch.rankedHikes(matching: searchText, in: hikes) : []
        // A focused field with something typed in it is a search whether or not
        // anything has matched yet, or the sheet flips back to the hikes list
        // between keystrokes.
        let hasQuery = !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let isSearching = isSearchFocused && hasQuery
        // From the pending hike, so the wording names the row that was swiped.
        let prompt = pendingDeletion.map(HikeDeletionPrompt.init(hike:))

        return Group {
            if isCompact {
                Spacer()
            } else if isSearching {
                suggestionsList(matchingHikes: matchingHikes)
                    .padding(.top, 12)
            } else {
                hikesSection
                    .padding(.top, 12)
            }
        }
        .onChange(of: isSearchFocused) { _, focused in
            // Holding a ranking would keep every matched hike alive behind a
            // search nobody is running.
            if !focused { hikeSearch.clear() }
        }
        // On the first pass too, so an existing hiker never sees the two tips
        // about making a hike.
        .onChange(of: CreationTipsAudience.holdsAHike(hikes), initial: true) { _, holdsAHike in
            tips?.libraryDidLoad(holdsAHike: holdsAHike)
        }
        // Out here rather than in `hikesSection`, so a detent change or a search
        // focus mid-swipe cannot take the dialog down with the list.
        .confirmationDialog(
            prompt?.title ?? "",
            isPresented: $pendingDeletion.isPresent(),
            titleVisibility: .visible,
            presenting: pendingDeletion
        ) { hike in
            Button(prompt?.confirmTitle ?? "", role: .destructive) {
                onDelete(hike, hikes)
            }
            // Above Cancel: the way out of this dialog that keeps the record
            // names the request needs.
            if hike.communitySubmissionID != nil {
                Button("Ask for Removal First") { onWithdraw(hike) }
            }
            Button("Cancel", role: .cancel) { /* intentionally empty */ }
        } message: { _ in
            Text(prompt?.message ?? "")
        }
    }
}

// MARK: - Hikes list

private extension MapSheetHikes {
    var hikesSection: some View {
        // A fetch, so read once for the pass and handed to the sort bar and to
        // the rows, and not at all while neither is drawn.
        let positions = community.isBrowsing || history.isOn ? [:] : HikeListOrder.positions(of: hikes)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                listHeading
                hikeActions
            }
            .padding(.horizontal)

            if community.hasTransport {
                CommunityTabTipView()
            }

            if community.isBrowsing {
                // The community half has only a hand-made order, so the bar is
                // just the way back out of it.
                communityReorderBar
            } else {
                sortBar(isCustom: !positions.isEmpty)
            }

            selectedList(positions: positions)
        }
    }

    /// The switch between the two lists, or a plain title on a launch that has
    /// no community: see ``CommunityBrowser/hasTransport``.
    @ViewBuilder var listHeading: some View {
        if community.hasTransport {
            listPicker
        } else {
            Text("Hikes")
                .font(.title2.bold())
                .foregroundStyle(.primary)
                .accessibilityAddTraits(.isHeader)
            Spacer()
        }
    }

    /// Whichever of the two the picker has selected. Two `List`s rather than two
    /// sections of one, so neither sits under a library that only gets longer.
    @ViewBuilder
    func selectedList(positions: [UUID: Int]) -> some View {
        if community.isBrowsing {
            communityList
        } else if history.isOn {
            historyList
        } else {
            hikesList(positions: positions)
        }
    }

    /// GPX import, whether or not there are hikes. Recording and making a trail
    /// are on the map: see ``MapTrailDraftControlsView``.
    var hikeActions: some View {
        importButton
            .font(.title3)
            .buttonStyle(.plain)
    }

    /// Says how the list is ordered and offers the others, with *History* at the
    /// other end. While that is on, the order gives way to *Totals*.
    ///
    /// - Parameter isCustom: Whether a hand-made order is in force, as
    ///   ``hikesSection`` read it for this pass.
    @ViewBuilder
    func sortBar(isCustom: Bool) -> some View {
        GlassStack {
            sortBarContent(isCustom: isCustom)
        }
        .padding(.horizontal)
    }

    func sortBarContent(isCustom: Bool) -> some View {
        HStack(spacing: 8) {
            if editMode == .active {
                // The only way out of reorder mode, in which a row's tap belongs to
                // the list and opens nothing.
                DoneReorderingButton(identifier: "hike-order-done-button") {
                    editMode = .inactive
                }
            } else if history.isOn {
                totalsButton
            } else {
                sortMenu(isCustom: isCustom)
            }
            Spacer(minLength: 0)
            if editMode != .active {
                historyToggle
            }
        }
    }

    func sortMenu(isCustom: Bool) -> some View {
        // The hand-made order is never offered: a hiker makes it by dragging.
        SortMenu(
            options: HikeListSort.menuOrder.map { SortMenuOption(value: $0, title: $0.title, symbol: $0.symbol) },
            selection: sortSelection(isCustom: isCustom),
            title: isCustom ? String(localized: "Your Order") : sort.title,
            label: "Sort hikes",
            value: isCustom ? String(localized: "Your order") : sort.title,
            identifier: "hike-order-button"
        )
        // See `SortMenu+Equatable.swift`.
        .equatable()
        // On the menu, not on the `Picker` inside it: see ``SortMenu``.
        .sensoryFeedback(HapticMoment.choiceChanged.feedback, trigger: sort)
    }

    /// Picking an order also gives up a hand-made one.
    ///
    /// `nil` while a hand-made order is in force, because a picker may ignore a
    /// choice of the value it already holds: with nothing ticked, every entry is
    /// a change and so a way back. The getter answers from the pass's own
    /// reading, since a `Binding` reads it as it is built.
    func sortSelection(isCustom: Bool) -> Binding<HikeListSort?> {
        Binding(
            get: { isCustom ? nil : sort },
            set: { chosen in
                guard let chosen else { return }
                if HikeListOrder.isCustom(hikes) { HikeListOrder.reset(hikes) }
                settings.setHikeListSort(chosen.rawValue)
                orderRevision += 1
            }
        )
    }

    var sort: HikeListSort { HikeListSort(rawValue: sortID) ?? .newest }

    var importButton: some View {
        Button {
            onImport()
        } label: {
            Image(systemName: "square.and.arrow.down")
                .foregroundStyle(.tint)
                .frame(width: Self.actionGlyphSize, height: Self.actionGlyphSize)
                .glassSurface(.regular.interactive(), in: .circle)
                .minimumTapTarget()
        }
        .accessibilityLabel("Import GPX file")
        .accessibilityIdentifier("import-gpx-button")
    }

    /// The hiker's own hikes. The published ones are ``communityList``.
    ///
    /// - Parameter positions: Where the hiker has placed each hike, as
    ///   ``hikesSection`` read it for this pass.
    func hikesList(positions: [UUID: Int]) -> some View {
        // Once per pass: inside the `ForEach` it would be asked per row.
        let activeID = activeHikeID
        // `orderRevision` is read for its effect rather than its value.
        let arranged = orderRevision >= 0
            ? HikeListOrder.arrange(hikes, activeHikeID: activeID, sort: sort, positions: positions)
            : hikes

        return List {
            if hikes.isEmpty {
                emptyState
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            } else {
                ForEach(arranged) { hike in
                    hikeRow(hike)
                        // The hike under way is pinned above the list.
                        .moveDisabled(hike.id == activeID)
                        // Not a long-press gesture of our own: the row is a
                        // `Button`, which such a press also fires, pushing the
                        // hike. The platform's menu suppresses it.
                        .contextMenu {
                            Button {
                                withAnimation { editMode = .active }
                            } label: {
                                Label("Reorder Hikes", systemImage: "arrow.up.arrow.down")
                            }
                        }
                }
                .onMove { offsets, destination in
                    // On the drop and not the drag, as `moveCommunity(_:from:to:)`
                    // says.
                    HapticMoment.rowMoved.play()
                    HikeListOrder.move(arranged, from: offsets, to: destination)
                    orderRevision += 1
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .fitsSidePanel(clearance: MapSidePanelLayout.listClearance)
        .environment(\.editMode, $editMode)
        // Hilliest checks its cached relief when this task starts, and then
        // only for a hike whose line may have been written, never on every
        // save: see `HikeListMetrics+Observation.swift`. At `.utility`, which
        // the measuring inherits, so it does not compete with taps.
        .task(id: TaskKey(sort: sort, hikeIDs: hikes.map(\.id)), priority: .utility) {
            await HikeListMetrics.observeElevation(in: hikes, sortedBy: sort, container: modelContext.container) {
                orderRevision += 1
            }
        }
    }

    /// What restarts the elevation fill when it changes. No route in it, or a
    /// tint slider would compare routes in body evaluation.
    private struct TaskKey: Equatable {
        let sort: HikeListSort
        let hikeIDs: [UUID]
    }

    /// The hike being recorded or walked right now. Derived from the row's
    /// activity, so the row that says *Recording* and the row on top are the
    /// same one.
    var activeHikeID: UUID? {
        activeHike?.id
    }

    var activeHike: Hike? {
        hikes.first { activity(for: $0) != nil }
    }

    func hikeRow(_ hike: Hike) -> some View {
        Button {
            onOpen(hike)
        } label: {
            HikeRow(
                hike: hike,
                isSelected: hike.id == selectedHikeID,
                activity: activity(for: hike)
            )
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        // The tint needs an opaque surface under it: straight over the sheet's
        // glass it is a share of whatever map tile is underneath, and often
        // shows as nothing.
        .listRowBackground(
            Color.contentSurface
                .overlay(hike.tintOpaque.opacity(Self.selectedHikeHighlightOpacity))
                // One view, because a `Color.clear` in the other branch would need
                // `AnyView`.
                .opacity(hike.id == selectedHikeID ? 1 : 0)
        )
        .swipeActions(edge: .trailing) {
            if canDeleteFromLibrary(hike) {
                // Asks first: a hike's photographs have no second copy anywhere.
                Button(role: .destructive) {
                    pendingDeletion = hike
                } label: {
                    Label("Delete", systemImage: "trash")
                }
            }
        }
    }

    var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "map")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text("No hikes yet")
                .font(.headline)
            // The two on the map first, which this sentence has to point away
            // from the sheet to find.
            #if os(iOS)
            Text("Tap \(recordIcon) on the map to record a hike, or \(makerIcon) to draw a trail.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                // The glyphs speak nothing, so the label names the buttons.
                .accessibilityLabel(
                    """
                        Tap the Record a hike button on the map to record a hike, or the Make a trail button to \
                        draw a trail.
                        """
                )
            #endif
            Text("Have a GPX file? Tap \(importIcon) to import it.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .accessibilityLabel("Have a GPX file? Tap the Import GPX file button to import it.")
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.top, 8)
    }

    // `Text` values rather than strings, so each icon keeps its own color
    // inside the sentence.
    var importIcon: Text {
        Text(Image(systemName: "square.and.arrow.down")).foregroundStyle(.tint)
    }

    #if os(iOS)
    var recordIcon: Text {
        Text(Image(systemName: MapTrailDraftControlsView.recordSymbolName)).foregroundStyle(.red)
    }

    var makerIcon: Text {
        // Primary, as the map's own button draws it.
        Text(Image(systemName: MapTrailDraftControlsView.symbolName)).foregroundStyle(.primary)
    }
    #endif
}

// MARK: - The hike under way, over the community's

extension MapSheetHikes {
    /// The hike under way, pinned above the published hikes too, so a hiker
    /// looking for the next trail is one tap from the controls that end this
    /// one.
    @ViewBuilder var activeHikeSection: some View {
        if let hike = activeHike {
            Section {
                hikeRow(hike)
                    .moveDisabled(true)
            }
        }
    }
}

// MARK: - Search results

private extension MapSheetHikes {
    /// Suggestions while typing: the hiker's hikes first, then MapKit's places.
    func suggestionsList(matchingHikes: [Hike]) -> some View {
        // Once for the pass, not once per community row.
        let imported = importedHikes
        return List {
            Group {
                hikeSuggestionsSection(matchingHikes: matchingHikes)
                communitySuggestionsSection(imported: imported)
                mapSuggestionsSection(matchingHikes: matchingHikes)
                mapSearchFallback(matchingHikes: matchingHikes)
                nearbySuggestionsSection(imported: imported)
            }
            // On the panel's glass as well as the sheet's.
            .listRowBackground(Color.clear)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .fitsSidePanel(clearance: MapSidePanelLayout.listClearance)
    }

    /// What the list offers while the query has matched nothing: the search
    /// Return would do. An offer rather than "no results", because MapKit's
    /// completions arrive a moment after the keystroke. *Near Here* below answers
    /// another question, so it does not stand in for a match.
    @ViewBuilder
    func mapSearchFallback(matchingHikes: [Hike]) -> some View {
        if matchingHikes.isEmpty,
           completer.suggestions.isEmpty,
           community.matchingListings.isEmpty {
            Section {
                Button {
                    onSubmitQuery()
                } label: {
                    PlaceSearchRow(
                        systemImage: "magnifyingglass",
                        title: String(localized: "Search Maps for “\(searchText)”"),
                        subtitle: "",
                        glyphFont: .title3
                    )
                    .accessibilityIdentifier("map-search-fallback")
                }
                .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder
    func hikeSuggestionsSection(matchingHikes: [Hike]) -> some View {
        if !matchingHikes.isEmpty {
            Section("Your Hikes") {
                ForEach(matchingHikes) { hike in
                    Button { onSelectResult(hike) } label: {
                        HikeRow(
                            hike: hike,
                            isSelected: hike.id == selectedHikeID,
                            activity: activity(for: hike)
                        )
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder
    func mapSuggestionsSection(matchingHikes: [Hike]) -> some View {
        if !completer.suggestions.isEmpty {
            Section {
                ForEach(completer.suggestions, id: \.self) { suggestion in
                    Button { onSelectCompletion(suggestion) } label: {
                        suggestionRow(for: suggestion)
                    }
                    .buttonStyle(.plain)
                }
            } header: {
                if !matchingHikes.isEmpty || !community.matchingListings.isEmpty { Text("Maps") }
            }
        }
    }

    func suggestionRow(for suggestion: MKLocalSearchCompletion) -> some View {
        PlaceSearchRow(
            systemImage: "mappin.circle.fill",
            title: suggestion.title,
            subtitle: suggestion.subtitle,
            glyphFont: .title3
        )
    }
}

// MARK: - Recording and walk state

private extension MapSheetHikes {
    /// What is under way on `hike`, for its row's badge. The rule is
    /// ``HikeRowActivity``'s.
    func activity(for hike: Hike) -> HikeRowActivity? {
        HikeRowActivity(hike, recorder: recorder, walk: walkSession)
    }

    /// Whether this row gets a Delete swipe. Not the rule its *Recording* badge
    /// goes by: see ``Hike/canBeDeletedFromLibrary(currentHikeID:)``.
    func canDeleteFromLibrary(_ hike: Hike) -> Bool {
        hike.canBeDeletedFromLibrary(currentHikeID: recorder.currentHike?.id)
    }
}
