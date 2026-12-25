//
//  HikeRouteCheckNotice.swift
//  OpenHikes
//
//  What a hike's screen says about a line that still asks for a look, and the
//  way to *Edit Route*, where it is taken. Mirrored with the hike
//  (``RouteEdit``), so an answer on one device closes it on all.
//
//  - **Sections to check**: see ``RouteAssembly``.
//  - **Not on foot**: an end that was a drive or a ride. See
//    ``RouteCarriedEnds``.
//
//  A view of its own, so the column is decoded on this view's passes and the
//  hike's screen reads none of it.
//

import OpenHikesData
import SwiftUI

struct HikeRouteCheckNotice: View {
    let hike: Hike
    let line: ShownLine

    var body: some View {
        if let edit = hike.routeEdit, edit.isOwedALook {
            NavigationLink(value: SheetRoute.routeEdit(hike)) {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Check Route")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        ForEach(RouteCheckWording.noticeLines(for: edit), id: \.self) { line in
                            Text(line.text)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .accessibilityLabel(line.spokenText)
                        }
                    }
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.forward")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
                .padding(.vertical, StatCardMetrics.listPadding)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
                .placeCardGroup()
            }
            .buttonStyle(.plain)
            // Nothing is saved over a line that is owed.
            .disabled(line.isOwed)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("hike-route-check")
        }
    }
}
