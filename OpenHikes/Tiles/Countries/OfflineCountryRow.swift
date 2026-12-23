//
//  OfflineCountryRow.swift
//  OpenHikes
//
//  One area in *Offline Maps*: its name, what it costs or how far its download
//  has come, and the one thing to do with it next. The only view that reads a
//  download's progress (*Render isolation, in practice*).
//
//  A downloaded area the switches no longer describe carries the difference
//  under its name, as offers (`OfflineCountries+Extras.swift`).
//

import SwiftUI

struct OfflineCountryRow: View {
    let country: OfflineCountryManifest.Country
    let countries: OfflineCountries
    /// Whether a region is named with its country, as it is anywhere but under
    /// that country.
    var namesCountry = true
    let isSelected: Bool
    /// Whether the list stands over the map: see ``background``.
    var isOverMap = false
    let onSelect: () -> Void

    /// Whether *Try Again* is reading the list, which can take a few seconds.
    @State private var isRetrying = false

    var body: some View {
        let state = countries.rowState(of: country)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Button(action: onSelect) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(namesCountry ? OfflineCountries.fullName(of: country) : OfflineCountries.name(of: country))
                            .foregroundStyle(.primary)
                        Text(state.status)
                            .font(.footnote)
                            .foregroundStyle(state.isFailure ? .red : .secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .accessibilityIdentifier("offline-country-\(country.id)")
                action(state)
            }
            offers
        }
        .listRowBackground(background.map { Rectangle().fill($0) })
        .swipeActions { deletion(in: state) }
        .contextMenu { deletion(in: state) }
    }

    /// What this area lacks of what the switches ask for, to add, and what it
    /// holds beyond them, to delete.
    @ViewBuilder private var offers: some View {
        let addition = countries.addition(to: country.id)
        let removal = countries.removal(from: country.id)
        if addition != nil || removal != nil {
            VStack(alignment: .leading, spacing: 0) {
                if let addition {
                    offer(addition.additionTitle, systemImage: "arrow.down.circle", identifier: "add", role: nil) {
                        countries.extend(country.id)
                    }
                }
                if let removal {
                    offer(removal.removalTitle, systemImage: "minus.circle", identifier: "remove", role: .destructive) {
                        countries.trim(country.id)
                    }
                }
            }
            // An offer's words stand in the middle of a tap target's height, so
            // they are clear of the row's foot without all of its margin.
            .padding(.bottom, -Self.offerFootOverlap)
        }
    }

    /// One offer, the whole line the button. Not a `Label`, whose glyph a list
    /// tints with the accent whatever the button's role.
    private func offer(
        _ title: String,
        systemImage: String,
        identifier: String,
        role: ButtonRole?,
        action: @escaping () -> Void
    ) -> some View {
        Button(role: role, action: action) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: systemImage)
                    .accessibilityHidden(true)
                Text(title)
                    .multilineTextAlignment(.leading)
            }
            .font(.subheadline)
            // Clear of the line above where the words run to a second line.
            .padding(.vertical, Self.offerLinePadding)
            .frame(maxWidth: .infinity, minHeight: AccessibilityMetrics.minimumTapTarget, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.borderless)
        .accessibilityIdentifier("offline-country-\(country.id)-\(identifier)")
    }

    private static let offerFootOverlap: CGFloat = 6
    private static let offerLinePadding: CGFloat = 4

    /// What takes the row's area off the device, and for a download that
    /// stopped, the cancel its ring offered while it ran.
    @ViewBuilder
    private func deletion(in state: OfflineCountryRowState) -> some View {
        if case .failed = state {
            Button("Cancel Download", systemImage: "xmark", role: .destructive) {
                countries.cancel(country.id)
            }
        }
        if countries.isInstalled(country.id) {
            Button("Delete", systemImage: "trash", role: .destructive) {
                countries.delete(country.id)
            }
        }
    }

    @ViewBuilder
    private func action(_ state: OfflineCountryRowState) -> some View {
        let name = OfflineCountries.name(of: country)
        switch state {
        case .waitingForWiFi(let download), .downloading(let download):
            Button {
                countries.cancel(country.id)
            } label: {
                OfflineCountryProgressRing(fraction: download.fraction)
            }
            .buttonStyle(.plain)
            .minimumTapTarget()
            .accessibilityLabel("Cancel Download")
            .accessibilityValue(download.fraction.formatted(.percent.precision(.fractionLength(0))))
        case .checking:
            ProgressView()
                .minimumTapTarget()
        case .failed:
            if isRetrying {
                ProgressView()
                    .minimumTapTarget()
            } else {
                glyphButton("Try Again", systemImage: "arrow.clockwise") {
                    isRetrying = true
                    Task {
                        await countries.retry(country.id)
                        isRetrying = false
                    }
                }
            }
        case let .update(update, _):
            Button("Update") { countries.download(update) }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityLabel("Update \(name)")
        case .damaged:
            glyphButton("Try Again", systemImage: "arrow.clockwise") {
                countries.repair(country.id)
            }
        case .downloaded:
            Image(systemName: "checkmark.circle.fill")
                .font(.title3)
                .foregroundStyle(.green)
                .accessibilityHidden(true)
        case .offered:
            glyphButton("Download \(name)", systemImage: "arrow.down.circle") {
                // As the list off the server has it now: the row's build can be
                // one the server has since deleted.
                countries.downloadListed(country.id)
            }
        }
    }

    private func glyphButton(
        _ label: LocalizedStringResource,
        systemImage: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.title3)
        }
        .buttonStyle(.borderless)
        .minimumTapTarget()
        .accessibilityLabel(Text(label))
    }

    /// The chosen row's tint, or else the card the list's other rows stand on:
    /// the hike detail's over the map (``SwiftUICore/View/placeCardRows(_:)``),
    /// and the system's, `nil`, in Settings.
    ///
    /// Spelled out here because a row's own background is the one drawn, even
    /// `nil`, which is opaque on the side panel.
    private var background: AnyShapeStyle? {
        if isSelected {
            AnyShapeStyle(Color.accentColor.opacity(Self.selectedTint))
        } else if isOverMap {
            AnyShapeStyle(.quaternary)
        } else {
            nil
        }
    }

    private static let selectedTint = 0.12

    static func bytes(_ count: Int64) -> String {
        count.formatted(.byteCount(style: .file))
    }

    static func message(for failure: OfflineCountries.Failure) -> String {
        switch failure {
        case .connection: String(localized: "Couldn’t download. Try again on Wi-Fi.")
        case .space: String(localized: "Not enough free space.")
        case .damaged: String(localized: "The download was damaged. Try again.")
        case .conserving: String(localized: "Turn off Low Power Mode or let the device cool, then try again.")
        }
    }
}

/// How far a download has come, as the system's ring with a stop square in it.
struct OfflineCountryProgressRing: View {
    let fraction: Double

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.secondary.opacity(Self.trackOpacity), lineWidth: Self.lineWidth)
            Circle()
                .trim(from: 0, to: max(fraction, Self.visibleMinimum))
                .stroke(Color.accentColor, style: StrokeStyle(lineWidth: Self.lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
            RoundedRectangle(cornerRadius: 2)
                .fill(Color.accentColor)
                .frame(width: Self.stopSide, height: Self.stopSide)
        }
        .frame(width: Self.side, height: Self.side)
        .animation(.default, value: fraction)
    }

    private static let side: CGFloat = 24
    private static let stopSide: CGFloat = 8
    private static let lineWidth: CGFloat = 2.5
    private static let trackOpacity = 0.3
    /// So a download that has not moved yet still reads as one.
    private static let visibleMinimum = 0.02
}
