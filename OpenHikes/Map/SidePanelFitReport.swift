//
//  SidePanelFitReport.swift
//  OpenHikes
//
//  Where the sheet's screens say how tall they would like the side panel to
//  be: see ``SidePanelFit``.
//
//  ``SwiftUICore/View/sidePanelScreen(depth:)`` goes on every screen in the
//  sheet's stack, from ``MapSheet``.
//  ``SwiftUICore/View/fitsSidePanel(clearance:)`` goes on the scroll view a
//  screen is built around, which only the screen can point at, because it often
//  has more than one.
//
//  Only ``MapSidePanel`` supplies a fit. Leave the geometry readers off a
//  sheet altogether, or every frame of a drag measures a panel nobody sees.
//

import SwiftUI

// `nonisolated` for the reason `sheetDepth`'s extension is — see
// `ScreenClaims.swift`.
nonisolated extension EnvironmentValues {
    /// The panel the screens report to, or `nil` in a sheet.
    @Entry var sidePanelFit: SidePanelFit?

    /// How deep in the sheet's stack a screen is: 0 for the root, and `nil` for a
    /// screen no longer on the stack.
    ///
    /// Not ``sheetDepth``, which counts a screen being popped as the first. A pop
    /// builds the screen it is taking away once more, and it would then speak for
    /// the screen the hiker is going back to.
    @Entry var sidePanelDepth: Int?
}

extension View {
    /// Marks one screen of the sheet's stack: names the space its scroll view
    /// measures itself in, says how deep it is, and reports the bars around it.
    ///
    /// - Parameter depth: 0 for the root, and `nil` for a screen whose route has
    ///   left the path.
    func sidePanelScreen(depth: Int?) -> some View {
        modifier(SidePanelScreen(depth: depth))
    }

    /// Marks the scroll view a screen is built around, so the side panel can stand
    /// as tall as what it scrolls. On the `ScrollView`, `List` or `Form` itself.
    ///
    /// A bar the scroll view is given as a safe-area inset is not counted: put it
    /// in the screen's own layout, as *Render isolation, in practice* asks. A
    /// screen without this keeps the height the panel had when it was pushed.
    ///
    /// - Parameter clearance: Room to leave under the last thing scrolled, for a
    ///   plain list, whose last row would end in the panel's rounded corners.
    func fitsSidePanel(clearance: CGFloat = 0) -> some View {
        modifier(SidePanelFitReport(clearance: clearance))
    }
}

private struct SidePanelScreen: ViewModifier {
    let depth: Int?

    @Environment(\.sidePanelFit) private var fit

    func body(content: Content) -> some View {
        if let fit {
            content
                .coordinateSpace(.named(SidePanelFit.screenSpace))
                .environment(\.sidePanelDepth, depth)
                .onGeometryChange(for: CGFloat.self) { proxy in
                    proxy.safeAreaInsets.top + proxy.safeAreaInsets.bottom
                } action: { bars in
                    guard let depth else { return }
                    fit.report(bars: bars, atDepth: depth)
                }
        } else {
            content
        }
    }
}

private struct SidePanelFitReport: ViewModifier {
    /// The two halves of what the scroll view asks for, which arrive apart. A
    /// reference, so that keeping one until the other comes re-runs nothing.
    private final class Reading {
        var screen: Int?
        var beside: CGFloat?
        var scrolled: CGFloat?
    }

    let clearance: CGFloat

    @Environment(\.sidePanelFit) private var fit
    @Environment(\.sidePanelDepth) private var depth
    @State private var reading = Reading()

    func body(content: Content) -> some View {
        if fit != nil {
            measured(content)
        } else {
            content
        }
    }

    private func measured(_ content: Content) -> some View {
        content
            // Not the insets around it: the bars it scrolls under are the screen's
            // to count, and would arrive here a callback apart.
            //
            // `nil` until the scroll view has a height of its own. Before it is laid
            // out a list says it holds nothing, which would close the panel down to
            // its minimum on every push.
            .onScrollGeometryChange(for: CGFloat?.self) { geometry in
                geometry.containerSize.height > 0 ? geometry.contentSize.height : nil
            } action: { _, scrolled in
                reading.scrolled = scrolled
                report()
            }
            // The rest of the screen, in one reading, so the two cannot disagree
            // while the panel moves. `nil` where no screen is named: a sheet over
            // the panel inherits its environment, and must not speak for the screen
            // underneath.
            .onGeometryChange(for: CGFloat?.self) { proxy in
                proxy.bounds(of: .named(SidePanelFit.screenSpace)).map { $0.height - proxy.size.height }
            } action: { beside in
                reading.beside = beside
                report()
            }
    }

    private func report() {
        guard let fit, let depth, let beside = reading.beside, let scrolled = reading.scrolled else { return }
        let screen = reading.screen ?? fit.nameScreen()
        reading.screen = screen
        fit.report(content: beside + scrolled + clearance, from: screen, atDepth: depth)
    }
}
