//
//  MapControlFade.swift
//  OpenHikes
//
//  How a control floating over the map arrives and leaves.
//

#if os(iOS)
import UIKit

extension UIView {
    /// One figure for every map control, because two that take turns in one slot at
    /// different speeds read as the slot twitching.
    static let mapControlFadeDuration: TimeInterval = 0.25

    /// Shows or withdraws a control floating over the map.
    ///
    /// **Hidden as well as transparent**, because an invisible control still
    /// answers hit tests. Interaction goes at once, not when the fade lands.
    ///
    /// - Parameters:
    ///   - visible: Whether the control should be there.
    ///   - alpha: The opacity it rests at when it is.
    ///   - animated: `false` for a first pass, on a control nobody has seen yet.
    ///   - isStillWithdrawn: Asked when a fade-out lands, and the control is hidden
    ///     only if it answers `true`. Two fades overlap when a push and a pop do,
    ///     and hiding what the next fade brought back would leave a visible control
    ///     that answers no taps.
    func fadeMapControl(
        visible: Bool,
        restingAlpha alpha: CGFloat,
        animated: Bool,
        isStillWithdrawn: @escaping @MainActor () -> Bool
    ) {
        isUserInteractionEnabled = visible
        if visible { isHidden = false }
        let target = visible ? alpha : 0
        guard animated else {
            self.alpha = target
            isHidden = !visible
            return
        }
        Self.animate(withDuration: Self.mapControlFadeDuration) {
            self.alpha = target
        } completion: { _ in
            if isStillWithdrawn() { self.isHidden = true }
        }
    }
}
#endif
