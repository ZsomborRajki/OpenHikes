//
//  HikePlaceSection.swift
//  OpenHikes
//
//  The places marked along a saved trail, on the trail's own screen, and the
//  row that opens *Places Around Trail*.
//
//  Its own view, because places arrive from CloudKit on their own schedule, and
//  that should redraw this list and not the whole screen. A hike with no places
//  still draws the section when it can offer the search.
//

import OpenHikesData
import SwiftUI

struct HikePlaceSection: View {
    let hike: Hike
    /// Holds the switch beside the heading. The pins are claimed by the screen
    /// around this section, so they outlast a flip to its *History*: see
    /// ``HikePlacePinClaim``. `nil` where there is no map, and then there is no
    /// switch.
    var mapPins: TrailPlacePinController?
    /// The hike's line as a saved hike's screen read it: see ``ShownLine``.
    /// Every save to the store draws this body again, and `hike.route` read
    /// here would decode the whole line each time. `nil` on the recording
    /// screen, whose draft has no line.
    var line: ShownLine?
    /// Opens *Places Around Trail*, or `nil` on the recording screen, which has
    /// *Add Place* instead.
    var onFindPlaces: (() -> Void)?
    var onOpen: (UUID) -> Void = { _ in /* no-op default */ }

    /// Whether *Places Around Trail* can ask anything: a line, and a launch
    /// that may ask OpenStreetMap.
    private var canSearch: Bool {
        guard onFindPlaces != nil, mapPins?.around.finder.isAvailable == true, hike.isAttached else { return false }
        return (line?.pointCount ?? hike.pointCount) > 1 && !hike.isRecording
    }

    @ViewBuilder var body: some View {
        // Through ``HikePlaceRows``, because this re-runs for every photograph
        // added.
        let rows = hike.orderedPlaces(on: line, preparedBy: mapPins?.placeRows)
        if !rows.isEmpty || canSearch {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Places")
                        .font(.headline)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityAddTraits(.isHeader)
                    if let mapPins, !rows.isEmpty {
                        TrailPlacePinSwitch(controller: mapPins)
                    }
                }
                card(rows)
            }
        }
    }

    private func card(_ rows: [TrailPlaceRow]) -> some View {
        VStack(spacing: 0) {
            if !rows.isEmpty {
                let photoCounts = Self.photoCounts(hike.photos)
                VStack(spacing: 0) {
                    ForEach(rows) { row in
                        Button { onOpen(row.id) } label: {
                            HStack(spacing: 8) {
                                TrailPlaceRowView(row: row, photoCount: photoCounts[row.id] ?? 0)
                                Image(systemName: "chevron.forward")
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                                    .accessibilityHidden(true)
                            }
                            .frame(minHeight: StatCardMetrics.rowMinimumHeight)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        if row.id != rows.last?.id { Divider() }
                    }
                }
                // On the places and not on the card: an identifier on a
                // container is pushed onto everything in it, the search row
                // included.
                .accessibilityIdentifier("hike-places")
            }
            if canSearch, let onFindPlaces {
                if !rows.isEmpty { Divider() }
                // A closure onto the sheet's path and not a
                // `NavigationLink(value:)`: pushing a screen over one a value
                // link had pushed made SwiftUI appear the hike's screen
                // underneath again, whose claims took the map's pins and camera
                // pill back.
                Button(action: onFindPlaces) {
                    PlaceCardActionLabel(
                        title: String(localized: "Places Around Trail"),
                        systemImage: "magnifyingglass"
                    )
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("hike-place-search")
            }
        }
        .placeCardGroup()
    }

    private static func photoCounts(_ photos: [HikePhoto]) -> [UUID: Int] {
        photos.reduce(into: [:]) { counts, photo in
            guard let placeID = photo.placeID else { return }
            counts[placeID, default: 0] += 1
        }
    }
}

/// The switch that takes every saved hike's place pins off the map and deletes
/// nothing. Its own view, so flipping it does not redraw the list.
private struct TrailPlacePinSwitch: View {
    let controller: TrailPlacePinController

    var body: some View {
        Toggle(
            "Show Places on Map",
            // A closure and not `controller.setShowsPins` itself: with the
            // main-actor method as the setter the compiler writes an
            // `@isolated(any)` reabstraction thunk, and Swift 6.3's IRGen,
            // which CodeQL still builds with, crashes emitting it.
            isOn: Binding(get: { controller.showsPins }, set: { controller.setShowsPins($0) })
        )
        .labelsHidden()
        .accessibilityIdentifier("hike-place-pins-toggle")
    }
}

/// A shared hike's places, on its preview. Nothing to tap: the places are the
/// author's until the hike is saved, which copies them (``CommunityImport``).
struct SharedTrailPlaceSection: View {
    let places: [TrailPlace]
    let route: [RouteCoordinate]

    /// The preview's own, for a trail that is not anybody's hike yet.
    @State private var prepared = HikePlaceRows()

    private static let owner = UUID()

    @ViewBuilder var body: some View {
        let rows = prepared.rows(of: places, along: route, for: Self.owner)
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("Places")
                    .font(.headline)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityAddTraits(.isHeader)
                VStack(spacing: 0) {
                    ForEach(rows) { row in
                        TrailPlaceRowView(row: row)
                        if row.id != rows.last?.id { Divider() }
                    }
                }
            }
            .accessibilityIdentifier("community-hike-places")
        }
    }
}

/// One place, as a row, in the maker's list and the detail screen's. The second
/// line is all that identifies a place with no name, which is the normal case.
struct TrailPlaceRowView: View {
    let row: TrailPlaceRow
    var photoCount = 0
    /// How much of the note to draw. All of it where a reviewer has to read
    /// every word: see ``CommunityReviewView``.
    var noteLineLimit: Int? = 2

    private var place: TrailPlace { row.place }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: place.systemImageName)
                .font(.body)
                .frame(width: 24)
                .foregroundStyle(place.symbol == .caution ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(place.displayName)
                if let offTrail = Self.offTrail(row) {
                    Text(offTrail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityLabel(Self.offTrail(row, isSpoken: true) ?? offTrail)
                }
                if !place.note.isEmpty {
                    Text(place.note)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(noteLineLimit)
                }
            }
            Spacer(minLength: 12)
            if photoCount > 0 {
                Label("\(photoCount)", systemImage: "photo")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(Text("\(photoCount) photos"))
            }
            if let anchor = row.anchor {
                Text(HikeFormat.length(anchor.distanceAlongRouteMeters))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .accessibilityLabel(HikeFormat.spokenLength(anchor.distanceAlongRouteMeters))
            }
        }
        .padding(.vertical, 8)
        // One element, as every composite row is: see ``HikeRow``.
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("trail-place-row")
    }

    /// How far off the line a place stands, or `nil` for a place on the line.
    static func offTrail(_ row: TrailPlaceRow, isSpoken: Bool = false) -> String? {
        guard let meters = row.offRouteMeters, !row.isOnTheLine else { return nil }
        let length = isSpoken ? HikeFormat.spokenLength(meters) : HikeFormat.length(meters)
        return String(localized: "\(length) off trail")
    }
}
