//
//  PlaceCardList.swift
//  OpenHikes
//
//  The grouped card an Apple Maps place card files its rows in: an optional
//  heading over one rounded list with a hairline between rows. ``StatList`` is
//  a wrapper round it, so a change here lands on every screen that draws one.
//

import SwiftUI

struct PlaceCardList<Content: View>: View {
    /// Drawn over the card as a heading. `nil` for a group whose rows say what
    /// they are.
    var title: String?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                Text(title)
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
            }
            VStack(spacing: 0) {
                // Asked of the resolved subviews, so a row left out behind an
                // `if` leaves no hairline behind.
                Group(subviews: content) { rows in
                    ForEach(rows) { row in
                        if row.id != rows.first?.id {
                            Divider()
                        }
                        row
                    }
                }
            }
            .placeCardGroup()
        }
    }
}

extension View {
    /// The card itself, for content that is not a list of rows. A plain fill,
    /// because glass drawn on glass reads as neither: see `LiquidGlass.swift`.
    func placeCardGroup() -> some View {
        padding(.horizontal, StatCardMetrics.listPadding)
            .background {
                RoundedRectangle(cornerRadius: StatCardMetrics.listCornerRadius)
                    .fill(.quaternary)
            }
    }

    /// The same fill under a grouped `List`'s rows. The system draws its
    /// default cards translucent only in a sheet: on ``MapSidePanel``, which
    /// is no presentation, they are opaque.
    ///
    /// - Parameter isShown: `false` leaves the system's cards, for a list that
    ///   stands on an opaque ground, as *Offline Maps* does in Settings.
    func placeCardRows(_ isShown: Bool = true) -> some View {
        listRowBackground(isShown ? Rectangle().fill(.quaternary) : nil)
    }
}

/// One action row at the foot of a place card, in the accent colour. It is the
/// label of a control given `.buttonStyle(.plain)`, which draws no tint of its
/// own.
struct PlaceCardActionLabel: View {
    let title: String
    let systemImage: String

    var body: some View {
        Label(title, systemImage: systemImage)
            .foregroundStyle(Color.accentColor)
            .frame(maxWidth: .infinity, minHeight: StatCardMetrics.rowMinimumHeight, alignment: .leading)
            // The whole row is the target, not the line of text in it.
            .contentShape(.rect)
    }
}
