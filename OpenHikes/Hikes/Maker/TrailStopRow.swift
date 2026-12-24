//
//  TrailStopRow.swift
//  OpenHikes
//
//  One stop on the route, and the line that joins it to the next.
//
//  The row **leads with its pin**, the numbered dot the map draws there.
//  Under its name is how high it stands and how far along it is
//  (``TrailStopLine``), which tell apart two stops of the same name. A leg
//  with something wrong has its mark at the trailing edge, because the footer
//  can only say what is wrong and not where.
//
//  Each row draws its own half of the dotted line, from its edge to its dot
//  and on to the other edge. Three things make the halves meet:
//
//  - no separators, or a hairline crosses the stem at every join;
//  - no vertical row insets (``TrailStopRowView/rowInsets``), so that the
//    stem reaches the edge;
//  - the padding that gives the row its height is on the *text* column, which
//    the stem is measured against.
//
//  **It reads the drawing itself**, so that a leg or a name landing redraws
//  the rows and not the screen above them.
//

import Algorithms
import Foundation
import OpenHikesData
import SwiftUI

/// The dotted stem that joins one stop to the next, down the middle of what it
/// is given. `nonisolated`, because SwiftUI calls `path(in:)` off the main
/// actor.
nonisolated struct TrailStopConnector: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        return path
    }
}

/// The dot a stop's row leads with: the pin on the map, with the same number.
/// The number is in the background's color, which stands off the tint in light
/// and dark.
struct TrailStopBadge: View {
    let number: Int

    @ScaledMetric(relativeTo: .caption) private var diameter: CGFloat = 22
    /// How far a long number may shrink to fit the dot.
    private static let shrink: CGFloat = 0.7

    var body: some View {
        Text(number, format: .number)
            .font(.caption.weight(.semibold))
            .monospacedDigit()
            .minimumScaleFactor(Self.shrink)
            .foregroundStyle(.background)
            .frame(width: diameter, height: diameter)
            .background(.tint, in: .circle)
    }
}

/// One row of the route, or, for an open start or destination, the field
/// waiting to be filled.
struct TrailStopRowView: View {
    let draft: TrailDraft
    /// Where in ``TrailDraft/slots`` this row sits.
    let position: Int
    /// Moves the stop one row earlier or later, for VoiceOver. `nil` for an
    /// open field.
    var onStep: ((TrailStopStep) -> Void)?
    /// Opens the search sheet on this row.
    var onSearch: () -> Void
    /// The stop whose card is up on the map, if one is. A closure, so it is
    /// read in this row's body and a tap on a pin redraws nothing above the
    /// rows.
    var selectedStop: () -> UUID? = { nil }

