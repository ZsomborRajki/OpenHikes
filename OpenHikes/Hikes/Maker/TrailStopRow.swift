//
//  TrailStopRow.swift
//  OpenHikes
//
//  One stop on the route, and the line that joins it to the next.
//
//  A row says *what is there*, which is the one thing that makes a drawn route
//  readable with the map put away, and it **leads with its pin**: the same
//  numbered dot the map draws at that point. Apple Maps' directions list has
//  no numbers, because its stops have names and icons to be told apart by. A
//  stop on a hillside has neither, so here the number is what ties a row to
//  its pin, by sight rather than by reading — see ``TrailStopBadge``.
//
//  Its heading is the name when there is one, as in Apple Maps' directions
//  list — one line, two at an accessibility type size, where one would leave a
//  long name a few letters wide. **Under a heading there is a second line**,
//  which Maps does not draw: how high the stop stands and how far along the
//  route it is, which differ from one stop to the next however alike their
//  names are (see ``TrailStopLine``). It was one line until a route drawn in a
//  forest listed two stops as "4810 Gmunden" — MapKit's postcode, for each —
//  with nothing on either row to say which pin it was. A leg with something
//  wrong with it keeps a mark
//  at the row's trailing edge, the notice's own glyph, because the footer can
//  only say what is wrong and not where; its sentence is in the accessibility
//  value, beside the role and the distance. Last on the row, as in Maps, is
//  the three-line grabber that says the row can be dragged.
//
//  ## The line is drawn by the rows, not between them
//
//  There is no view between two rows of a list to draw anything in, so each
//  row draws its own half: a dotted stem from its top edge to its dot for every
//  row but the first, and from its dot to its bottom edge for every row but the
//  last. Two halves meeting at a shared edge look like one line, and the three
//  things that make that true rather than nearly true are:
//
//  - no separators, or a hairline crosses the stem at every join;
//  - no vertical margins around the row, so the stem reaches the edge rather
//    than stopping at the content and leaving a gap in the padding;
//  - the padding that makes the row a comfortable height is on the *text*
//    column instead, which is what the stem is then measured against.
//
//  The first two are ``rowInsets`` and a hidden row separator, which
//  ``TrailDraftView`` puts on the stops' `ForEach`es and ``TrailAddStopRow`` on
//  itself.
//
//  ## It reads the drawing itself
//
//  The Phase 6 finding, unchanged and now with more to read: a twenty-point
//  trail waits on nineteen Overpass answers, and every one of them rewrites
//  ``TrailDraft/legs`` and ``TrailDraft/distancesAlongLine``. A parent body
//  that read either of those to *build* these rows would be re-evaluated
//  nineteen times and take everything else on the screen with it. Read here,
//  the same answer redraws the rows and nothing else — and a `List` is lazy, so
//  it asks only the rows on screen.
//
//  Names are the third thing read that way, and the most frequent: a stop named
//  by ``TrailStopNamer`` lands seconds after a tap, one point at a time.
//

import Algorithms
import Foundation
import SwiftUI

/// The dotted stem that joins one stop to the next.
///
/// A `Shape` rather than a `Rectangle` with a dash overlay, because a dash
/// pattern belongs to a stroke and a stroke wants a path. Drawn down the middle
/// of whatever it is given, so the column's width is what centres it under the
/// dot.
///
/// `nonisolated` on the type, because `SWIFT_DEFAULT_ACTOR_ISOLATION` is
/// `MainActor` here and `Shape` is not — SwiftUI calls `path(in:)` off the main
/// actor, and an unannotated conformance is refused for exactly that reason.
/// See *Concurrency* in `AGENTS.md`.
nonisolated struct TrailStopConnector: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        return path
    }
}

/// The dot a stop's row leads with: the pin the map draws at that point, with
/// the same number in it.
///
/// The number is a figure, formatted for the hiker's locale and never
/// catalogued. Its colour is the background's, which is what stands off the
/// tint in both appearances: white on the dark green of the light one, near
/// black on the bright green of the dark one.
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

/// One row of the route: its numbered dot, its stems, what it is called, how
/// high it stands and how far along it sits — or, for an open start or
/// destination, the field waiting to be filled.
struct TrailStopRowView: View {
    let draft: TrailDraft
    /// Where in ``TrailDraft/slots`` this row sits.
    let position: Int
    /// Moves the stop one row earlier or later, for VoiceOver. The drag itself
    /// is the list's `reorderable()` — see ``TrailDraftView``. Open fields
    /// pass `nil`, because there is no waypoint there to move.
    var onStep: ((AccessibilityAdjustmentDirection) -> Void)?
    /// Opens the search sheet on this row.
    var onSearch: () -> Void
    /// The stop whose card is up on the map, if one is. A closure, so the
    /// selection is read in this row's body and a tap on a pin redraws the
    /// rows and nothing above them.
    var selectedStop: () -> UUID? = { nil }

