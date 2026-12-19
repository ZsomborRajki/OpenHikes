//
//  TrailDraftFields.swift
//  OpenHikes
//
//  The maker's name field, its snapping switch, its notices and its running
//  figures.
//
//  Each is its own `View` type and that is a render-isolation decision rather
//  than tidiness: only a `View` is a boundary, so a name typed into a field
//  declared inside ``TrailDraftView``'s body would re-evaluate that body — and
//  with it the whole route — once per character. See
//  ``SheetPresentation/searchText``, which is the same problem one screen up
//  and has the same answer.
//
//  That holds for the name field even though it is inside an alert: an alert
//  is presented *over* the list rather than instead of it, so the body behind
//  it is evaluated exactly as often and the stops are rebuilt exactly as
//  many times.
//
//  The stop rows themselves are in `TrailStopRow.swift` and the search sheet a
//  row opens is in `TrailStopSearch.swift`. Both were here as a numbered
//  waypoint row and a *Find a Place* field before the route became a list of
//  stops.
//

import Algorithms
import Observation
import OpenHikesData
import SwiftUI

/// What the hiker is typing into the save alert, for as long as that alert is
/// up.
///
/// A reference type rather than the screen's `@State`, for the reason
/// ``TrailStopSearchRun`` is one and the file header states: a `@State`
/// mutation invalidates the view holding it whether or not its body reads it,
/// so a name typed into an alert declared by ``TrailDraftView`` would rebuild
/// that screen's whole route once per character.
///
/// Nowhere near ``TrailDraft``, and that is the point of it: the drawing is
/// kept across launches and this is not. A name belongs to the save it was
/// typed for, so a hiker who starts naming a trail, thinks better of it and
/// cancels comes back to a blank field rather than to their own second
/// thoughts.
@Observable
final class TrailDraftName {
    /// Non-isolated so releasing the last reference never requires proving
    /// we're on the main actor — see ``LocationManager``'s deinit for why.
    nonisolated deinit { /* intentionally empty */ }

    var text = ""

    func clear() {
        guard !text.isEmpty else { return }
        text = ""
    }
}

/// What the hiker is calling this trail, asked once, on the way out.
///
/// The placeholder is the name a blank field writes, which is what makes
/// leaving it blank a choice rather than an omission — see
/// ``TrailDraftView`` for why the date behind it is taken at the tap.
struct TrailDraftNameField: View {
    let name: TrailDraftName
    let placeholder: String

    var body: some View {
        TextField(placeholder, text: Binding(
            get: { name.text },
            set: { name.text = $0 }
        ))
        .accessibilityIdentifier("trail-draft-name")
        .autocorrectionDisabled()
        #if os(iOS)
        .textInputAutocapitalization(.words)
        #endif
    }
}

/// Whether the legs between the points follow mapped paths.
///
/// Its own `View` for the reason the fields above are, and here the cost it
/// avoids is the larger one: this sits over a list whose every row reads the
/// draft, and a `Toggle` declared inline in ``TrailDraftView``'s body would
/// make the animation of the switch itself a body pass.
///
/// It writes through ``TrailDraftController`` rather than onto the draft, like
/// every other mutation in this feature, because turning it back on is a
/// question for the selected routing provider and the controller is what asks — see
/// ``TrailDraftController/setSnapsToPaths(_:)``.
struct TrailDraftSnapToggle: View {
    let maker: TrailDraftController

    var body: some View {
        Section {
            Toggle("Follow Paths", isOn: Binding(
                get: { maker.draft.snapsToPaths },
                set: { following in maker.setSnapsToPaths(following) }
            ))
            .accessibilityIdentifier("trail-draft-snap")
        } footer: {
            if maker.draft.travelMode == .hiking {
                Text("Legs run along paths mapped in OpenStreetMap. Turn this off to draw straight lines.")
            } else {
                Text("Routes use Apple Maps directions. Turn this off to draw straight lines.")
            }
        }
    }
}

