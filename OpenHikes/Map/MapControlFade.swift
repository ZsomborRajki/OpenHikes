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
    /// answers hit tests. Interaction goes at once, not when the fade lands, where
    /// it tells whether the control is still withdrawn. So nothing else may switch
    /// it back on.
    ///
    /// - Parameters:
    ///   - visible: Whether the control should be there.
    ///   - alpha: The opacity it rests at when it is.
    ///   - animated: `false` for a first pass alone, on a control nobody has seen
    ///     yet. Repeated as the observation is renewed, it hides a control in the
    ///     first frame of its fade-out.
    func fadeMapControl(visible: Bool, restingAlpha alpha: CGFloat, animated: Bool) {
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
            // Two fades overlap when a push and a pop do. A fade-out hides nothing
            // the next one brought back, and a fade-in nothing that is on its way
            // out, as a tip card taken off while it arrives is.
            if !visible, !self.isUserInteractionEnabled { self.isHidden = true }
        }
    }
}
#endif
