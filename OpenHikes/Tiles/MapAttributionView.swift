//
//  MapAttributionView.swift
//  OpenHikes
//
//  The credit line drawn *on the map*, where the OSM Foundation's tile policy
//  asks for it. The same credits on *Map Modes* are no substitute.
//
//  UIKit, because it is positioned against the map's own geometry, and as a
//  subview of the map it costs no SwiftUI body anything.
//
//  One tap target rather than one per credit, because three links inside a line
//  of caption-sized text are neither a comfortable target nor a comprehensible
//  VoiceOver element. It draws ``TileAttribution/compactText`` and speaks
//  ``TileAttribution/plainText``.
//

import Foundation
#if canImport(UIKit)
import UIKit

/// The attribution line, just above the sheet. Rebuilt only when the credits
/// change.
final class MapAttributionView: UIView {
    /// A point under `.caption2`, since this is chrome over a map somebody is
    /// reading, but scaled with Dynamic Type: a legal notice nobody can read
    /// has not been given.
    private static let font = UIFontMetrics(forTextStyle: .caption2)
        .scaledFont(for: .systemFont(ofSize: 10))
    private static let horizontalPadding: CGFloat = 8
    private static let verticalPadding: CGFloat = 3

    private let button = UIButton(type: .system)
    private let label = UILabel()
    private var attribution: TileAttribution?
    private let openURL: (URL) -> Void

    /// `openURL` is injected so a test can watch which license a tap reaches.
    init(openURL: @escaping (URL) -> Void = { url in UIApplication.shared.open(url) }) {
        self.openURL = openURL
        super.init(frame: .zero)
        // Hidden until there is something to credit: a first `nil` changes
        // nothing, so `update(with:)` returns early and would leave an empty
        // pill up.
        isHidden = true
        addGlassBackedButton()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("MapAttributionView is created in code, not from a nib")
    }

    /// The tap target overhangs this view, and UIKit's `hitTest` never reaches
    /// a subview for a point outside its superview.
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        button.frame.contains(point) || super.point(inside: point, with: event)
    }

    /// Shows `attribution`'s credits, or hides the view when MapKit's own
    /// **Legal** link is all there is.
    func update(with attribution: TileAttribution?) {
        guard attribution != self.attribution else { return }
        self.attribution = attribution

        guard let attribution, attribution.hasLinks else {
            isHidden = true
            return
        }
        isHidden = false
        label.text = attribution.compactText
        button.accessibilityLabel = attribution.plainText
        applyAction(for: attribution)
    }

    /// One link opens directly; several become a menu.
    private func applyAction(for attribution: TileAttribution) {
        let links = attribution.credits.compactMap { credit in
            credit.url.map { (title: credit.title, url: $0) }
        }
        guard links.count > 1 else {
            button.menu = nil
            button.showsMenuAsPrimaryAction = false
            let url = links.first?.url
            button.accessibilityHint = String(localized: "Opens the map license in your browser")
            button.removeTarget(nil, action: nil, for: .primaryActionTriggered)
            button.addAction(
                UIAction { [weak self] _ in
                    guard let self, let url else { return }
                    openURL(url)
                },
                for: .primaryActionTriggered
            )
            return
        }
        button.accessibilityHint = String(localized: "Shows the map licenses you can open")
        button.menu = UIMenu(
            children: links.map { link in
                UIAction(title: link.title) { [weak self] _ in
                    self?.openURL(link.url)
                }
            }
        )
        button.showsMenuAsPrimaryAction = true
    }

    /// A glass pill sized to the text, with a taller transparent button
    /// centered over it: the target is never under
    /// ``AccessibilityMetrics/minimumTapTarget``, which the accessibility audit
    /// measures. The button overhangs rather than stretching this view, which
    /// would reserve empty space on the map. ``point(inside:with:)`` keeps the
    /// overhang tappable.
    private func addGlassBackedButton() {
        let glass = MapGlass.view(.capsule)
        // The button is the control, and a background must not swallow its
        // touches.
        glass.isUserInteractionEnabled = false

        label.translatesAutoresizingMaskIntoConstraints = false
        label.font = Self.font
        label.adjustsFontForContentSizeCategory = true
        label.numberOfLines = 0
        label.lineBreakMode = .byWordWrapping
        // The button carries the spoken name.
        label.isAccessibilityElement = false

        button.translatesAutoresizingMaskIntoConstraints = false
        button.accessibilityIdentifier = "map-attribution"

        addSubview(glass)
        glass.contentView.addSubview(label)
        addSubview(button)

        // Exactly the pill once Dynamic Type has grown it past the minimum
        // below, which wins until then. Over the button's own hugging, or it can
        // stay at the minimum, and under the label's, or the minimum stretches
        // the pill.
        let matchesPill = button.heightAnchor.constraint(equalTo: glass.heightAnchor)
        matchesPill.priority = .defaultHigh
        label.setContentHuggingPriority(.required, for: .vertical)

        NSLayoutConstraint.activate([
            glass.leadingAnchor.constraint(equalTo: leadingAnchor),
            // Equal: a view wider than its glass takes the taps of what is beside it.
            glass.trailingAnchor.constraint(equalTo: trailingAnchor),
            glass.topAnchor.constraint(equalTo: topAnchor),
            glass.bottomAnchor.constraint(equalTo: bottomAnchor),

            label.leadingAnchor.constraint(
                equalTo: glass.contentView.leadingAnchor,
                constant: Self.horizontalPadding
            ),
            label.trailingAnchor.constraint(
                equalTo: glass.contentView.trailingAnchor,
                constant: -Self.horizontalPadding
            ),
            label.topAnchor.constraint(
                equalTo: glass.contentView.topAnchor,
                constant: Self.verticalPadding
            ),
            label.bottomAnchor.constraint(
                equalTo: glass.contentView.bottomAnchor,
                constant: -Self.verticalPadding
            ),

            button.leadingAnchor.constraint(equalTo: leadingAnchor),
            button.trailingAnchor.constraint(equalTo: glass.trailingAnchor),
            button.centerYAnchor.constraint(equalTo: glass.centerYAnchor),
            matchesPill,
            button.heightAnchor.constraint(
                greaterThanOrEqualToConstant: AccessibilityMetrics.minimumTapTarget
            ),
        ])
    }
}
#endif
