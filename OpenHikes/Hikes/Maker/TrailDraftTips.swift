//
//  TrailDraftTips.swift
//  OpenHikes
//
//  The gestures the maker's map answers to, taught once.
//
//  A press and hold that drops a pin, a press and hold that moves a stop, and
//  a gray route that looks like scenery rather than a choice: nothing on the
//  screen says any of them, and for a year a paragraph under the stops did,
//  for as long as the maker was up. Apple Maps explains none of its gestures
//  on screen, and a hiker who has drawn one trail has no use for the
//  paragraph on the second. So they are first-run tips — see ``AppTips`` —
//  each gone for good once it is closed or its gesture is used.
//
//  Inline, as every tip in this app is: a popover here would be presented by
//  the permanent sheet. See *First-run tips* in `AGENTS.md`.
//
//  A view of its own, so the tip group and the legs are read here and not in
//  ``TrailDraftView``'s body, which every leg that lands would otherwise
//  rebuild.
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

    /// The tip whose turn it is. The second waits for a gray route to be on
    /// the map: a tip about a choice nobody is being offered would only be a
    /// sentence about nothing.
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
