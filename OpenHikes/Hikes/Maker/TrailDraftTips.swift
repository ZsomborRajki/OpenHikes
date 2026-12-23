//
//  TrailDraftTips.swift
//  OpenHikes
//
//  The gestures the maker's map answers to, taught once, as first-run tips
//  (``AppTips``): nothing on the screen says that a press and hold drops a
//  pin or moves a stop, or that a gray route is a choice.
//
//  Inline, as every tip in this app is (*First-run tips* in `AGENTS.md`). A
//  view of its own, so that the tip group and the legs are not read in
//  ``TrailDraftView``'s body.
//

import SwiftUI
import TipKit

struct TrailDraftTips: View {
    let draft: TrailDraft

    @Environment(\.appTips) private var tips

    var body: some View {
        // Withheld until there is a line to do any of them to.
        if let tips, draft.canBeSaved {
            tip(of: tips)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
        }
    }

    /// The tip whose turn it is. The second waits for a gray route to be on the
    /// map.
    @ViewBuilder
    private func tip(of tips: AppTips) -> some View {
        let hasChosenAWay = !draft.chosenLegs.isEmpty
        if let stops = tips.maker.currentTip as? MakerMapStopsTip {
            TipView(stops)
                .tipImageStyle(Color.primary)
        } else if let choice = tips.maker.currentTip as? MakerRouteChoiceTip,
                  hasChosenAWay || draft.legs.contains(where: { !$0.alternatives.isEmpty }) {
            TipView(choice)
                .tipImageStyle(Color.primary)
                // Retired by the tap it describes, whichever leg it lands on.
                .onChange(of: hasChosenAWay, initial: true) { _, chosen in
                    if chosen { tips.used(MakerRouteChoiceTip()) }
                }
        }
    }
}