/// One short line about a leg, or about the line as a whole.
///
/// The glyph is the whole of the difference at a glance and its colour is what
/// says whether anything is wrong — the arrangement ``CuratedTrailNotice``
/// already uses under *Search this area*, and the reason a leg with nothing
/// mapped under it does not wear a warning triangle.
/// What a finger does on the map while drawing is on: said in the sheet,
/// under the mode bar, because the map has no room to say it and nothing on
/// it shows that two fingers still move it — see
/// `MapTrailDraftTracing.swift`.
///
/// A view of its own so that only it reads the switch: the screen it is on
/// is rebuilt by nothing the map's button does.
struct TrailDrawingHint: View {
    let tracing: TrailDraftTracing

    var body: some View {
        if tracing.isOn {
            Label {
                Text("Draw the route with one finger. Move the map with two.")
            } icon: {
                Image(systemName: "hand.draw")
                    .foregroundStyle(.tint)
            }
            .font(.subheadline)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("trail-draft-drawing-hint")
        }
    }
}

struct TrailDraftNoticeLabel: View {
    let notice: TrailLegNotice

    var body: some View {
        Label {
            Text(notice.text)
        } icon: {
            Image(systemName: notice.symbolName)
                .foregroundStyle(notice.isWarning ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
        }
        .font(.caption)
        .accessibilityElement(children: .combine)
    }
}

/// What the line is so far: how long, how long it takes, and — once anybody
/// has been able to measure it — what it climbs and drops.
///
/// Its own `View` and this is the one on the screen that most needed to be.
/// The length changes when the drawing does, so a body carrying it rebuilds
/// the list of points at exactly the moments that list has to be rebuilt
/// anyway. The climb does not: it lands a couple of seconds after the hiker
/// stops, from a task nobody is watching, and a figure read in
/// ``TrailDraftView``'s body would rebuild every stop to say it. See
/// ``TrailDraftElevation``.
///
/// **Nothing at all is drawn where there is no height**: a line the squares
/// could not answer for — no signal, a launch with no server, ground with no
/// heights — and every launch running tests. That is the same degradation a
/// curated route already has — a line, a length, and no chart — rather than
/// an error in the middle of a drawing.
struct TrailDraftLineHeader: View {
    let draft: TrailDraft
    let elevation: TrailDraftElevation

    var body: some View {
        // Read once and handed to both layouts below, so the one that is
        // discarded costs a measurement rather than a second read of an
        // observable.
        let climb = elevation.summary
        let waiting = elevation.isMeasuring
        let length = Self.length(draft.distanceMeters)
        // Only once there is a line: a lone point takes no time to walk.
        // Counting the climb once it is measured — see
        // ``TrailDraft/travelTime(climb:)``.
        let time = draft.canBeSaved ? draft.travelTime(climb: climb) : nil
        VStack(alignment: .leading, spacing: 2) {
            // The time first and heavier, as Apple Maps' route card sets it:
            // it is the figure a day is planned by, and the one that moves
            // most as stops go down. *Route* stands there until there is a
            // line to time.
            Group {
                if let time {
                    Text(HikeFormat.travelTime(time))
                } else {
                    Text("Route")
                }
            }
            .font(.title3.weight(.semibold))
            // The color itself: inside a section header `.primary` is the
            // header's own gray, one level up.
            .foregroundStyle(Color.primary)
            // Stacked rather than clipped at the accessibility type sizes,
            // where three figures do not fit across a phone. The audit
            // measures exactly this — see ``AccessibilityUITests``.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { figures(climb, waiting: waiting, length: length) }
                    .fixedSize(horizontal: true, vertical: false)
                VStack(alignment: .leading, spacing: 2) { figures(climb, waiting: waiting, length: length) }
            }
            .font(.subheadline)
            .monospacedDigit()
            .imageScale(.small)
        }
        // A grouped list sets its headers in capitals on some releases, and
        // a time is not a heading.
        .textCase(nil)
        // One element rather than four, and a value rather than four labels,
        // the rule every composite row here follows — see ``HikeRow``. The
        // units are spoken in full because "km" and "m" are read out as
        // letters otherwise; ``HikeFormat/spokenElevation(_:locale:)`` is the
        // same fix the elevation chart already carries.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Route")
        .accessibilityValue(
            Self.spoken(draft.distanceMeters, climb: climb, measuring: waiting, travelTime: time)
        )
    }

