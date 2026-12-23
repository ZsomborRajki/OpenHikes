//
//  WalkStartedPill.swift
//  OpenHikes
//
//  The pill at the top of the map that says a hike has started. A walk begins
//  on its own (``PendingWalkStart``), so the start is said where it is seen
//  at every detent: which trail, a tap to open it, and an *x*.
//
//  It stands where the caption under *Search this area* does
//  (``MapAreaSearchView``), dropped past the weather badge: the badge is
//  another hierarchy's overlay, so there is nothing to anchor against.
//
//  A view of its own so that reading ``TrailWalkSession/startNotice`` is not
//  charged to `OpenHikesView`'s body.
//

import OpenHikesShared
import SwiftUI

struct WalkStartedPill: View {
    /// The gap the caption under *Search this area* keeps from the weather
    /// badge.
    private static let badgeSpacing: CGFloat = 6
    /// So a long title wraps rather than reaching the compass or the badge.
    private static let sideMargin: CGFloat = 16
    private static let leadingPadding: CGFloat = 14
    private static let contentSpacing: CGFloat = 4
    /// Half the tap target: one line of text is a capsule, and two are a
    /// rounded rectangle rather than a stadium.
    private static let cornerRadius = AccessibilityMetrics.minimumTapTarget / 2

    let session: TrailWalkSession
    /// The side panel moves the badge, and so this, off the map's leading edge.
    let usesSidePanel: Bool
    /// The appearance the map under the pill keeps its chrome in,
    /// ``MapBase/chrome``. Without it, dark mode would draw dark glass over
    /// light tiles.
    let chrome: MapChrome
    let onOpen: (UUID) -> Void

    var body: some View {
        VStack {
            if let notice = session.startNotice {
                pill(for: notice)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.snappy, value: session.startNotice)
        .padding(.top, Self.topPadding)
        .padding(.horizontal, Self.sideMargin)
        .padding(.leading, usesSidePanel ? MapSidePanelLayout.mapInset : 0)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    /// Past the bottom of the weather badge, inside the safe area as the badge
    /// is.
    private static let topPadding =
        WeatherBadge.topPadding + AccessibilityMetrics.minimumTapTarget + badgeSpacing

    private func pill(for notice: TrailWalkStartNotice) -> some View {
        HStack(spacing: Self.contentSpacing) {
            Button {
                onOpen(notice.hikeID)
            } label: {
                Label {
                    Text("Hike started on \(notice.title)")
                        .lineLimit(2)
                        .foregroundStyle(.primary)
                } icon: {
                    Image(systemName: "figure.hiking")
                        .foregroundStyle(.tint)
                }
                .font(.subheadline)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens the trail, where the hike can be paused or ended.")
            .accessibilityIdentifier("walk-started-pill")

            RoleButton(.close, isIconOnly: true) {
                session.dismissStartNotice()
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .frame(
                width: AccessibilityMetrics.minimumTapTarget,
                height: AccessibilityMetrics.minimumTapTarget
            )
            .contentShape(.rect)
            .accessibilityIdentifier("walk-started-pill-dismiss")
        }
        .padding(.leading, Self.leadingPadding)
        .frame(minHeight: AccessibilityMetrics.minimumTapTarget)
        .glassSurface(.regular.interactive(), in: .rect(cornerRadius: Self.cornerRadius))
        // Around the glass as well as the contents, as the weather badge's.
        .transformEnvironment(\.colorScheme) { scheme in
            if let kept = chrome.colorScheme { scheme = kept }
        }
    }
}
