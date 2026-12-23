//
//  TrailPlaceFilterSection.swift
//  OpenHikes
//
//  What the maker's *Search this area* pill looks for: a chip for each kind
//  of place, the same as *Places Around Trail*'s, because the choice is
//  app-wide (``TrailPlaceFilter``), and the maker's own *Photos* chip
//  (``TrailPlaceFilter/photosShown``).
//
//  The switch beside the heading hides the trail's places, withdraws the pill
//  and keeps them out of the save (``TrailPlaceFilter/placesShown``).
//
//  Its own `View`, or every flip of a switch would be a pass over the whole
//  route in ``TrailDraftView``'s body.
//

import OpenHikesData
import SwiftUI

struct TrailPlaceFilterSection: View {
    let maker: TrailDraftController

    var body: some View {
        let filter = maker.finder.filter
        let placesShown = filter.placesShown
        Section {
            // Here a kind switched off also leaves the drawing.
            if placesShown {
                TrailPlaceKindChips(
                    filter: filter,
                    onChange: { symbol, shows in maker.setShowsPlaces(shows, of: symbol) },
                    // Only for a launch that can ask Commons.
                    onPhotosChange: maker.photos.isAvailable ? { maker.setShowsPhotos($0) } : nil
                )
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
            }
        } header: {
            // The explanation at footnote size: a paragraph in iOS's bold
            // header type reads as a heading of its own.
            VStack(alignment: .leading, spacing: Self.subtitleSpacing) {
                HStack {
                    Text("Search This Area")
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Toggle(
                        "Search This Area",
                        // A closure and not the method itself, for the reason
                        // ``TrailPlacePinSwitch`` gives: the reabstraction
                        // thunk crashes Swift 6.3's IRGen.
                        isOn: Binding(get: { placesShown }, set: { maker.setPlacesShown($0) })
                    )
                    .labelsHidden()
                    .accessibilityIdentifier("trail-places-toggle")
                }
                Group {
                    if placesShown {
                        Text(
                            """
                            Choose which places and photos the search on the map finds \
                            near your trail. Turning one off also hides its pins.
                            """
                        )
                    } else {
                        Text("Places and photos are hidden and won’t be saved with this trail.")
                    }
                }
                .font(.footnote)
                .fontWeight(.regular)
                .accessibilityIdentifier("trail-place-filter-explanation")
            }
            .textCase(nil)
        }
    }

    /// Between the header's title and the explanation under it.
    private static let subtitleSpacing: CGFloat = 2
}
