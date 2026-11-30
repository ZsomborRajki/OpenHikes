//
//  OfflineCountriesMeasurement.swift
//  OpenHikes
//
//  How a screen that shows what the downloaded countries take keeps the
//  figure current: Settings' *Offline Maps* row and the storage page both
//  measure through this one modifier, so what they measure again by is
//  written once, and `OfflineCountriesStoredBytesTests` hosts it as they do.
//
//  **Again whenever the areas' files change, not when the index's total
//  does** (#1717). A repair puts back a file the index counted all along
//  and leaves that total as it was, so a screen keyed to it kept the figure
//  from without the file until it was opened again. The key is
//  ``OfflineCountries/storedRevision``, and a measurement the files changed
//  under is dropped for the one the change starts
//  (``OfflineCountries/measureStoredBytes(_:)``).
//
//  A modifier rather than a `.task` on each screen also keeps the read of the
//  revision in its own body, so a change re-runs this and not the page.
//

import SwiftUI

extension View {
    /// Measures what `countries` take, again whenever their files change and
    /// each time the screen comes back, and hands each figure nothing newer
    /// has overtaken to `show`: `nil` where a file's size cannot be read.
    /// Where there is no model to ask, which is a preview, they take nothing:
    /// a total that waited on them would never be drawn.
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
