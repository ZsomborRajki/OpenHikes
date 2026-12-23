//
//  LibraryHistoryList.swift
//  OpenHikes
//
//  The library's list while *History* is on. A view of its own, so that the
//  history landing, its failure and the hiker's calendar are read here and not
//  by ``MapSheetHikes``, the costliest body in the app.
//
//  No order to pick and none to drag, since a history is by date. And no swipe:
//  deleting a row would delete a hike from a list that does not look like the
//  library.
//

import OpenHikesData
import SwiftData
import SwiftUI

struct LibraryHistoryList<Pinned: View>: View {
    /// Above whatever stands in the rows' place.
    private static var noticeTopPadding: CGFloat { 8 }

    let shown: ShownLibrary<LibraryHistory>
    /// Each row's hike as it is now: its name, its color and its line.
    let hikes: [Hike]
    let onOpenHike: (Hike) -> Void
    /// The trail is `nil` for a walk whose trail the library does not hold.
    let onOpenWalk: (HikeWalk, Hike?) -> Void
    /// What stands above the months: the hike under way.
    let pinned: Pinned

    @Environment(\.modelContext) private var modelContext
    @Environment(\.calendar) private var calendar
    @Environment(\.timeZone) private var timeZone
    @Environment(\.locale) private var locale
    /// Bumped by *Try Again*, which starts the follow, and its read, again.
    @State private var attempt = 0

    init(
        shown: ShownLibrary<LibraryHistory>,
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
        let request = LibraryReadRequest(attempt: attempt, calendar: calendar, timeZone: timeZone)
        List {
            pinned
            if let history = shown.value {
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
        .fitsSidePanel(clearance: MapSidePanelLayout.listClearance)
        .task(id: request) {
            await shown.follow(in: modelContext.container, calendar: request.calendar, reading: LibraryHistory.read)
        }
    }

    /// Each row's hike is looked up once a pass.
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
        // On ``MapSidePanel``, which is no presentation, a plain list's rows
        // are otherwise white cards beside the map.
        .listRowBackground(Color.clear)
    }

    private func notice(@ViewBuilder _ content: () -> some View) -> some View {
        content()
            .padding(.top, Self.noticeTopPadding)
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
    }

    /// Fetched here, where the context is. A walk deleted since the read opens
    /// nothing.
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

/// A library in which nothing counts as walked yet.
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
