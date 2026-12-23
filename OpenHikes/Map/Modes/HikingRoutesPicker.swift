//
//  HikingRoutesPicker.swift
//  OpenHikes
//
//  *Hiking Routes*: the switch as two pictures of the same ground, one clean
//  and one with the marked routes over it.
//
//  *Map Modes* is its only place. On the hike's own *On the Map* card a choice
//  would read as that hike's, and this one is every map's on every device.
//
//  The pictures are fixed: a live one would show nothing where no route is
//  marked. Both are OpenStreetMap's map of the same ground, so *Map Modes*
//  credits OpenStreetMap for them whatever is chosen.
//
//  The caption credits OpenStreetMap for the routes and Waymarked Trails for
//  the look (``HikingRoutesStyle``). It is the one place the app says where the
//  look came from, and it stays while the look does.
//

import SwiftUI

struct HikingRoutesPicker: View {
    @Binding var showsHikingRoutes: Bool

    private static let cardSpacing: CGFloat = 24
    private static let horizontalMargin: CGFloat = 16

    var body: some View {
        VStack(spacing: 10) {
            // One above the other where the two are wider than the sheet, as at an
            // accessibility text size: a row that does not fit widens everything
            // stacked with it past the screen's edges.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: Self.cardSpacing) { options }
                VStack(spacing: Self.cardSpacing) { options }
            }

            Text("Marked trails from OpenStreetMap, drawn over any map in the style of Waymarked Trails.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, Self.horizontalMargin)
        }
        .frame(maxWidth: .infinity)
        .padding(.bottom, 12)
    }

    @ViewBuilder private var options: some View {
        HikingRoutesOption(
            title: Text("Clean Map"),
            image: .mapModesCleanMap,
            isSelected: !showsHikingRoutes,
            identifier: "hiking-routes-off"
        ) { showsHikingRoutes = false }
        HikingRoutesOption(
            title: Text("Hiking Routes"),
            image: .mapModesHikingRoutes,
            isSelected: showsHikingRoutes,
            identifier: "hiking-routes-on"
        ) { showsHikingRoutes = true }
    }
}

private struct HikingRoutesOption: View {
    let title: Text
    let image: ImageResource
    let isSelected: Bool
    let identifier: String
    let action: () -> Void

    /// The map cards' side, so the two rows stand at one size.
    @ScaledMetric(relativeTo: .caption) private var side = MapModeThumbnailFrame.side

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(image)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
                    .frame(width: side, height: side)
                    .accessibilityHidden(true)
                    .modifier(MapModeThumbnailFrame(isSelected: isSelected))
                title
                    .font(.caption.weight(isSelected ? .semibold : .regular))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
            }
            .frame(width: MapModeThumbnailFrame.width(around: side))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier(identifier)
    }
}
