//
//  TrailPlaceCardParts.swift
//  OpenHikes
//
//  The pieces every place card is built from: the maker's sheet
//  (``TrailPlaceSheet``), a saved hike's place screen (``HikePlaceView``), and
//  the card and form of the Places screens (``HikePlaceAroundCard``,
//  ``HikePlaceAdder``).
//

import Algorithms
import CoreLocation
import OpenHikesData
import SwiftUI

/// What Wikipedia says about a place, what OpenStreetMap says about it, then
/// where it is. `address` is the maker's, which asks MapKit.
struct TrailPlaceFactsAndLocation: View {
    let facts: [TrailPlaceFact]
    var address: String?
    let coordinate: CLLocationCoordinate2D
    var openStreetMapURL: URL?
    /// The Wikidata item OpenStreetMap links the place to: see
    /// ``WikidataPlaceSection``.
    var wikidataItem: String?

    @Environment(\.wikidataLookup) private var wikidata
    /// What ``wikidataItem`` was answered with. Held here and not by the
    /// section: a section with nothing to draw yet would have to draw something
    /// for its task to run, which would leave a gap in the card. The *Location*
    /// list is always drawn, so the question rides on it.
    @State private var described: WikidataPlace?

    var body: some View {
        // An answer an earlier card was handed counts too, so a card reopened
        // has its section in its first pass.
        if let shown = wikidata?.shown(for: wikidataItem, described: described) {
            WikidataPlaceSection(place: shown)
        }
        if !facts.isEmpty {
            StatList(title: String(localized: "Details")) {
                ForEach(facts, id: \.self, content: TrailPlaceFactRow.init)
            }
        }
        StatList(title: String(localized: "Location")) {
            if let address {
                StatRow(label: "Address", value: address)
                    .accessibilityIdentifier("trail-place-address")
            }
            StatRow(
                label: "Coordinates",
                value: TrailPlaceCoordinates.text(coordinate)
            )
            .textSelection(.enabled)
            .accessibilityIdentifier("trail-place-coordinates")
            if let openStreetMapURL {
                // The row's height and hit shape inside the label, where the
                // link's accessibility frame is measured. Outside it the frame
                // is one text line tall, a 19 pt target the audit reports.
                Link(destination: openStreetMapURL) {
                    Label("View on OpenStreetMap", systemImage: "arrow.up.right.square")
                        .trailPlaceRow()
                        .contentShape(.rect)
                }
                .accessibilityIdentifier("trail-place-osm-link")
            }
        }
        .task(id: wikidataItem) { await describe() }
    }

    private func describe() async {
        guard let wikidataItem, let wikidata else { return }
        showUnlessCancelled(await wikidata.place(wikidataItem)) { answer in
            withAnimation { described = answer }
        }
    }
}

/// What kind of place a hiker's own place is, with *None* first: see
/// ``TrailPlace/symbol``.
struct TrailPlaceKindPicker: View {
    @Binding var selection: TrailPlaceSymbol?

    var body: some View {
        Picker("Kind", selection: $selection) {
            // A key of its own, because French agrees "None" with the word for
            // a kind: « Aucun » here, « Aucune » for a coloring, an alert or a
            // photo.
            Text(String(localized: "place.kind.none", defaultValue: "None")).tag(TrailPlaceSymbol?.none)
            ForEach(TrailPlaceSymbol.allCases, id: \.self) { kind in
                Label(kind.label, systemImage: kind.systemImageName).tag(Optional(kind))
            }
        }
        .accessibilityIdentifier("trail-place-kind-picker")
    }
}

struct TrailPlaceBadge: View {
    let systemImage: String
    let tint: Color

    var body: some View {
        Image(systemName: systemImage)
            .font(.title3.weight(.semibold))
            // A stop's badge is the accent color.
            .foregroundStyle(tint == .accentColor ? Color.onAccent : Color.white)
            .frame(width: 44, height: 44)
            .background(tint, in: .circle)
            .accessibilityHidden(true)
    }
}

/// A place card's name. `spoken` is `nil` where VoiceOver says what is drawn.
struct PlaceCardTitle: View {
    let title: String
    let spoken: String?
    let identifier: String

    var body: some View {
        Text(title)
            .accessibilityLabel(spoken ?? title)
            .lineLimit(2)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier(identifier)
    }
}

