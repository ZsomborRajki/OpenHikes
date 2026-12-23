//
//  MapSheet+OfflineCountries.swift
//  OpenHikes
//
//  *Offline Maps*, pushed onto the sheet from *Map Modes*: see
//  ``OfflineCountriesScreen``.
//

import SwiftUI

extension MapSheet {
    func offlineCountriesDestination(for route: SheetRoute) -> some View {
        OfflineCountriesScreen(
            countries: appModel.offlineCountries,
            locationManager: appModel.locationManager,
            mapController: mapController,
            presentation: presentation,
            list: presentation.session(for: route) { OfflineCountriesListState() }
        )
    }
}
