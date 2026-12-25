//
//  MapAreaSearchView.swift
//  OpenHikes
//
//  One *Search this area* pill and caption for the map. UIKit keeps a
//  change of caption or spinner out of the SwiftUI body that draws the map,
//  the weather badge and the sheet.
//

import Foundation

#if os(iOS)
import UIKit

/// Widens `rect` to a finger's size in both directions, around its center. Used
/// by the hit test and by the accessibility frame, which have to agree.
private func fingerSized(_ rect: CGRect) -> CGRect {
    let target = AccessibilityMetrics.minimumTapTarget
    return rect.insetBy(
        dx: -max(0, (target - rect.width) / 2),
        dy: -max(0, (target - rect.height) / 2)
    )
}

/// The caption's *x*, drawn at a caption's size and reached at a finger's.
///
/// A subclass, because a view's accessibility frame is recomputed on every
/// layout and a value assigned from outside is lost. Switch Control, Voice
/// Control and the accessibility audit go by this frame, not by
/// ``MapAreaSearchView/hitTest(_:with:)``.
private final class MapNoticeDismissButton: UIButton {
    override var accessibilityFrame: CGRect {
        get { UIAccessibility.convertToScreenCoordinates(fingerSized(bounds), in: self) }
        set { super.accessibilityFrame = newValue }
    }
}

/// The map changes the pill's search in place as screens come and go.
final class MapAreaSearchView: UIView {
    /// What UI automation calls the three elements for each search.
    struct Identifiers: Equatable, Sendable {
        let button: String
        let notice: String
        let dismiss: String

        static let community = Self(
            button: "community-search-this-area",
            notice: "community-curated-notice",
            dismiss: "community-curated-notice-dismiss"
        )
        static let trailPoints = Self(
            button: "trail-draft-search-this-area",
            notice: "trail-draft-search-notice",
            dismiss: "trail-draft-search-notice-dismiss"
        )
        static let placesAround = Self(
            button: "places-around-search-this-area",
            notice: "places-around-search-notice",
            dismiss: "places-around-search-notice-dismiss"
        )
    }

    /// The pill's glyph. `nonisolated`, because ``SearchThisAreaTip`` draws it
    /// too and a tip is not main-actor isolated.
    nonisolated static let symbolName = "arrow.trianglehead.clockwise"
    private static let symbolPointSize: CGFloat = 15
    private static let horizontalPadding: CGFloat = 14
    private static let height = MapGlassPill.controlSize

    /// How close under the pill the caption may sit where there is no badge to
    /// clear. See ``badgeClearance``.
    private static let noticeSpacing: CGFloat = 6
    /// How far down the safe area anything hung under this pill has to start to
    /// clear the weather badge: the caption, and the first-run tip about the
    /// pill (`MapTipCards.swift`).
    ///
    /// Worked out from the numbers that place the badge, because it is a
    /// SwiftUI overlay and there is nothing here to constrain against.
    static let badgeClearance =
        WeatherBadge.topPadding + AccessibilityMetrics.minimumTapTarget + noticeSpacing
    private static let noticePadding: CGFloat = 10
    private static let noticeVerticalPadding: CGFloat = 5
    private static let noticeCornerRadius: CGFloat = 12
    private static let noticeSymbolPointSize: CGFloat = 11

    var identifiers: Identifiers? {
        didSet {
            guard identifiers != oldValue else { return }
            button?.accessibilityIdentifier = identifiers?.button
            noticeLabel?.accessibilityIdentifier = identifiers?.notice
            dismissButton?.accessibilityIdentifier = identifiers?.dismiss
        }
    }

    private let onTap: () -> Void
    private let onDismissNotice: () -> Void
    private var button: UIButton?
    /// The caption's capsule, hidden until there is something to say.
    private var noticeView: UIView?
    private var noticeLabel: UILabel?
    private var noticeIcon: UIImageView?
    private var dismissButton: MapNoticeDismissButton?

    init(
        onTap: @escaping () -> Void,
        onDismissNotice: @escaping () -> Void
    ) {
        self.onTap = onTap
        self.onDismissNotice = onDismissNotice
        super.init(frame: .zero)
        buildHierarchy()
    }

    /// Whether a tap would ask anything. The configuration dims the pill
    /// itself, from the base foreground color. ``notice`` never writes this.
    var isEnabled: Bool {
        get { button?.isEnabled ?? false }
        set { button?.isEnabled = newValue }
    }

