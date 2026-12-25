//
//  MapGlassPill.swift
//  OpenHikes
//
//  What the map's glyph pills are made of: capsules of glass, one per button,
//  stacked in a container that merges them into one shape. Pills take turns in
//  one slot, so a difference between them would be a slot that changes size.
//

#if os(iOS)
import UIKit

enum MapGlassPill {
    /// The height every floating control on this map shares: the audit's minimum,
    /// so a control is exactly as big as it has to be to be hit.
    static let controlSize = AccessibilityMetrics.minimumTapTarget
    /// Over the 4pt gap between the buttons, so their glass merges into one shape
    /// while each button stays a target of its own.
    private static let glassMergeSpacing: CGFloat = 10
    private static let buttonSpacing: CGFloat = 4
    private static let symbolPointSize: CGFloat = 17

    static func symbol(_ name: String) -> UIImage? {
        UIImage(
            systemName: name,
            withConfiguration: UIImage.SymbolConfiguration(
                pointSize: symbolPointSize,
                weight: .medium
            )
        )
    }

    /// A glyph-only button with a spoken name of its own, and no glass or size: it
    /// fills what it is put in. No `color` leaves the glyph in the tint around it.
    static func glyphButton(
        symbol: String,
        label: String,
        identifier: String,
        color: UIColor? = nil,
        action: @escaping () -> Void
    ) -> UIButton {
        var configuration = UIButton.Configuration.plain()
        configuration.image = Self.symbol(symbol)
        configuration.baseForegroundColor = color
        let button = UIButton(
            configuration: configuration,
            primaryAction: UIAction { _ in action() }
        )
        button.translatesAutoresizingMaskIntoConstraints = false
        button.accessibilityLabel = label
        button.accessibilityIdentifier = identifier
        return button
    }

    /// One glass capsule with a ``glyphButton(symbol:label:identifier:color:action:)``
    /// inside it, sized to ``AccessibilityMetrics/minimumTapTarget`` and not to its
    /// symbol. Both halves are handed back, for a pill that re-dresses a button in
    /// place.
    static func button(
        symbol: String,
        label: String,
        identifier: String,
        action: @escaping () -> Void
    ) -> (glass: UIVisualEffectView, button: UIButton) {
        let button = glyphButton(symbol: symbol, label: label, identifier: identifier, action: action)
        let glass = MapGlass.view(.capsule)
        glass.contentView.addSubview(button)

        NSLayoutConstraint.activate([
            glass.widthAnchor.constraint(equalToConstant: controlSize),
            glass.heightAnchor.constraint(equalToConstant: controlSize),
            button.leadingAnchor.constraint(equalTo: glass.contentView.leadingAnchor),
            button.trailingAnchor.constraint(equalTo: glass.contentView.trailingAnchor),
            button.topAnchor.constraint(equalTo: glass.contentView.topAnchor),
            button.bottomAnchor.constraint(equalTo: glass.contentView.bottomAnchor),
        ])
        return (glass, button)
    }

    /// Stacks `capsules` top to bottom, or side by side, in one glass container
    /// that fills `host`. A hidden capsule leaves the stack, so the pill is only as
    /// tall as what it offers.
    static func install(_ capsules: [UIView], in host: UIView, axis: NSLayoutConstraint.Axis = .vertical) {
        let container = MapGlass.container(spacing: glassMergeSpacing)

        let stack = UIStackView(arrangedSubviews: capsules)
        stack.axis = axis
        stack.spacing = buttonSpacing
        stack.translatesAutoresizingMaskIntoConstraints = false

        host.addSubview(container)
        container.contentView.addSubview(stack)

        NSLayoutConstraint.activate([
            container.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            container.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            container.topAnchor.constraint(equalTo: host.topAnchor),
            container.bottomAnchor.constraint(equalTo: host.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: container.contentView.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: container.contentView.trailingAnchor),
            stack.topAnchor.constraint(equalTo: container.contentView.topAnchor),
            stack.bottomAnchor.constraint(equalTo: container.contentView.bottomAnchor),
        ])
    }
}
#endif
