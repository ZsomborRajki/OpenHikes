//
//  MapSheetHistorySection.swift
//  OpenHikes
//
//  The *History* button under the library's picker, and the list it turns the
//  library's into: the hiker's activities, newest first
//  (``LibraryHistoryList``).
//
//  A switch on the list, by the owner's decision, and neither a pushed screen
//  nor a third segment in the picker, which does not fit beside the import
//  button in most languages. It is off at every launch (``ShownHistory``).
//
//  While it is on, the order's capsule gives way to *Totals*, which counts
//  exactly these rows. It is not offered while the hikes are being dragged into
//  an order.
//

import OpenHikesData
import OpenHikesShared
import SwiftUI

extension MapSheetHikes {
    /// The switch: tinted and selected while the list is the history. A tint alone
    /// is color alone, so it carries `.isSelected` too.
    var historyToggle: some View {
        let isOn = history.isOn
        return Button {
            // The lists cross-fade, because no row of one becomes a row of the other.
            withAnimation(.easeInOut(duration: MapSheetHistoryMetrics.fadeSeconds)) {
                history.isOn.toggle()
            }
        } label: {
            Label("History", systemImage: "clock.arrow.circlepath")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(isOn ? AnyShapeStyle(GlassSurface.inkOnAccent) : AnyShapeStyle(.tint))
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

    /// The hiker's activities, under the hike being recorded or walked, which is
    /// pinned here as above the other two lists.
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

private enum MapSheetHistoryMetrics {
    /// How long the two lists take to change places.
    static let fadeSeconds = 0.2
}