extension PlaceCardHeader where Leading == TrailPlaceBadge, Title == PlaceCardTitle {
    /// A place's: its symbol on a badge, then its name.
    init(
        systemImage: String,
        tint: Color,
        title: String,
        titleIdentifier: String,
        spokenTitle: String? = nil,
        @ViewBuilder subtitle: () -> Subtitle,
        @ViewBuilder trailing: () -> Trailing = { EmptyView() }
    ) {
        self.init(
            leading: { TrailPlaceBadge(systemImage: systemImage, tint: tint) },
            title: { PlaceCardTitle(title: title, spoken: spokenTitle, identifier: titleIdentifier) },
            subtitle: subtitle,
            trailing: trailing
        )
    }
}

/// Apple Maps' action buttons: the glyph over one short word. Stacked, because
/// a narrow side panel has too little room for a glyph beside its caption.
struct TrailPlaceActionLabelStyle: LabelStyle {
    static let cornerRadius: CGFloat = 14
    /// The caption's text style, which ``TrailPlaceActions`` also scales its
    /// line allowance by.
    static let captionStyle: Font.TextStyle = .caption

    func makeBody(configuration: Configuration) -> some View {
        VStack(spacing: 4) {
            configuration.icon
                .font(.body.weight(.semibold))
                .imageScale(.medium)
            configuration.title
                .font(.system(Self.captionStyle, weight: .semibold))
                // ``TrailPlaceActions`` measures this wrapped height before it
                // chooses how many buttons share a row.
                .fixedSize(horizontal: false, vertical: true)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.vertical, 6)
    }
}

/// *Share*, as every card about a spot offers it: an Apple Maps link to the
/// spot, with what it is and where in words beside it.
struct TrailPlaceShareButton: View {
    let title: String
    let coordinate: CLLocationCoordinate2D
    let message: String
    let identifier: String

    var body: some View {
        ShareLink(
            item: TrailPlaceCoordinates.mapsURL(coordinate, named: title),
            subject: Text(title),
            message: Text(message)
        ) {
            Label("Share", systemImage: "square.and.arrow.up")
                .labelStyle(TrailPlaceActionLabelStyle())
        }
        .buttonStyle(.bordered)
        .accessibilityIdentifier(identifier)
    }
}

extension TrailPlaceShareButton {
    /// A place's: its name, the address where the maker has found one, and its
    /// coordinates, a line each.
    init(title: String, coordinate: CLLocationCoordinate2D, identifier: String, address: String? = nil) {
        self.init(
            title: title,
            coordinate: coordinate,
            message: [title, address, TrailPlaceCoordinates.text(coordinate)].compacted().joined(separator: "\n"),
            identifier: identifier
        )
    }
}

/// The two ways a photograph reaches a place, as each place screen that takes
/// one offers them. Two buttons and not a row, so they share the width of the
/// screen's own row with whatever else it offers.
struct TrailPlacePhotoButtons: View {
    let cameraIdentifier: String
    let libraryIdentifier: String
    let onCamera: () -> Void
    let onLibrary: () -> Void

    var body: some View {
        Button(action: onCamera) {
            Label("Take Photo", systemImage: "camera")
                .labelStyle(TrailPlaceActionLabelStyle())
        }
        .buttonStyle(.borderedProminent)
        .accessibilityIdentifier(cameraIdentifier)
        Button(action: onLibrary) {
            Label("Add Photos", systemImage: "photo.on.rectangle")
                .labelStyle(TrailPlaceActionLabelStyle())
        }
        .buttonStyle(.bordered)
        .accessibilityIdentifier(libraryIdentifier)
    }
}

struct TrailPlaceFactRow: View {
    let fact: TrailPlaceFact

    var body: some View {
        if let destination = fact.link {
            TrailPlaceLinkRow(label: fact.kind.label, title: fact.value, destination: destination)
        } else {
            StatRow(verbatim: fact.kind.label, value: fact.displayValue, spokenValue: fact.spokenValue)
        }
    }
}

/// A ``StatRow`` whose value is a link.
///
/// The whole row is the link, with its height and hit shape inside the label as
/// *View on OpenStreetMap* has them. One element, so an identifier set on the
/// row lands on the link and not on its label's words as well.
struct TrailPlaceLinkRow: View {
    let label: String
    let title: String
    let destination: URL

    var body: some View {
        Link(destination: destination) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(label)
                    .foregroundStyle(.primary)
                Text(title)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .trailPlaceRow()
            .contentShape(.rect)
        }
        .accessibilityLabel(label)
        .accessibilityValue(title)
    }
}

extension View {
    /// A ``StatRow``'s height and padding, for the card's rows that are not
    /// one.
    func trailPlaceRow() -> some View {
        font(.body)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: StatCardMetrics.rowMinimumHeight, alignment: .leading)
    }
}
