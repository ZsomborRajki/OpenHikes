//
//  OfflineStorageAlerts.swift
//  OpenHikes
//
//  The two alerts a hike's offline-storage row can raise: a deletion that was
//  refused, and the confirmation in front of the one path that deletes coverage
//  a hike still claims (``OfflineTileDownloader/Phase/needsSpace(_:)``).
//  Dismissing that one by any route cancels the download and leaves every saved
//  map alone.
//

import SwiftUI

private struct OfflineStorageAlerts: ViewModifier {
    let downloader: OfflineTileDownloader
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
        // Not `isPresent()`: dismissing this has to *cancel the download*.
        // Clearing a flag would leave it waiting for an answer nobody will
        // give.
        .alert(
            "Not Enough Space for This Map",
            isPresented: Binding(
                get: { downloader.pendingSpaceShortfall != nil },
                set: { presented in
                    guard !presented, downloader.pendingSpaceShortfall != nil else { return }
                    downloader.cancel()
                }
            ),
            presenting: downloader.pendingSpaceShortfall
        ) { _ in
            Button("Free Up Space", role: .destructive) {
                downloader.confirmReclaimingSpace()
            }
            Button("Cancel", role: .cancel) {
                downloader.cancel()
            }
        } message: { shortfall in
            Text(Self.reclaimMessage(for: shortfall))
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

    /// Names what freeing space costs and whose limit it is, because nobody
    /// expects a map app to have a ceiling unrelated to the phone's free space.
    static func reclaimMessage(for shortfall: OfflineTileDownloader.SpaceShortfall) -> String {
        let limit = ByteCountFormatter.string(fromByteCount: shortfall.limit, countStyle: .file)
        let freeing = ByteCountFormatter.string(
            fromByteCount: shortfall.bytesToFree,
            countStyle: .file
        )
        return String(localized: """
            \(shortfall.licenseHolder) allows \(limit) of saved maps on this device, and that’s \
            used up. Saving this route deletes about \(freeing) of the saved maps you’ve used \
            least recently. Those hikes keep their routes.
            """)
    }
}

extension View {
    func offlineStorageAlerts(
        downloader: OfflineTileDownloader,
        deletionFailure: Binding<StoredTileDeletion.Failure?>
    ) -> some View {
        modifier(OfflineStorageAlerts(downloader: downloader, deletionFailure: deletionFailure))
    }
}
