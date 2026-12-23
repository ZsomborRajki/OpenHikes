//
//  TrailDraftFields.swift
//  OpenHikes
//
//  The maker's name field, its snapping switch, its notices and its running
//  figures.
//
//  Each is its own `View`, because only a `View` is a boundary: a name typed
//  into a field declared in ``TrailDraftView``'s body would re-evaluate the
//  whole route once per character. That holds inside an alert too, which is
//  presented over the list and not instead of it.
//

import Algorithms
import Observation
import OpenHikesData
import SwiftUI

/// What the hiker is typing into the save alert. A reference type, because a
/// `@State` on ``TrailDraftView`` would rebuild that screen once per character.
/// Not on ``TrailDraft``, which is kept across launches: a name belongs to the
/// save it was typed for.
@Observable
final class TrailDraftName {
    /// Non-isolated, so that releasing the last reference never requires the
    /// main actor.
    nonisolated deinit { /* intentionally empty */ }

    var text = ""

    func clear() {
        guard !text.isEmpty else { return }
        text = ""
    }
}

/// What the hiker is calling this trail. The placeholder is the name a blank
/// field writes, so leaving it blank is a choice.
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

/// Whether the legs between the points follow mapped paths. Written through
/// ``TrailDraftController/setSnapsToPaths(_:)``, because turning it back on is
/// a question for the router.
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

/// What a finger does on the map while drawing is on. Said here because nothing
/// on the map shows that two fingers still move it.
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

/// One short line about a leg, or about the line as a whole. The color of the
/// glyph says whether anything is wrong.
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

/// What the line is so far: how long, how long it takes, and what it climbs and
/// drops once that is measured (``TrailDraftElevation``).
///
/// **Nothing is drawn where there is no height**, as on a curated route: an
/// error has no place in the middle of a drawing.
struct TrailDraftLineHeader: View {
    let draft: TrailDraft
    let elevation: TrailDraftElevation

    var body: some View {
        // Read once and handed to both layouts below.
        let climb = elevation.summary
        let waiting = elevation.isMeasuring
        let length = Self.length(draft.distanceMeters)
        // Only once there is a line: a lone point takes no time to walk.
        let time = draft.canBeSaved ? draft.travelTime(climb: climb) : nil
        VStack(alignment: .leading, spacing: 2) {
            // The time first and heavier, as on Apple Maps' route card. *Route*
            // stands there until there is a line to time.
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
            // Stacked at the accessibility type sizes, where three figures do
            // not fit across a phone. The accessibility audit measures this.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { figures(climb, waiting: waiting, length: length) }
                    .fixedSize(horizontal: true, vertical: false)
                VStack(alignment: .leading, spacing: 2) { figures(climb, waiting: waiting, length: length) }
            }
            .font(.subheadline)
            .monospacedDigit()
            .imageScale(.small)
        }
        // A grouped list sets its headers in capitals on some releases.
        .textCase(nil)
        // One element with a value, as every composite row is. The units are
        // spoken in full, because "km" and "m" are otherwise read out as
        // letters.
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
        // A figure is coming, in the slot it will land in.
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
        HikeFormat.elevation(meters)
    }

    /// The same height with its unit said in full.
    private static func spokenHeight(_ meters: Double) -> String {
        HikeFormat.spokenElevation(meters)
    }

    private static func length(_ meters: Double) -> String {
        Measurement(value: meters, unit: UnitLength.meters)
            .formatted(.measurement(width: .abbreviated, usage: .road))
    }

    /// The same figures as a sentence. It also says that a number is on its
    /// way, because the spinner is only a shape.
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

/// What the whole route has to say for itself, under its stops, or how to fill
/// the open fields.
struct TrailDraftLineFooter: View {
    let draft: TrailDraft

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !draft.canBeSaved {
                Text("Choose a start and a destination above, or press and hold the map.")
                    .accessibilityIdentifier("trail-draft-empty")
            }
            // The sentence a sighted hiker reads: the rows show only a glyph,
            // and each row's accessibility value carries its own leg's.
            if let notice = draft.notice {
                TrailDraftNoticeLabel(notice: notice)
            }
        }
    }
}

/// *Try Again*, offered when a routing provider failed. Not for a leg with
/// nothing mapped under it: asking again would be told the same thing
/// (``TrailLegSnap/isRetryable``).
struct TrailDraftRetryRow: View {
    let maker: TrailDraftController

    var body: some View {
        if maker.draft.hasRetryableLegs {
            Button("Try Again", systemImage: "arrow.clockwise", action: maker.retryRefusedLegs)
                .accessibilityIdentifier("trail-draft-retry")
        }
    }
}
