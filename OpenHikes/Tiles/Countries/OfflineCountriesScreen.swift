//
//  OfflineCountriesScreen.swift
//  OpenHikes
//
//  *Offline Maps*, pushed into the map sheet from *Map Modes*: the list of
//  countries over the map, with every country outlined behind it and the
//  downloaded ones filled, so a hiker sees whether the stretch of a trail over
//  a border is in a download.
//

import CoreLocation
import SwiftUI

struct OfflineCountriesScreen: View {
    let countries: OfflineCountries
    let locationManager: LocationManager
    let mapController: MapController
    /// The sheet the list is in, for the height it stands at. Only the coarse
    /// flag is read here, so a drag re-runs this once it settles.
    let presentation: SheetPresentation
    /// Kept by ``presentation``, so a turn of the phone keeps it.
    let list: OfflineCountriesListState

    @State private var token: Int?
    @State private var selectedID: String?
    @State private var near: CLLocationCoordinate2D?

    var body: some View {
        OfflineCountriesList(
            countries: countries,
            state: list,
            near: near,
            selectedID: selectedID,
            isOverMap: true,
            hasFullHeight: presentation.isFullHeight,
            onSearch: presentation.makeRoomToSearch
        ) { country in
            select(country.id, framing: true)
        }
        .scrollContentBackground(.hidden)
        .navigationTitle("Offline Maps")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .onAppear(perform: attach)
        .onDisappear(perform: detach)
        .onChange(of: countries.catalogRevision) { showOutlines() }
        .task { await countries.refreshList() }
    }

    private func attach() {
        // Once: the hiker's position moving under an open list must not reorder
        // it.
        near = locationManager.coordinate
        token = countries.outlines.attach { id in select(id, framing: false) }
        showOutlines()
    }

    /// Gives the map back, unless another screen has claimed it since.
    private func detach() {
        guard let token else { return }
        self.token = nil
        countries.outlines.detach(token: token)
    }

    private func showOutlines() {
        guard let token else { return }
        countries.outlines.show(
            countries.listed,
            installed: Set(countries.installed.keys),
            selected: selectedID,
            token: token
        )
    }

    /// Chooses a country's row, and with `framing`, for a row's tap, moves the
    /// map to the whole of it.
    private func select(_ id: String, framing: Bool) {
        selectedID = id
        showOutlines()
        guard framing, let country = countries.listedCountry(id) else { return }
        presentation.makeRoomForTheMap()
        mapController.show(country.framingRegion)
    }
}