    /// As wide as the numbered dot. With the 16-point inset and ``railSpacing``
    /// the text starts at 48, where Apple Maps' directions card starts its
    /// names, measured on a 3× screenshot.
    static let railWidth: CGFloat = 22
    /// Between the rail and the text column.
    static let railSpacing: CGFloat = 10
    private static let dotSize: CGFloat = 11
    static let stemWidth: CGFloat = 2
    static let stemDash: [CGFloat] = [2, 4]
    /// What gives a row its height, on the text column for the reason in the
    /// file header. With one line of body text it makes a 52-point row, Maps'
    /// own, measured on a 3× screenshot.
    static let rowPadding: CGFloat = 16
    /// The same, for a row with a second line. Less, so the line adds 8 points
    /// to the row and not 20, and a route of several stops stays a list with
    /// its end in sight.
    static let detailedRowPadding: CGFloat = 10
    /// Between a heading and the line under it.
    private static let detailSpacing: CGFloat = 2
    /// No vertical inset, so the stems reach the row's edges.
    static let rowInsets = EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16)

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let slots = draft.slots
        let slot = slots.indices.contains(position) ? slots[position] : .open(.end)
        let detail = Self.detail(of: slot, in: draft)
        let isSelected = slot.stopID != nil && slot.stopID == selectedStop()
        Button(action: onSearch) {
            HStack(alignment: .center, spacing: Self.railSpacing) {
                rail(slot, count: slots.count)
                text(slot, detail: detail)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                    .padding(.vertical, detail == nil ? Self.rowPadding : Self.detailedRowPadding)
                Spacer(minLength: 0)
                legMark(slot)
                Self.grabber
            }
            .contentShape(.rect)
            // The stop whose card is up on the map.
            .background {
                if isSelected {
                    RoundedRectangle(cornerRadius: Self.selectionRadius)
                        .fill(.tint.opacity(Self.selectionOpacity))
                        .padding(.horizontal, -Self.selectionOutset)
                        .padding(.vertical, Self.selectionInset)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityValue(spokenDetail(slot))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier(identifier(of: slot))
        .accessibilityHint("Opens a search for somewhere to put this stop")
        .accessibilityActions {
            if let onStep {
                // Only where there is a row to move past.
                let ids = slots.map(\.id)
                if TrailStopSlot.drop(in: ids, stepping: slot.id, .up) != nil {
                    Button("Move Up") { onStep(.up) }
                }
                if TrailStopSlot.drop(in: ids, stepping: slot.id, .down) != nil {
                    Button("Move Down") { onStep(.down) }
                }
            }
        }
    }

    /// An open field is named by where it stands, because a drag can put either
    /// at the top.
    private func identifier(of slot: TrailStopSlot) -> String {
        switch slot {
        case .open: position == 0 ? "trail-draft-open-start" : "trail-draft-open-destination"
        case .point(let index, _): "trail-draft-point-\(index + 1)"
        }
    }

    private static let selectionRadius: CGFloat = 10
    private static let selectionOpacity = 0.14
    /// How far the tint reaches past the row's content either side, and how far
    /// short of its top and bottom it stops, so that two rows' never touch.
    private static let selectionOutset: CGFloat = 8
    private static let selectionInset: CGFloat = 3

    /// The numbered dot, or a hollow circle for an open field, between its
    /// half-stems. `maxHeight: .infinity` on both stems is what makes them meet
    /// the row's edges.
    @ViewBuilder
    private func rail(_ slot: TrailStopSlot, count: Int) -> some View {
        VStack(spacing: 0) {
            TrailStopStem(isDrawn: position > 0)
            if let index = slot.waypointIndex {
                TrailStopBadge(number: index + 1)
            } else {
                Image(systemName: "circle")
                    .font(.system(size: Self.dotSize, weight: .black))
                    .foregroundStyle(.tertiary)
            }
            // The last row's lower stem reaches *Back to Start* or *Add Stop*,
            // when there is one.
            TrailStopStem(isDrawn: position < count - 1 || draft.canBeSaved)
        }
        .frame(width: Self.railWidth)
        .accessibilityHidden(true)
    }

    /// What this stop is called, and under it `detail`.
    @ViewBuilder
    private func text(_ slot: TrailStopSlot, detail: String?) -> some View {
        switch slot {
        case .open:
            // By place, like the identifier above.
            Text(position == 0 ? LocalizedStringKey("Choose Start") : LocalizedStringKey("Choose Destination"))
                .foregroundStyle(.secondary)
        case .point(let index, _):
            VStack(alignment: .leading, spacing: Self.detailSpacing) {
                Text(Self.heading(ofWaypointAt: index, in: draft))
                    .accessibilityLabel(Self.heading(ofWaypointAt: index, in: draft, isSpoken: true))
                if let detail {
                    Text(detail)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        // VoiceOver hears it in the value (`spokenDetail`).
                        .accessibilityHidden(true)
                }
            }
        }
    }

    /// The line under a stop's heading, or `nil` when there is nothing to add.
    private static func detail(of slot: TrailStopSlot, in draft: TrailDraft) -> String? {
        guard case .point(let index, _) = slot, draft.waypoints.indices.contains(index) else { return nil }
        return TrailStopLine.detail(
            of: draft.waypoints[index],
            as: draft.role(ofWaypointAt: index),
            along: draft.distanceAlongLine(toWaypointAt: index)
        )
    }

    /// Safe for an index that is gone: a row is rebuilt while the list changes
    /// under it.
    private static func heading(
        ofWaypointAt index: Int,
        in draft: TrailDraft,
        isSpoken: Bool = false
    ) -> String {
        let role = draft.role(ofWaypointAt: index)
        guard draft.waypoints.indices.contains(index) else { return role.title }
        let waypoint = draft.waypoints[index]
        return isSpoken
            ? TrailStopLine.spokenHeading(of: waypoint, as: role)
            : TrailStopLine.heading(of: waypoint, as: role)
    }

    /// Apple Maps' sign for a row that can be dragged. A press and hold
    /// anywhere on the row lifts it, so this is no control, and VoiceOver,
    /// which has *Move Up* and *Move Down*, does not hear it.
    private static var grabber: some View {
        Image(systemName: "line.3.horizontal")
            .foregroundStyle(.tertiary)
            .accessibilityHidden(true)
    }

    /// The glyph of what is wrong with the leg into this stop. Not for one that
    /// is merely routing, as every leg is for a moment. VoiceOver hears the
    /// sentence in the value.
    @ViewBuilder
    private func legMark(_ slot: TrailStopSlot) -> some View {
        if case .point(let index, _) = slot,
           let notice = draft.leg(arrivingAtWaypointAt: index)?.snap.notice,
           notice.isWarning {
            Image(systemName: notice.symbolName)
                .foregroundStyle(.orange)
                .accessibilityHidden(true)
        }
    }

    /// What the row says beside its heading, for VoiceOver: the role, because
    /// the dot's number is not read, the height, the distance, and what the leg
    /// into it has to report.
    private func spokenDetail(_ slot: TrailStopSlot) -> String {
        guard case .point(let index, _) = slot, draft.waypoints.indices.contains(index) else { return "" }
        let line = TrailStopLine.spokenDetail(
            of: draft.waypoints[index],
            as: draft.role(ofWaypointAt: index),
            along: draft.distanceAlongLine(toWaypointAt: index)
        )
        return [
            line.isEmpty ? nil : line,
            draft.leg(arrivingAtWaypointAt: index)?.snap.notice?.text,
        ]
        .compacted()
        .joined(separator: ", ")
    }
}

/// Half of the dotted line between two rows.
private struct TrailStopStem: View {
    let isDrawn: Bool

    var body: some View {
        TrailStopConnector()
            .stroke(
                isDrawn ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.clear),
                style: StrokeStyle(
                    lineWidth: TrailStopRowView.stemWidth,
                    lineCap: .round,
                    dash: TrailStopRowView.stemDash
                )
            )
            .frame(width: TrailStopRowView.railWidth)
            .frame(maxHeight: .infinity)
    }
}

