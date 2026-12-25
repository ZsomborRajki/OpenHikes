//
//  FailureAlert.swift
//  OpenHikes
//

import SwiftUI

extension View {
    /// An alert for a failure: what failed as its title, and under it what to
    /// do next, for a failure that says. SwiftUI's
    /// `alert(isPresented:error:actions:)` leaves the `recoverySuggestion` out.
    func failureAlert<Failure: LocalizedError, Actions: View>(
        isPresented: Binding<Bool>,
        error: Failure?,
        @ViewBuilder actions: () -> Actions
    ) -> some View {
        alert(isPresented: isPresented, error: error) { _ in
            actions()
        } message: { failure in
            if let suggestion = failure.recoverySuggestion {
                Text(suggestion)
            }
        }
    }
}
