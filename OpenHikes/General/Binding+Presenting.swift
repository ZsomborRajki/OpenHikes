//
//  Binding+Presenting.swift
//  OpenHikes
//

import SwiftUI

extension Binding {
    /// This optional as the `Bool` an `alert` or `confirmationDialog` wants,
    /// cleared when the presentation is dismissed, because a value left behind
    /// is a presentation that will not open a second time. The same optional
    /// goes to `presenting:`, so the buttons act on the value the presentation
    /// was built for.
    ///
    /// Only the `false` direction is honoured: SwiftUI never drives this to
    /// `true`, and there would be no value to invent if it did.
    func isPresent<Wrapped>() -> Binding<Bool> where Value == Wrapped? {
        Binding<Bool>(
            get: { wrappedValue != nil },
            set: { presented in
                if !presented { wrappedValue = nil }
            }
        )
    }
}