    /// The rows' measurements are Apple Maps' directions card, taken off a
    /// 3× screenshot of it: with the 16-point inset every row in the card has,
    /// this puts the dot's centre 25.5 points in from the card's edge, and
    /// ``railSpacing`` starts the text at 48, where Maps starts its names.
    ///
    /// The rail is as wide as the numbered dot, and the spacing is what is
    /// left of the 48.
    static let railWidth: CGFloat = 22
    /// Between the rail and the text column.
    static let railSpacing: CGFloat = 10
    private static let dotSize: CGFloat = 11
    static let stemWidth: CGFloat = 2
    static let stemDash: [CGFloat] = [2, 4]
    /// What makes a row a row. On the text column rather than on the row, for
    /// the reason the file header gives. Either side of one line of body text
    /// it makes a 52-point row at the default type size, which is Maps' own:
    /// 150 pixels cap-top to cap-top in a 3× screenshot, where both sheets are
    /// drawn at 96% at the medium detent — the same 34-pixel capitals in each
    /// say the scale is shared, so the pixels compare directly.
    static let rowPadding: CGFloat = 16
    /// The same, for a row with a second line under its heading. Less than
    /// ``rowPadding``, so the line adds 8 points to the row rather than 20 —
    /// 58 against 50 for one line, measured off a 3× screenshot of this sheet
    /// at the default type size — and a route of several stops stays a list a
    /// hiker can see the end of.
    static let detailedRowPadding: CGFloat = 10
    /// Between a heading and the line under it.
    private static let detailSpacing: CGFloat = 2
    /// No vertical inset, so the stems reach the row's edges, and the 16
    /// points either side every row in the card has.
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
            // The stop whose card is up on the map, tinted so the card, the
            // pin and the row read as one thing.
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
                Button("Move Up") { onStep(.decrement) }
                Button("Move Down") { onStep(.increment) }
            }
        }
    }

    static func role(of slot: TrailStopSlot, in draft: TrailDraft) -> TrailStopRole {
        switch slot {
        case .open(let role): role
        case .point(let index, _): draft.role(ofWaypointAt: index)
        }
    }

    /// An open field is named by where it stands, not by which field it was
    /// made as: a drag can put either at the top — see ``TrailDraftView``.
    private func identifier(of slot: TrailStopSlot) -> String {
        switch slot {
        case .open: position == 0 ? "trail-draft-open-start" : "trail-draft-open-destination"
        case .point(let index, _): "trail-draft-point-\(index + 1)"
        }
    }

    private static let selectionRadius: CGFloat = 10
    private static let selectionOpacity = 0.14
    /// How far the tint reaches past the row's content either side, and how
    /// far short of its top and bottom it stops, so two rows' never touch.
    private static let selectionOutset: CGFloat = 8
    private static let selectionInset: CGFloat = 3

    /// The numbered dot, with the half-stems either side of it — the pin's
    /// own number, which is the point's place in the route. A hollow circle
    /// for an open field, which has nothing in it yet.
    ///
    /// `maxHeight: .infinity` on both stems is what makes them meet the row's
    /// edges: the row is as tall as the padded text column beside them, and a
    /// stem that sized itself would stop short of it.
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
            // The last row's lower stem reaches the row under it: *Back to
            // Start* or *Add Stop*, when there is one.
            TrailStopStem(isDrawn: position < count - 1 || draft.canBeSaved)
        }
        .frame(width: Self.railWidth)
        .accessibilityHidden(true)
    }

    /// What this stop is called — see ``TrailStopLine/heading(of:as:)`` — and
    /// under it `detail`, the line that tells it from every other row. What
    /// the route does between two stops is still the map's to draw and the
    /// footer's to sum up.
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
                if let detail {
                    Text(detail)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        // VoiceOver hears the role and the distance in the
                        // value, beside the leg's notice — see `spokenDetail`.
                        .accessibilityHidden(true)
                }
            }
        }
    }

    /// The line under a stop's heading, or `nil` for an open field and for
    /// a stop with nothing to add to its own.
    private static func detail(of slot: TrailStopSlot, in draft: TrailDraft) -> String? {
        guard case .point(let index, _) = slot, draft.waypoints.indices.contains(index) else { return nil }
        return TrailStopLine.detail(
            of: draft.waypoints[index],
            as: draft.role(ofWaypointAt: index),
            along: draft.distanceAlongLine(toWaypointAt: index)
        )
    }

    /// Answers for an index that is not there, like the draft's own readers:
    /// a row is rebuilt while the list changes shape underneath it.
    private static func heading(ofWaypointAt index: Int, in draft: TrailDraft) -> String {
        let role = draft.role(ofWaypointAt: index)
        guard draft.waypoints.indices.contains(index) else { return role.title }
        return TrailStopLine.heading(of: draft.waypoints[index], as: role)
    }

    /// The three lines Apple Maps draws at the trailing edge of every row it
    /// lets you drag. Here every row drags, the open fields too, so every row
    /// has one. It is only a sign: a press and hold anywhere on the row lifts
    /// it — see `TrailStopReordering.swift` — so it is not a control of its
    /// own, and VoiceOver, which moves a stop with *Move Up* and *Move Down*,
    /// does not hear it.
    private static var grabber: some View {
        Image(systemName: "line.3.horizontal")
            .foregroundStyle(.tertiary)
            .accessibilityHidden(true)
    }

    /// The glyph of what the leg into this stop has to report, when it is
    /// something wrong: which leg failed, where the footer says only that one
    /// did. Not for a leg that is merely routing — every leg does that for a
    /// moment, and a row of spinners says nothing. Hidden from VoiceOver,
    /// which hears the sentence in the value instead.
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

    /// What the row says beside its heading, said to VoiceOver: the role the
    /// heading hides — the dot's number is not read — how high the stop
    /// stands, how far along it sits, and what the leg into it has to report.
    /// The eye gets those from the row's dot, its second line, its mark and
    /// the footer's sentence.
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

