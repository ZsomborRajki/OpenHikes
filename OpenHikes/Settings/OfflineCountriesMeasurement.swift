//
//  OfflineCountriesMeasurement.swift
//  OpenHikes
//
//  How a screen that shows what the downloaded countries take keeps the figure
//  current: Settings' *Offline Maps* row and the storage page both measure
//  through this one modifier.
//
//  **Again whenever the areas' files change, not when the index's total
//  does**, because a repair puts back a file the index counted all along. The
//  key is ``OfflineCountries/storedRevision``, and a measurement the files
//  changed under is dropped for the one the change starts
//  (``OfflineCountries/measureStoredBytes(_:)``).
//
//  A modifier, so that the read of the revision is in its own body, and a
//  change re-runs this and not the page.
//

import SwiftUI

extension View {
    /// Measures what `countries` take, again whenever their files change and
    /// each time the screen comes back, and hands `show` each figure nothing
    /// newer has overtaken: `nil` where a file's size cannot be read. With no
    /// model to ask, which is a preview, they take nothing.
    func measuringOfflineCountries(
        _ countries: OfflineCountries?,
        show: @escaping @MainActor (Int64?) -> Void
    ) -> some View {
        modifier(OfflineCountriesMeasurement(countries: countries, show: show))
    }
}

private struct OfflineCountriesMeasurement: ViewModifier {
    let countries: OfflineCountries?
    let show: @MainActor (Int64?) -> Void

    func body(content: Content) -> some View {
        content.task(id: countries?.storedRevision) {
            guard let countries else { return show(0) }
            await countries.measureStoredBytes { show($0) }
        }
    }
}