    /// Whether a search is in flight, drawn as a spinner in place of the glyph.
    /// The configuration's own indicator, which stands where the image was and
    /// keeps the pill's width.
    var isSearching = false {
        didSet {
            guard isSearching != oldValue else { return }
            button?.configuration?.showsActivityIndicator = isSearching
            // The spinner has to be said too. As a value, because a button
            // whose label changed would be read out as another control.
            button?.accessibilityValue = isSearching
                ? String(localized: "Searching")
                : nil
        }
    }

    /// One line under the pill, or `nil` for none. The same value arrives
    /// repeatedly, during a pan as well, so an unchanged one does nothing.
    var notice: MapCaptionNotice? {
        didSet {
            guard notice != oldValue else { return }
            noticeLabel?.text = notice?.text
            if let notice {
                noticeIcon?.image = Self.noticeSymbol(named: notice.symbolName)
                noticeIcon?.tintColor = notice.isWarning ? .systemOrange : .secondaryLabel
            }
            noticeView?.isHidden = notice == nil
        }
    }

    private static func noticeSymbol(named name: String) -> UIImage? {
        UIImage(
            systemName: name,
            withConfiguration: UIImage.SymbolConfiguration(
                pointSize: noticeSymbolPointSize,
                weight: .semibold
            )
        )
    }

    /// A push can change what the same button does between touch down and
    /// release. A keyboard or accessibility activation has no touch down.
    private func bind(_ action: @escaping () -> Void, to control: UIButton) {
        var pressedFor: Identifiers?
        let begin = UIAction { [weak self] _ in pressedFor = self?.identifiers }
        let cancel = UIAction { _ in pressedFor = nil }
        let activate = UIAction { [weak self] _ in
            defer { pressedFor = nil }
            guard let current = self?.identifiers, pressedFor == nil || pressedFor == current else { return }
            action()
        }
        control.addAction(begin, for: .touchDown)
        control.addAction(cancel, for: [.touchCancel, .touchUpOutside])
        control.addAction(activate, for: .primaryActionTriggered)
    }

    /// The *x* that takes the caption off. On an answer as well as on a
    /// warning, so that it is always in the same place.
    private func buildDismissButton() -> MapNoticeDismissButton {
        var configuration = UIButton.Configuration.plain()
        configuration.image = Self.noticeSymbol(named: "xmark")
        configuration.baseForegroundColor = .secondaryLabel
        configuration.contentInsets = .zero

        let dismiss = MapNoticeDismissButton(configuration: configuration, primaryAction: nil)
        bind(onDismissNotice, to: dismiss)
        dismiss.translatesAutoresizingMaskIntoConstraints = false
        dismiss.setContentHuggingPriority(.required, for: .horizontal)
        dismiss.setContentCompressionResistancePriority(.required, for: .horizontal)
        dismiss.accessibilityLabel = String(localized: "Dismiss")
        dismissButton = dismiss
        return dismiss
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("MapAreaSearchView is created in code only")
    }

