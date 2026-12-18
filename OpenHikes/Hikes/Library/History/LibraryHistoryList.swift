//
//  LibraryHistoryList.swift
//  OpenHikes
//
//  The library's list while *History* is on: the hiker's activities, newest
//  first, under a header a month — see `LibraryHistory.swift` for what is
//  listed and `ShownHistory.swift` for when it is read.
//
//  A view of its own, and not more of ``MapSheetHikes``, so that the history
//  landing, its failure and the hiker's calendar are read here: the library's
//  body is the costliest in the app, and it reads only whether the switch is
//  on.
//
//  ## What a row opens
//
//  The screen the activity already has. A walk along a saved trail opens its
//  summary, with the trail selected under it so *Show on Map* has a line to
//  draw on, and a recording or a timed file opens the hike. Both are pushed
//  over this list, so *Back* returns to it.
//
//  ## What is drawn
//
//  The rows the list can draw (``LibraryHistory/months(drawing:)``): a walk
//  whose trail the library does not hold yet is drawn from its own figures,
//  and opens its summary, which says what it can of a walk with no line. A
//  row whose hike has gone since the read is left out, and if that leaves
//  nothing, the list says what an empty history says, never a month with no
//  rows under it.
//
//  ## What is not here
//
//  No order to pick and none to drag, since a history is by date, and no
//  swipe: deleting a row here would delete a hike from a list that does not
//  look like the library.
//

import OpenHikesData
import SwiftData
import SwiftUI

struct LibraryHistoryList<Pinned: View>: View {
    /// Above whatever stands in the rows' place: the wait, a failed read or
    /// a library nothing counts in yet.
    private static var noticeTopPadding: CGFloat { 8 }

    let shown: ShownHistory
    /// The library as the list above read it, for each row's hike as it is
    /// now: its name, its colour and its line.
    let hikes: [Hike]
    let onOpenHike: (Hike) -> Void
    /// A walk's row tapped, with the trail it was along, or `nil` for a
    /// walk whose trail the library does not hold.
    let onOpenWalk: (HikeWalk, Hike?) -> Void
    /// What stands above the months: the hike under way, as the library's
    /// own list and the community's pin it.
    let pinned: Pinned

    @Environment(\.modelContext) private var modelContext
    @Environment(\.calendar) private var calendar
    @Environment(\.timeZone) private var timeZone
    @Environment(\.locale) private var locale
    /// Bumped by *Try Again*, which starts the follow, and its read, again.
    @State private var attempt = 0

    private struct ReadRequest: Hashable {
        let attempt: Int
        let calendar: Calendar

        init(attempt: Int, calendar: Calendar, timeZone: TimeZone) {
            self.attempt = attempt
            var calendar = calendar
            calendar.timeZone = timeZone
            self.calendar = calendar
        }
    }

    init(
        shown: ShownHistory,
        hikes: [Hike],
        onOpenHike: @escaping (Hike) -> Void,
        onOpenWalk: @escaping (HikeWalk, Hike?) -> Void,
        @ViewBuilder pinned: () -> Pinned
    ) {
        self.shown = shown
        self.hikes = hikes
        self.onOpenHike = onOpenHike
        self.onOpenWalk = onOpenWalk
        self.pinned = pinned()
    }

    var body: some View {
        let request = ReadRequest(attempt: attempt, calendar: calendar, timeZone: timeZone)
        List {
            pinned
            if let history = shown.history {
                months(of: history)
            } else if shown.couldNotRead {
                notice { LibraryHistoryFailure { attempt += 1 } }
            } else {
                notice {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .accessibilityIdentifier("library-history-loading")
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        // What the side panel stands as tall as — see ``SidePanelFit``.
        .fitsSidePanel(clearance: MapSidePanelLayout.listClearance)
        .task(id: request) { await shown.follow(in: modelContext.container, calendar: request.calendar) }
    }

    /// A month a section, of the rows the list can draw, or what an empty
    /// history says when there are none. Each row's hike is looked up once
    /// a pass.
    @ViewBuilder
    private func months(of history: LibraryHistory) -> some View {
        let byID = [UUID: Hike](hikes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let months = history.months(drawing: Set(byID.keys))
        if months.isEmpty {
            notice { LibraryHistoryEmpty() }
        }
        ForEach(months) { month in
            Section {
                ForEach(month.entries) { entry in
                    row(entry, of: byID[entry.hikeID], in: history.calendar)
                }
            } header: {
                HStack(spacing: 8) {
                    Text(verbatim: history.name(of: month, locale: locale))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 0)
                }
                .textCase(nil)
            }
        }
    }

    private func row(_ entry: LibraryHistory.Entry, of hike: Hike?, in calendar: Calendar) -> some View {
        Button {
            open(entry, of: hike)
        } label: {
            LibraryHistoryRow(entry: entry, hike: hike, calendar: calendar)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        // Clear rows, as the library's other two lists have them: on
        // ``MapSidePanel``, which is no presentation, a plain list's rows
        // are otherwise white cards beside the map.
        .listRowBackground(Color.clear)
    }

    private func notice(@ViewBuilder _ content: () -> some View) -> some View {
        content()
            .padding(.top, Self.noticeTopPadding)
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
    }

    /// Opens what the row is: the hike, or the walk's summary. The walk is
    /// fetched here, where the context is, and a walk deleted since the read
    /// opens nothing.
    private func open(_ entry: LibraryHistory.Entry, of hike: Hike?) {
        guard let walkID = entry.walk?.id else {
            if let hike { onOpenHike(hike) }
            return
        }
        let descriptor = FetchDescriptor<HikeWalk>(predicate: #Predicate { $0.id == walkID })
        guard let walk = try? modelContext.fetch(descriptor).first else { return }
        onOpenWalk(walk, hike)
    }
}

/// A library in which nothing counts as walked yet, in *Totals*' own words
/// for it.
private struct LibraryHistoryEmpty: View {
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "clock.arrow.circlepath")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text("No hikes yet")
                .font(.headline)
            LibraryTotalsCountingNote()
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("library-history-empty")
    }
}

/// A read that failed, which is not an empty history.
private struct LibraryHistoryFailure: View {
    let onRetry: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text("Couldn’t Load Your History")
                .font(.headline)
            Text("Your library couldn’t be read just now.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Button("Try Again", action: onRetry)
                .glassButtonStyle()
                .accessibilityIdentifier("library-history-retry")
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
    }
}
