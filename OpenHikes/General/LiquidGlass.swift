//
//  LiquidGlass.swift
//  OpenHikes
//
//  The app's one description of a glass surface, and the container that makes
//  a group of them render, and blend, as one.
//
//  SwiftUI's own `Glass` is unavailable on visionOS and below iOS 26, so
//  ``GlassSurface`` stands in for it, and every fallback is a branch in this
//  file. Each branch is a `return` rather than a view builder's `if`: a
//  builder would wrap the newer branch in an `AnyView`, on views the map
//  redraws.
//
//  Glass is for controls: buttons, badges and callouts over the map or a
//  chart. The content they act on, such as stat tiles and list rows, stands on
//  ``Color/contentSurface``, because glass drawn on glass reads as neither.
//

import SwiftUI

extension Color {
    /// What content sits on inside a glass sheet. Opaque, because a `Material`
    /// would sample the backdrop that fine details need separating from. For
    /// those elements only, never across the whole sheet.
    static let contentSurface: Color = {
        #if os(macOS)
        Color(nsColor: .windowBackgroundColor)
        #else
        Color(uiColor: .secondarySystemBackground)
        #endif
    }()

    /// What is written on the accent color: the page's own color, because white
    /// on the bright green of the dark appearance is only 1.5 to 1. On glass it
    /// is ``GlassSurface/inkOnAccent``.
    static let onAccent = Color(uiColor: .systemBackground)
}

/// How a piece of glass should be drawn, described without naming `Glass`.
struct GlassSurface: Equatable {
    /// The default surface: adapts to whatever is behind it and stays legible
    /// over map imagery, a chart, or a plain background.
    static let regular = Self()

    /// The see-through surface, for a small control over map imagery. It
    /// frosts far less than ``regular``, so its contents need to be bold
    /// enough to read over whatever the map draws there.
    static let clear = Self(isClear: true)

    private let isClear: Bool
    private var tintColor: Color?
    private var isInteractive = false

    private init(isClear: Bool = false) {
        self.isClear = isClear
    }

    /// Colours the glass without making it opaque. For a meaning the shape
    /// already has, such as a recording's red, not for decoration.
    func tint(_ color: Color?) -> Self {
        var copy = self
        copy.tintColor = color
        return copy
    }

    /// Adds the press response. Only for something tappable: on a static badge
    /// it promises an interaction that isn't there.
    func interactive(_ isEnabled: Bool = true) -> Self {
        var copy = self
        copy.isInteractive = isEnabled
        return copy
    }

    #if !os(visionOS)
    @available(iOS 26.0, *) var resolved: Glass {
        var glass: Glass = isClear ? .clear : .regular
        if let tintColor {
            glass = glass.tint(tintColor)
        }
        if isInteractive {
            glass = glass.interactive()
        }
        return glass
    }
    #endif

    /// What stands in for the glass where there is none: a material with the
    /// tint washed over it, so a recording's red still says what it says.
    func earlierBackground(in shape: some Shape) -> some View {
        ZStack {
            shape.fill(isClear ? .ultraThinMaterial : .regularMaterial)
            if let tintColor {
                shape.fill(tintColor.opacity(Self.earlierTintOpacity))
            }
        }
    }

    /// Enough to read as the colour, and not so much that the text on it loses
    /// contrast.
    private static let earlierTintOpacity = 0.3

    /// What is written on glass tinted with the accent color. A color and never
    /// the `.background` style, which glass blends with its tint until it cannot
    /// be read.
    static var inkOnAccent: Color {
        if #available(iOS 26.0, *) {
            return .onAccent
        } else {
            return earlierInkOnAccent
        }
    }

    /// The same on ``earlierBackground(in:)``, which the tint only washes, so
    /// that the text's own color is the one that stands off it.
    static let earlierInkOnAccent = Color.primary
}

/// Groups the glass shapes inside it, so they are rendered in one pass and
/// blend as they come close. Separate `glassEffect` views each sample what is
/// behind them, so wherever the app puts glass shapes side by side, they go in
/// one of these.
struct GlassStack<Content: View>: View {
    private let spacing: CGFloat?
    private let content: Content

    /// - Parameter spacing: How close two glass shapes must be before they
    ///   merge. `nil` keeps the system's own distance.
    init(spacing: CGFloat? = nil, @ViewBuilder content: () -> Content) {
        self.spacing = spacing
        self.content = content()
    }

    var body: some View {
        #if os(visionOS)
        return content
        #else
        if #available(iOS 26.0, *) {
            return GlassEffectContainer(spacing: spacing) { content }
        } else {
            return content
        }
        #endif
    }
}

/// A break between two groups of toolbar items, so they are drawn as separate
/// pieces of glass. Items sharing a placement are one capsule, in which a
/// destructive button reads as another facet of the navigation one beside it.
struct GlassToolbarSpacer: ToolbarContent {
    /// Has to be the placement the separated items carry, because a spacer
    /// only breaks up the group it is in.
    let placement: ToolbarItemPlacement

    var body: some ToolbarContent {
        #if os(visionOS)
        return ToolbarItem(placement: placement) { EmptyView() }
        #else
        if #available(iOS 26.0, *) {
            return ToolbarSpacer(.fixed, placement: placement)
        } else {
            // No glass to split below 26, and a `body` has to produce some
            // content.
            return ToolbarItem(placement: placement) { EmptyView() }
        }
        #endif
    }
}

extension View {
    /// Draws `shape` behind this view as Liquid Glass, or as a material where
    /// there is none.
    func glassSurface(
        _ surface: GlassSurface,
        in shape: some Shape
    ) -> some View {
        #if os(visionOS)
        return background(.regularMaterial, in: shape)
        #else
        if #available(iOS 26.0, *) {
            return glassEffect(surface.resolved, in: shape)
        } else {
            return background { surface.earlierBackground(in: shape) }
        }
        #endif
    }

    /// Pins `content` to `edge` as chrome over a scrolling screen, with the
    /// system's glass and scroll-edge behaviour from iOS 26 and the `.bar`
    /// material below it.
    func glassBar(
        _ edge: VerticalEdge,
        @ViewBuilder content: () -> some View
    ) -> some View {
        if #available(iOS 26.0, *) {
            return safeAreaBar(edge: edge, content: content)
        } else {
            return safeAreaInset(edge: edge) { content().background(.bar) }
        }
    }

    /// Lets a scroll view's content fade into a progressive blur under the bar
    /// above it, where that bar is glass.
    func softScrollEdgeEffect(for edges: Edge.Set) -> some View {
        #if os(visionOS)
        return self
        #else
        if #available(iOS 26.0, *) {
            return scrollEdgeEffectStyle(.soft, for: edges)
        } else {
            return self
        }
        #endif
    }
}