/// A row of the route that is a button, on the same rail as its stops.
private struct TrailRailButton<Rail: View>: View {
    let title: LocalizedStringKey
    var action: () -> Void
    @ViewBuilder var rail: Rail

    var body: some View {
        Button(action: action) {
            HStack(alignment: .center, spacing: TrailStopRowView.railSpacing) {
                rail
                Text(title)
                    .foregroundStyle(.tint)
                    .padding(.vertical, TrailStopRowView.rowPadding)
                Spacer(minLength: 0)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .listRowInsets(TrailStopRowView.rowInsets)
        .listRowSeparator(.hidden)
        .accessibilityElement(children: .combine)
    }
}

/// *Add Stop*, under a route that has both ends. Absent while a start or
/// destination is open, because that field is the way in. What it adds joins
/// the end of the list.
struct TrailAddStopRow: View {
    var onAdd: () -> Void

    var body: some View {
        TrailRailButton(title: "Add Stop", action: onAdd) {
            VStack(spacing: 0) {
                TrailStopStem(isDrawn: true)
                Image(systemName: "plus.circle.fill")
                    .font(.body)
                    .foregroundStyle(.tint)
                Color.clear.frame(maxHeight: .infinity)
            }
            .frame(width: TrailStopRowView.railWidth)
            .accessibilityHidden(true)
        }
        .accessibilityIdentifier("trail-draft-add-stop")
    }
}

/// *Back to Start*, under a route long enough to be a loop: the row that closes
/// it, and then the row that stands for the way back. A fact about the route
/// and not a stop, so it is no row of the reordering list.
struct TrailReturnRow: View {
    let draft: TrailDraft
    /// Closes the loop, or opens it again.
    var onChange: (Bool) -> Void

    var body: some View {
        if draft.returnsToStart {
            closed
        } else if draft.offersReturnToStart {
            offer
        }
    }

    private var offer: some View {
        TrailRailButton(title: "Back to Start", action: { onChange(true) }, rail: { rail })
            .accessibilityHint("Ends the route where it starts")
            .accessibilityIdentifier("trail-draft-return")
    }

    /// The way back, as the last row of the route: how long the whole loop is,
    /// what is wrong with the leg if anything is, and the ✕ that opens it
    /// again.
    private var closed: some View {
        HStack(alignment: .center, spacing: TrailStopRowView.railSpacing) {
            rail
            VStack(alignment: .leading, spacing: 2) {
                Text("Back to Start")
                Text(HikeFormat.length(draft.distanceMeters))
                    .accessibilityLabel(HikeFormat.spokenLength(draft.distanceMeters))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, TrailStopRowView.detailedRowPadding)
            .accessibilityElement(children: .combine)
            .accessibilityValue(draft.returnLeg?.snap.notice?.text ?? "")
            .accessibilityIdentifier("trail-draft-returns")
            Spacer(minLength: 0)
            if let notice = draft.returnLeg?.snap.notice, notice.isWarning {
                Image(systemName: notice.symbolName)
                    .foregroundStyle(.orange)
                    .accessibilityHidden(true)
            }
            Button("Remove", systemImage: "xmark.circle.fill") { onChange(false) }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .foregroundStyle(.tertiary)
                .minimumTapTarget()
                .accessibilityIdentifier("trail-draft-return-remove")
        }
        .listRowInsets(TrailStopRowView.rowInsets)
        .listRowSeparator(.hidden)
        .swipeActions(edge: .trailing) {
            Button("Delete", systemImage: "trash", role: .destructive) { onChange(false) }
        }
    }

    /// The loop's glyph on the route's rail, with a stem up to the last stop
    /// and one down to *Add Stop*.
    private var rail: some View {
        VStack(spacing: 0) {
            TrailStopStem(isDrawn: true)
            Image(systemName: "point.forward.to.point.capsulepath")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tint)
            TrailStopStem(isDrawn: true)
        }
        .frame(width: TrailStopRowView.railWidth)
        .accessibilityHidden(true)
    }
}
