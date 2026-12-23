//
//  OfflineStorageAlert.swift
//  OpenHikes
//
//  The alert a hike's offline-storage row can raise: a deletion that was
//  refused.
//

import SwiftUI

private struct OfflineStorageAlert: ViewModifier {
    @Binding var deletionFailure: StoredTileDeletion.Failure?

    func body(content: Content) -> some View {
        content
        .alert(
            "Couldn’t Delete Offline Tiles",
            isPresented: $deletionFailure.isPresent(),
            presenting: deletionFailure
        ) { _ in
            Button("OK", role: .cancel) { /* dismiss */ }
        } message: { failure in
            Text(Self.deletionMessage(for: failure))
        }
    }

    /// Says which half of the deletion refused: one was never attempted, the
    /// other was taken back. Both leave every tile on the device.
    static func deletionMessage(for failure: StoredTileDeletion.Failure) -> String {
        switch failure {
        case .claimsUnreadable:
            String(localized: """
                OpenHikes couldn’t read the other hikes’ offline coverage. \
                No tiles were deleted.
                """)
        case .notSaved:
            String(localized: """
                OpenHikes couldn’t record the change, so no tiles were deleted. \
                This hike’s saved map is still on your device. Try again.
                """)
        }
    }
}

extension View {
    func offlineStorageAlert(deletionFailure: Binding<StoredTileDeletion.Failure?>) -> some View {
        modifier(OfflineStorageAlert(deletionFailure: deletionFailure))
    }
}