    /// Only the button and the caption's *x* answer a touch. The view is as
    /// wide as its strip, and the map must go on answering taps in the empty
    /// parts of it.
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard isUserInteractionEnabled, !isHidden else { return nil }
        if let button, button.point(inside: convert(point, to: button), with: event) {
            return button
        }
        guard let dismiss = dismissButton, noticeView?.isHidden == false,
              dismissTarget(around: dismiss).contains(point) else { return nil }
        return dismiss
    }

    /// The *x*'s touch area, in this view's own space. Widened here and not by
    /// padding the button, which would make the caption's capsule as tall as a
    /// finger. The pill is tested first, so this cannot take a tap from it.
    private func dismissTarget(around dismiss: UIButton) -> CGRect {
        fingerSized(convert(dismiss.bounds, from: dismiss))
    }

    /// Holds the caption clear of the weather badge. Takes the top of the safe
    /// area, the space the badge is placed in: see ``badgeClearance``.
    func keepNoticeClear(of safeAreaTop: NSLayoutYAxisAnchor) {
        noticeView?.topAnchor.constraint(
            greaterThanOrEqualTo: safeAreaTop,
            constant: Self.badgeClearance
        ).isActive = true
    }

    private func buildHierarchy() {
        var configuration = UIButton.Configuration.plain()
        configuration.image = UIImage(
            systemName: Self.symbolName,
            withConfiguration: UIImage.SymbolConfiguration(
                pointSize: Self.symbolPointSize,
                weight: .semibold
            )
        )
        configuration.title = String(localized: "Search this area")
        // The label's own color, as on the map's other controls: a `.plain`
        // configuration would take the app's green, over a map that is often
        // green. The *base* foreground, so that the disabled color is still
        // derived from it.
        configuration.baseForegroundColor = .label
        configuration.imagePadding = 6
        configuration.contentInsets = NSDirectionalEdgeInsets(
            top: 0,
            leading: Self.horizontalPadding,
            bottom: 0,
            trailing: Self.horizontalPadding
        )
        configuration.titleLineBreakMode = .byTruncatingTail

        let searchButton = UIButton(configuration: configuration, primaryAction: nil)
        bind(onTap, to: searchButton)
        searchButton.translatesAutoresizingMaskIntoConstraints = false
        searchButton.titleLabel?.adjustsFontForContentSizeCategory = true
        button = searchButton

        let glass = MapGlass.view(.capsule)
        glass.contentView.addSubview(searchButton)

        let noticeCapsule = buildNotice()
        addSubview(glass)
        addSubview(noticeCapsule)

        // The caption starts at the *lower* of two edges, the pill's and the
        // badge's, which a stack's one spacing cannot say. The `>=` constraints
        // are the two floors, and the optional one pulls the caption up against
        // whichever is lower.
        let hugsPill = noticeCapsule.topAnchor.constraint(
            equalTo: glass.bottomAnchor,
            constant: Self.noticeSpacing
        )
        hugsPill.priority = .defaultLow

        NSLayoutConstraint.activate([
            glass.topAnchor.constraint(equalTo: topAnchor),
            glass.centerXAnchor.constraint(equalTo: centerXAnchor),
            glass.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor),
            glass.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            glass.heightAnchor.constraint(greaterThanOrEqualToConstant: Self.height),
            noticeCapsule.topAnchor.constraint(
                greaterThanOrEqualTo: glass.bottomAnchor,
                constant: Self.noticeSpacing
            ),
            hugsPill,
            noticeCapsule.centerXAnchor.constraint(equalTo: centerXAnchor),
            noticeCapsule.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor),
            noticeCapsule.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            bottomAnchor.constraint(equalTo: noticeCapsule.bottomAnchor),
            searchButton.leadingAnchor.constraint(equalTo: glass.contentView.leadingAnchor),
            searchButton.trailingAnchor.constraint(equalTo: glass.contentView.trailingAnchor),
            searchButton.topAnchor.constraint(equalTo: glass.contentView.topAnchor),
            searchButton.bottomAnchor.constraint(equalTo: glass.contentView.bottomAnchor),
        ])
    }

    /// The caption's own glass. Rounded rather than a capsule, because it wraps
    /// to two lines at the larger text sizes.
    private func buildNotice() -> UIView {
        let icon = UIImageView()
        noticeIcon = icon
        icon.setContentHuggingPriority(.required, for: .horizontal)
        icon.setContentCompressionResistancePriority(.required, for: .horizontal)
        // The sentence says everything this glyph does, and VoiceOver would
        // announce the caption twice.
        icon.isAccessibilityElement = false

        let label = UILabel()
        label.font = UIFont.preferredFont(forTextStyle: .caption1)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .label
        label.numberOfLines = 2
        noticeLabel = label

        let sentence = UIStackView(arrangedSubviews: [icon, label])
        sentence.axis = .horizontal
        sentence.alignment = .firstBaseline
        sentence.spacing = 5

        let row = UIStackView(arrangedSubviews: [sentence, buildDismissButton()])
        row.axis = .horizontal
        // Centered, because the *x* has no baseline and stands beside two lines
        // at the larger text sizes.
        row.alignment = .center
        row.spacing = Self.noticePadding
        row.translatesAutoresizingMaskIntoConstraints = false

        let glass = MapGlass.view(.rounded(Self.noticeCornerRadius))
        glass.contentView.addSubview(row)
        glass.isHidden = true
        noticeView = glass

        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(
                equalTo: glass.contentView.leadingAnchor,
                constant: Self.noticePadding
            ),
            row.trailingAnchor.constraint(
                equalTo: glass.contentView.trailingAnchor,
                constant: -Self.noticePadding
            ),
            row.topAnchor.constraint(
                equalTo: glass.contentView.topAnchor,
                constant: Self.noticeVerticalPadding
            ),
            row.bottomAnchor.constraint(
                equalTo: glass.contentView.bottomAnchor,
                constant: -Self.noticeVerticalPadding
            ),
        ])
        return glass
    }
}
#endif
