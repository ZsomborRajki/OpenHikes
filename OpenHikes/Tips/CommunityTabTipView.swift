//
//  CommunityTabTipView.swift
//  OpenHikes
//
//  The *Community* tab's first-run tip, under the picker it is about. It has
//  no arrow and names the tab instead, because the middle of a segmented
//  control, where an arrow would point, is the line between its two segments.
//
//  A view, so that the group is read here rather than in ``MapSheetHikes``:
//  see *Render isolation, in practice* in `AGENTS.md`.
//

import SwiftUI
import TipKit

struct CommunityTabTipView: View {
    @Environment(\.appTips) private var tips

    var body: some View {
        if let tip = tips?.main.currentTip as? CommunityTabTip {
            TipView(tip)
                .padding(.horizontal)
        }
    }
}
