//
//  MapSheetHistorySection.swift
//  OpenHikes
//
//  The *History* button under the library's picker, and the list it turns
//  the library's into.
//
//  ## A switch on the list, not a screen and not a tab
//
//  The owner's decision. The button stands where *Totals* stood, so the
//  sheet gains no row and no control, and while it is on the list under it
//  is the hiker's activities, newest first (``LibraryHistoryList``). Off
//  again, the hikes are back. A screen pushed for it would have been one
//  more level to come back from, and a third segment in the picker does not
//  fit beside the import button in most of the app's languages.
//
//  While it is on, the order's capsule gives way to *Totals*. A history is
//  by date, so there is no order to offer, and *Totals* is about exactly
//  these rows: the figures and the list count the same activities
//  (`LibraryHistory.swift`).
//
//  It is not offered under *Community*, whose bar is its own, nor while the
//  hikes are being dragged into an order, and it is off at every launch
//  (``ShownHistory``).
//
//  Its own file for the reason the community's section has one:
//  `MapSheetHikes.swift` is at the length the linter allows.
//

import OpenHikesData
import OpenHikesShared
import SwiftUI

extension MapSheetHikes {
    /// The switch: tinted and selected while the list is the history.
    ///
    /// Filled with the tint while on, as the hike screen's *Follow* tile is,
    /// because a list that has changed under a button needs the button to
    /// say why. A tint alone is colour alone, so it carries `.isSelected`
    /// too.
    var historyToggle: some View {
        let isOn = history.isOn
        return Button {
            // The lists cross-fade. A row does not become another row: a
            // trail walked six times is six rows here and one there.
            withAnimation(.easeInOut(duration: MapSheetHistoryMetrics.fadeSeconds)) {
                history.isOn.toggle()
            }
        } label: {
            Label("History", systemImage: "clock.arrow.circlepath")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(isOn ? AnyShapeStyle(.white) : AnyShapeStyle(.tint))
                .padding(.horizontal, SortMenuMetrics.horizontalPadding)
                .frame(height: SortMenuMetrics.height)
                .glassSurface(.regular.tint(isOn ? .accentColor : nil).interactive(), in: .capsule)
                .minimumTapTarget()
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? [.isSelected] : [])
        .accessibilityIdentifier("library-history-button")
        .sensoryFeedback(HapticMoment.choiceChanged.feedback, trigger: isOn)
    }

    /// *Totals*, where the order's capsule stands while the history is off.
    var totalsButton: some View {
        Button(action: onOpenTotals) {
            Label("Totals", systemImage: "chart.bar.xaxis")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tint)
                .padding(.horizontal, SortMenuMetrics.horizontalPadding)
                .frame(height: SortMenuMetrics.height)
                .glassSurface(.regular.interactive(), in: .capsule)
                .minimumTapTarget()
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("library-totals-button")
    }

    /// The hiker's activities, under the hike being recorded or walked,
    /// which is pinned here as it is above the other two lists: it is the
    /// thing happening, and no activity yet.
    var historyList: some View {
        LibraryHistoryList(
            shown: history.library,
            hikes: hikes,
            onOpenHike: onOpen,
            onOpenWalk: onOpenWalk
        ) {
            activeHikeSection
        }
    }
}

/// The one figure the switch has.
private enum MapSheetHistoryMetrics {
    /// How long the two lists take to change places.
    static let fadeSeconds = 0.2
}