/// Half of the dotted line between two rows — see the file header.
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

/// *Add Stop*, under a route that has both ends.
///
/// Absent while a start or destination field is still open: that field is the
/// way in, and a second row offering the same thing would be two answers to
/// one question. Once both are filled it stays at the bottom whatever the line
/// is doing, as in Apple Maps, and what it adds joins the end of the list to be
/// dragged into place.
///
/// It carries the same rail as the rows above it, with a stem reaching up to
/// the last of them, so the line the route is drawn as arrives at the place a
/// hiker adds to it.
struct TrailAddStopRow: View {
    var onAdd: () -> Void

    var body: some View {
        Button(action: onAdd) {
            HStack(alignment: .center, spacing: TrailStopRowView.railSpacing) {
                VStack(spacing: 0) {
                    TrailStopStem(isDrawn: true)
                    Image(systemName: "plus.circle.fill")
                        .font(.body)
                        .foregroundStyle(.tint)
                    Color.clear.frame(maxHeight: .infinity)
                }
                .frame(width: TrailStopRowView.railWidth)
                .accessibilityHidden(true)
                Text("Add Stop")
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
        .accessibilityIdentifier("trail-draft-add-stop")
    }
}

/// *Back to Start*, under a route long enough to be a loop: the row that
/// closes it, and once it is closed the row that stands for the way back.
///
/// Apple Maps plans from A to B and has nothing to copy here, so this is
/// shaped like its *Add Stop* row and sits above it, on the same rail: the
/// route runs through its stops, back to its start, and what *Add Stop* adds
/// goes in before the way back.
///
/// A fact about the route rather than a stop, which is why it is no row of
/// the reordering list — see ``TrailDraft/returnsToStart``.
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
        Button { onChange(true) } label: {
            HStack(alignment: .center, spacing: TrailStopRowView.railSpacing) {
                rail
                Text("Back to Start")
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
        .accessibilityHint("Ends the route where it starts")
        .accessibilityIdentifier("trail-draft-return")
    }

    /// The way back, as the last row of the route: how long the whole loop
    /// is, what is wrong with the leg if anything is, and the ✕ that opens
    /// the loop again.
    private var closed: some View {
        HStack(alignment: .center, spacing: TrailStopRowView.railSpacing) {
            rail
            VStack(alignment: .leading, spacing: 2) {
                Text("Back to Start")
                Text(Self.length(draft.distanceMeters))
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

    private static func length(_ meters: Double) -> String {
        Measurement(value: meters, unit: UnitLength.meters)
            .formatted(.measurement(width: .abbreviated, usage: .road))
    }
}
