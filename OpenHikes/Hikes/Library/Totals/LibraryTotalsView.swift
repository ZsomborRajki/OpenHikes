//
//  LibraryTotalsView.swift
//  OpenHikes
//
//  *Totals*: how far the hiker has walked this year, against last year, and in
//  all. ``LibraryTotals`` has what counts, and ``ShownLibrary`` when it is
//  summed again. No figure is stored, because summing the library on open is
//  cheaper than keeping a second copy of each in step with it.
//

import OpenHikesData
import SwiftData
import SwiftUI

struct LibraryTotalsView: View {
    /// Above whatever stands in the figures' place.
    private static let noticeTopPadding: CGFloat = 40

    /// Opens the hike that holds a record.
    var onOpenHike: (Hike) -> Void = { _ in /* no-op default */ }

    @Environment(\.modelContext) private var modelContext
    @Environment(\.calendar) private var calendar
    @Environment(\.timeZone) private var timeZone
    @State private var shown = ShownLibrary<LibraryTotals>()
    /// Bumped by *Try Again*, which starts the follow, and its sum, again.
    @State private var attempt = 0

    var body: some View {
        let request = LibraryReadRequest(attempt: attempt, calendar: calendar, timeZone: timeZone)
        ScrollView {
            if let totals = shown.value, totals.allTime.outings > 0 {
                LibraryTotalsContent(totals: totals, onOpenHike: open)
                    .padding()
            } else if shown.value != nil {
                LibraryTotalsEmpty()
                    .padding(.top, Self.noticeTopPadding)
            } else if shown.couldNotRead {
                ContentUnavailableView {
                    Label("Couldn’t Add Up Your Hikes", systemImage: "exclamationmark.triangle")
                } description: {
                    Text("Your library couldn’t be read just now.")
                } actions: {
                    Button("Try Again") { attempt += 1 }
                        .glassButtonStyle()
                        .accessibilityIdentifier("library-totals-retry")
                }
                .padding(.top, Self.noticeTopPadding)
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .padding(.top, Self.noticeTopPadding)
            }
        }
        .fitsSidePanel()
        .navigationTitle("Totals")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task(id: request) {
            await shown.follow(in: modelContext.container, calendar: request.calendar, reading: LibraryTotals.read)
        }
    }

    /// Fetched here, where the context is. A hike deleted since the figures
    /// were summed opens nothing.
    private func open(_ hikeID: UUID) {
        let descriptor = FetchDescriptor<Hike>(predicate: #Predicate { $0.id == hikeID })
        guard let hike = try? modelContext.fetch(descriptor).first else { return }
        onOpenHike(hike)
    }
}

/// The figures, once there are some.
private struct LibraryTotalsContent: View {
    private static let footnoteSpacing: CGFloat = 8

    let totals: LibraryTotals
    let onOpenHike: (UUID) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: TotalsMetrics.sectionSpacing) {
            section(Text(verbatim: totals.yearName), isProminent: true) {
                TotalsDistanceCard(totals: totals)
                TotalsYearTiles(totals: totals)
            }
            if let highlight = TotalsDistanceHighlight(totals: totals) {
                section(Text("Highlights")) {
                    TotalsHighlightCard(
                        highlight: highlight,
                        yearName: totals.yearName,
                        previousYearName: totals.previousYearName
                    )
                }
            }
            section(Text("All Time")) {
                TotalsAllTimeCard(figures: totals.allTime)
            }
            if totals.longest != nil {
                section(Text("Records")) {
                    TotalsRecordsCard(totals: totals, onOpenHike: onOpenHike)
                }
            }
            VStack(alignment: .leading, spacing: Self.footnoteSpacing) {
                LibraryTotalsCountingNote()
                if totals.allTime.outingsWithoutClimb > 0 {
                    Text("""
                    Climb, Highest and Steepest leave out activities along trails \
                    that have changed since you hiked them.
                    """)
                }
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
    }

    private func section(
        _ title: Text,
        isProminent: Bool = false,
        @ViewBuilder content: () -> some View
    ) -> some View {
        VStack(alignment: .leading, spacing: TotalsMetrics.cardSpacing) {
            TotalsSectionHeading(title: title, isProminent: isProminent)
            content()
        }
    }
}

/// What counts as walked, in the one place it is worded.
struct LibraryTotalsCountingNote: View {
    var body: some View {
        Text("""
        Recordings, GPX files with times and hikes along saved trails count. \
        A trail you drew or saved counts once you hike it.
        """)
    }
}

/// A library in which nothing counts yet.
private struct LibraryTotalsEmpty: View {
    var body: some View {
        ContentUnavailableView {
            Label("No hikes yet", systemImage: "chart.bar.xaxis")
        } description: {
            LibraryTotalsCountingNote()
        }
    }
}
