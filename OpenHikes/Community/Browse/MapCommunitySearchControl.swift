//
//  MapCommunitySearchControl.swift
//  OpenHikes
//
//  *Search this area*: the pill that stands at the top of the map for as long
//  as the *Community* tab is selected, and the caption under it. When it may
//  ask, and why nothing asks by itself: ``CommunityQueryPolicy``.
//
//  Above the zoom ceiling it is dimmed and not taken away: the list says why.
//  Nothing else disables it but a search in flight. A rate-limited
//  OpenStreetMap leaves the published hikes to ask for, so then it only gets a
//  caption.
//
//  The caption is what ``CuratedTrailNotice`` says. It clears the weather
//  badge, which SwiftUI draws under this strip from another hierarchy, by
//  keeping the badge's distance from the top of the safe area.
//
//  UIKit rather than a SwiftUI overlay: an overlay would put every change of
//  the pill through the body that draws the map, the badge and the sheet.
//

import Foundation
import MapKit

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

/// The pill itself: its look and its action.
/// ``MapView/placeInAreaSearchStrip(_:on:alignedTo:)`` says where it sits.
///
/// The *Community* tab, the trail maker and *Places Around Trail* each have
/// one. What is asked, what the caption says and when the pill is up are the
/// caller's.
final class MapAreaSearchView: UIView {
    /// What UI automation calls the three things in here. The caller's, because
    /// one map holds several of these.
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

    private let identifiers: Identifiers
    private let onTap: () -> Void
    private let onDismissNotice: () -> Void
    private var button: UIButton?
    /// The caption's capsule, hidden until there is something to say.
    private var noticeView: UIView?
    private var noticeLabel: UILabel?
    private var noticeIcon: UIImageView?
    private var dismissButton: MapNoticeDismissButton?

