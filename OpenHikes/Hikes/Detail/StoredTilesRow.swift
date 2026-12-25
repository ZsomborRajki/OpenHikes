//
//  StoredTilesRow.swift
//  OpenHikes
//
//  The *Offline tiles* row of ``HikeMapCard``. In a file the coverage floor
//  measures, because it decides when to measure the tiles.
//

import SwiftUI

/// What a hike's saved tiles take, and the way to delete them. The size is
/// measured here, so that it redraws this row alone and is forgotten with it.
struct StoredTilesRow: View {
    typealias Measure = @MainActor ([String]) async throws -> Int64

    private static let quietPeriod: Duration = .seconds(5)

    let keys: [String]
    let clock: any Clock<Duration>
    let measure: Measure
    let delete: () -> Void
    /// `nil` until measured.
    @State private var bytes: Int64?

    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 12) {
                Label(String(localized: "Offline tiles"), systemImage: "internaldrive")
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let bytes {
                    Text(bytes.fileSizeText)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Offline tiles")
            .accessibilityValue(bytes.map(\.fileSizeText) ?? String(localized: "Measuring"))

            Button(
                role: .destructive,
                action: delete
            ) {
                Label("Delete", systemImage: "trash")
                    .labelStyle(.iconOnly)
                    .font(.caption.weight(.medium))
            }
            .glassButtonStyle()
            .controlSize(.small)
            .minimumTapTarget()
            .accessibilityLabel("Delete this hike’s offline tiles")
            .accessibilityIdentifier("delete-offline-tiles-button")
        }
        .frame(minHeight: StatCardMetrics.rowMinimumHeight)
        .task(id: keys.count, priority: .utility) {
            do {
                // So that a run of tiles being saved is measured once.
                if bytes != nil { try await clock.sleep(for: Self.quietPeriod) }
                let measured = try await measure(keys)
                try Task.checkCancellation()
                bytes = measured
            } catch {
                // Cancelled: the row has gone, or another count is measured.
            }
        }
    }
}
