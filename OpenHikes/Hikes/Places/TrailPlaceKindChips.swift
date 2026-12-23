//
//  TrailPlaceKindChips.swift
//  OpenHikes
//
//  The kinds of place a search looks for, as chips. The maker and the Places
//  screens share them, because the switches are ``TrailPlaceFilter``'s and
//  app-wide. What else turning one off does is the screen's, through
//  `onChange`: the maker also takes that kind's pins off the drawing.
//
//  *Photos* is the maker's alone: see ``TrailPlaceFilter/photosShown``. Its own
//  view, so a tap redraws the chips and not the screen.
//

import OpenHikesData
import SwiftUI

struct TrailPlaceKindChips: View {
    let filter: TrailPlaceFilter
    /// What a tap does, or `nil` to switch the kind on the filter and nothing
    /// else.
    var onChange: ((TrailPlaceSymbol, Bool) -> Void)?
    /// What a tap on the *Photos* chip does, or `nil` for a screen without one.
    var onPhotosChange: ((Bool) -> Void)?

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(TrailPointQuery.searchableSymbols, id: \.self) { kind in
                    TrailPlaceChip(
                        label: Label(Self.title(of: kind), systemImage: kind.systemImageName),
                        tint: kind.tint,
                        isOn: filter.shows(kind),
                        onChange: { set(kind, shown: $0) }
                    )
                    .accessibilityIdentifier("trail-place-kind-\(kind.rawValue)")
                }
                if let onPhotosChange {
                    // Drawn as a kind is, in a color no kind wears.
                    TrailPlaceChip(
                        label: Label("Photos", systemImage: "photo.on.rectangle"),
                        tint: .purple,
                        isOn: filter.photosShown,
                        onChange: onPhotosChange
                    )
                    .accessibilityHint("Also finds photos from Wikimedia Commons")
                    .accessibilityIdentifier("trail-place-kind-photos")
                }
            }
            .padding(.vertical, 2)
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
    }

    private func set(_ kind: TrailPlaceSymbol, shown: Bool) {
        if let onChange {
            onChange(kind, shown)
        } else {
            filter.setShows(shown, kind)
        }
    }

    /// A chip's word: plural, unlike ``TrailPlaceSymbol/label``, which names
    /// one pin.
    private static func title(of kind: TrailPlaceSymbol) -> String {
        switch kind {
        case .camp: String(localized: "Campsites")
        case .parking: String(localized: "Parking")
        case .shelter: String(localized: "Huts")
        case .summit: String(localized: "Summits")
        case .viewpoint: String(localized: "Viewpoints")
        case .water: String(localized: "Water")
        // Nothing is searched for as either, so neither is ever a chip.
        case .caution, .junction: kind.label
        }
    }
}

/// One chip: filled with its tint while it is on, plain glass while it is off.
private struct TrailPlaceChip: View {
    let label: Label<Text, Image>
    let tint: Color
    let isOn: Bool
    /// Called with what the tap turns the chip to.
    let onChange: (Bool) -> Void

    var body: some View {
        Group {
            if isOn {
                Button { onChange(false) } label: { words }
                    .prominentGlassButtonStyle()
                    .tint(tint)
            } else {
                Button { onChange(true) } label: { words }
                    .glassButtonStyle()
            }
        }
        .buttonBorderShape(.capsule)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private var words: some View {
        label.font(.subheadline.weight(.medium))
    }
}

/// What the Places screens say while every kind is switched off.
struct TrailPlaceKindPrompt: View {
    var body: some View {
        Text("Choose a kind of place to look for.")
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .accessibilityIdentifier("places-choose-kind")
    }
}