    /// The figures under the time: how far, and what it climbs and drops.
    @ViewBuilder
    private func figures(_ climb: RouteElevationSummary?, waiting: Bool, length: String) -> some View {
        // On the length alone: an identifier on the row would be pushed down
        // onto the climb too.
        Text(length)
            .accessibilityIdentifier("trail-draft-length")
        // The same thing the *Search this area* pill's spinner says, in the
        // slot the answer will land in: a figure is coming. It is on screen
        // once, after the hiker stops drawing, for as long as one request
        // takes — never during the drawing itself.
        if waiting {
            ProgressView()
                #if os(iOS)
                .controlSize(.mini)
                #endif
        }
        if let gain = climb?.gainMeters {
            Label(Self.height(gain), systemImage: "arrow.up")
        }
        if let loss = climb?.lossMeters {
            Label(Self.height(loss), systemImage: "arrow.down")
        }
    }

    private static func height(_ meters: Double) -> String {
        HikeFormat.elevation(Measurement(value: meters, unit: UnitLength.meters))
    }

    /// The same height with its unit said in full, because "m" is read out as
    /// a letter otherwise.
    private static func spokenHeight(_ meters: Double) -> String {
        HikeFormat.spokenElevation(Measurement(value: meters, unit: UnitLength.meters))
    }

    private static func length(_ meters: Double) -> String {
        Measurement(value: meters, unit: UnitLength.meters)
            .formatted(.measurement(width: .abbreviated, usage: .road))
    }

    /// The same figures as a sentence, with every unit said in full.
    ///
    /// The spinner is a shape and says nothing, so the sentence is where a
    /// hiker who cannot see it is told a number is on its way.
    static func spoken(
        _ meters: Double,
        climb: RouteElevationSummary?,
        measuring: Bool = false,
        travelTime: TimeInterval? = nil
    ) -> String {
        let length = Measurement(value: meters, unit: UnitLength.meters)
            .formatted(.measurement(width: .wide, usage: .road))
        let parts = [
            length,
            travelTime.map(HikeFormat.spokenTravelTime),
            measuring ? String(localized: "measuring the climb") : nil,
            climb?.gainMeters.map { gain in
                String(localized: "\(Self.spokenHeight(gain)) of climb")
            },
            climb?.lossMeters.map { loss in
                String(localized: "\(Self.spokenHeight(loss)) of descent")
            },
        ]
        return parts.compacted().joined(separator: ", ")
    }
}

/// What the whole route has to say for itself, under its stops.
///
/// Its own `View` for the reason the header above is: everything it draws is
/// read off ``TrailDraft/legs``, which every leg that lands rewrites.
///
/// It carries the empty state too: while a start or destination field is open,
/// one sentence says how to fill them. The gestures a drawn line answers to
/// are first-run tips, shown once — see ``TrailDraftTips``.
struct TrailDraftLineFooter: View {
    let draft: TrailDraft

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !draft.canBeSaved {
                Text("Choose a start and a destination above, or press and hold the map.")
                    .accessibilityIdentifier("trail-draft-empty")
            }
            // One line for the whole line, saying the worst thing any leg has
            // to report — see ``TrailDraft/notice``. The rows print only a
            // title and, on a leg with something wrong, its glyph, so this is
            // where a sighted hiker reads the sentence; each row's
            // accessibility value carries its own leg's.
            if let notice = draft.notice {
                TrailDraftNoticeLabel(notice: notice)
            }
        }
    }
}

/// *Try Again*, offered when a routing provider was temporarily unavailable.
///
/// Not for a leg with nothing mapped under it and not for one the hiker
/// straightened themselves: asking again about either would spend a request to
/// be told the same thing. See ``TrailLegSnap/isRetryable``.
///
/// Its own `View` for the reason the two above are — it reads
/// ``TrailDraft/legs``, and it is a row inside the same section they are.
struct TrailDraftRetryRow: View {
    let maker: TrailDraftController

    var body: some View {
        if maker.draft.hasRetryableLegs {
            Button("Try Again", systemImage: "arrow.clockwise", action: maker.retryRefusedLegs)
                .accessibilityIdentifier("trail-draft-retry")
        }
    }
}