    init(
        identifiers: Identifiers,
        onTap: @escaping () -> Void,
        onDismissNotice: @escaping () -> Void
    ) {
        self.identifiers = identifiers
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

    /// The *x* that takes the caption off. On an answer as well as on a
    /// warning, so that it is always in the same place.
    private func buildDismissButton() -> MapNoticeDismissButton {
        var configuration = UIButton.Configuration.plain()
        configuration.image = Self.noticeSymbol(named: "xmark")
        configuration.baseForegroundColor = .secondaryLabel
        configuration.contentInsets = .zero

        let dismiss = MapNoticeDismissButton(
            configuration: configuration,
            primaryAction: UIAction { [onDismissNotice] _ in onDismissNotice() }
        )
        dismiss.translatesAutoresizingMaskIntoConstraints = false
        dismiss.setContentHuggingPriority(.required, for: .horizontal)
        dismiss.setContentCompressionResistancePriority(.required, for: .horizontal)
        dismiss.accessibilityLabel = String(localized: "Dismiss")
        dismiss.accessibilityIdentifier = identifiers.dismiss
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

        let searchButton = UIButton(
            configuration: configuration,
            primaryAction: UIAction { [onTap] _ in onTap() }
        )
        searchButton.translatesAutoresizingMaskIntoConstraints = false
        searchButton.titleLabel?.adjustsFontForContentSizeCategory = true
        searchButton.accessibilityIdentifier = identifiers.button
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
        label.accessibilityIdentifier = identifiers.notice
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

extension MapView.Coordinator {
    /// Observes the browser and shows, hides, dims, spins or captions the pill,
    /// with no SwiftUI view evaluated.
    ///
    /// `animated` is false for the first pass alone, which arranges a control
    /// nobody has seen yet.
    func observeAreaSearch(_ browser: CommunityBrowser, animated: Bool = false) {
        applyAreaSearchVisibility(animated: animated)
        reobserving(self, browser) {
            _ = browser.isBrowsing
            _ = browser.isTooFarOut
            _ = browser.curatedNotice
            _ = browser.isSearching
        } onChange: { coordinator, model in
            coordinator.observeAreaSearch(model, animated: true)
        }
    }

    /// Takes the *Search this area* pill off the map while a callout is open,
    /// and puts it back when one closes. MapKit draws a callout *above* its
    /// pin, so near the top of the map it opens underneath the pill, which
    /// would take the tap that opens the gallery.
    func withdrawAreaSearchForCallout(open: Bool) {
        guard hasOpenCallout != open else { return }
        hasOpenCallout = open
        applyAreaSearchVisibility(animated: true)
        // The maker's pill and *Places Around Trail*'s stand in the same strip.
        applyTrailPointSearchVisibility(animated: true)
        applyPlacesAroundSearchVisibility(animated: true)
    }

    /// Asks the map itself whether a callout is still up. Taking a selected
    /// annotation off the map closes its callout, and MapKit does not reliably
    /// report that as a deselection: the pill would stay away for the rest of
    /// the session. So this is called wherever annotations are removed.
    ///
    /// `canShowCallout`, because a route dot left selected has nothing drawn
    /// above it.
    func refreshOpenCallout(on mapView: MKMapView) {
        let open = mapView.selectedAnnotations.contains { annotation in
            mapView.view(for: annotation)?.canShowCallout == true
        }
        withdrawAreaSearchForCallout(open: open)
    }

    /// Takes the *Community* tab's pill off the map while a trail is being
    /// drawn, and puts it back when the maker closes. The tab stays selected
    /// under a pushed screen, so without this there would be two pills in the
    /// one strip.
    func withdrawAreaSearchForDrawing(_ drawing: Bool) {
        guard isDrawingTrail != drawing else { return }
        isDrawingTrail = drawing
        applyAreaSearchVisibility(animated: true)
    }

    /// The same for *Places Around Trail*, which has a pill of its own there.
    func withdrawAreaSearchForPlacesAround(_ browsing: Bool) {
        guard placesAroundMap.isBrowsing != browsing else { return }
        placesAroundMap.isBrowsing = browsing
        applyAreaSearchVisibility(animated: true)
    }

    /// Whether the *Community* tab's pill belongs on the map: while the tab is
    /// selected, and nothing else needs the strip. The first-run tip about the
    /// pill reads this too (`MapTipCards.swift`).
    var isAreaSearchOffered: Bool {
        community?.isBrowsing == true && !hasOpenCallout && !isDrawingTrail
            && !placesAroundMap.isBrowsing
    }

    private func applyAreaSearchVisibility(animated: Bool) {
        #if os(iOS)
        guard let areaSearchControl else { return }
        let visible = isAreaSearchOffered
        let searching = community?.isSearching == true
        areaSearchControl.isSearching = searching
        areaSearchControl.isEnabled = community?.isTooFarOut != true && !searching
        // Cleared along with the pill when the tab goes, so the caption never
        // outlives the list it is about.
        areaSearchControl.notice = visible ? community?.curatedNotice?.caption : nil
        areaSearchControl.fadeMapControl(visible: visible, restingAlpha: 1, animated: animated) { [weak self] in
            guard let self else { return false }
            return community?.isBrowsing != true
        }
        // The tip waits for the first answer rather than sitting over the
        // spinner.
        syncMapTips(animated: animated)
        #endif
    }
}

#if os(iOS)
extension MapView {
    /// How much room a *Search this area* pill leaves on each side: enough for
    /// MapKit's compass on the trailing edge, which cannot be anchored against,
    /// and the same on the leading edge to keep the pill centered.
    private static let areaSearchSideClearance: CGFloat = 56

    /// *Search this area*, centered at the top of the map, where the sheet
    /// never reaches it.
    ///
    /// The tap tells the browser what is on screen first, with the sheet where
    /// it is now: a settle measures the map above the sheet's middle detent,
    /// and the hiker may have lowered it since. See
    /// `MapCoordinator+AreaSearchRegion.swift`.
    func addAreaSearchControl(
        to mapView: MKMapView,
        _ coordinator: Coordinator,
        alignedTo guide: UILayoutGuide
    ) {
        let control = MapAreaSearchView(
            identifiers: .community,
            onTap: { [community, weak coordinator, weak mapView] in
                if let coordinator, let mapView {
                    community.regionDidSettle(
                        coordinator.areaSearchRegionForTap(of: mapView, within: CommunityQueryPolicy.isWithinCeiling)
                    )
                }
                coordinator?.controlUsed(retiring: SearchThisAreaTip())
                community.searchVisibleArea()
            },
            onDismissNotice: { [community] in community.dismissCuratedNotice() }
        )
        placeInAreaSearchStrip(control, on: mapView, alignedTo: guide)
        coordinator.areaSearchControl = control
    }

    /// Puts a *Search this area* pill in the strip at the top of the map,
    /// hidden until its first visibility pass. Every pill is placed here, so
    /// that they cannot drift apart. Between side clearances rather than at a
    /// fixed width, so that a long translation truncates and does not slide
    /// under the compass.
    func placeInAreaSearchStrip(
        _ control: MapAreaSearchView,
        on mapView: MKMapView,
        alignedTo guide: UILayoutGuide
    ) {
        control.translatesAutoresizingMaskIntoConstraints = false
        control.isHidden = true
        control.alpha = 0
        mapView.addSubview(control)

        NSLayoutConstraint.activate([
            control.topAnchor.constraint(equalTo: guide.topAnchor, constant: Self.controlInset),
            control.leadingAnchor.constraint(
                equalTo: guide.leadingAnchor,
                constant: Self.areaSearchSideClearance
            ),
            control.trailingAnchor.constraint(
                equalTo: guide.trailingAnchor,
                constant: -Self.areaSearchSideClearance
            ),
        ])
        control.keepNoticeClear(of: guide.topAnchor)
    }
}
#endif
