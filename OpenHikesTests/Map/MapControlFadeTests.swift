//
//  MapControlFadeTests.swift
//  OpenHikesTests
//
//  What a control over the map is left as when a second fade begins before the
//  first has landed.
//

#if os(iOS)
@testable import OpenHikes
import Testing
import UIKit

@Suite("Map control fade")
struct MapControlFadeTests {
    /// A control in a window, because a view in none is not animated and no two
    /// fades of it overlap.
    struct Stage {
        let control: UIView
        private let hosted: HostedWindow
        private let witness = UIView()

        init(_ control: UIView = UIView()) throws {
            self.control = control
            hosted = try HostedWindow(controller: UIViewController())
            let root = try #require(hosted.root).view
            root?.addSubview(control)
            root?.addSubview(witness)
        }

        func fade(visible: Bool, animated: Bool = true) {
            control.fadeMapControl(visible: visible, restingAlpha: 1, animated: animated)
        }

        /// Returns once every fade begun before the call has landed. The witness's
        /// begins after them and is twice as long, so it cannot land beside one.
        func fadesLand() async throws {
            try #require(control.layer.animationKeys()?.isEmpty == false, "precondition: a fade is under way")
            UIView.animate(withDuration: 2 * UIView.mapControlFadeDuration) { [witness] in
                witness.alpha = 0
            } completion: { [witness] _ in
                witness.isHidden = true
            }
            await settleDelegateHop(until: "the fades to land") { [witness] in witness.isHidden }
        }

        func dismiss() { hosted.dismiss() }
    }

    @Test("a control brought back before its fade-out lands stays", arguments: [true, false])
    func aControlBroughtBackStays(animated: Bool) async throws {
        let stage = try Stage()
        defer { stage.dismiss() }

        stage.fade(visible: false)
        stage.fade(visible: true, animated: animated)
        try await stage.fadesLand()

        #expect(!stage.control.isHidden)
        #expect(stage.control.alpha == 1)
        #expect(stage.control.isUserInteractionEnabled)
    }

    @Test("a control taken away before its fade-in lands is hidden")
    func aControlTakenAwayIsHidden() async throws {
        let stage = try Stage()
        defer { stage.dismiss() }
        stage.fade(visible: false, animated: false)

        stage.fade(visible: true)
        #expect(!stage.control.isHidden)
        stage.fade(visible: false)
        try await stage.fadesLand()

        #expect(stage.control.isHidden)
        #expect(!stage.control.isUserInteractionEnabled)
    }

    /// As a tip's card is, which fades out on an animation of its own.
    @Test("a fade-in that lands on a control already going does not cut its way out short")
    func anArrivalHidesNothing() async throws {
        let stage = try Stage()
        defer { stage.dismiss() }
        stage.fade(visible: false, animated: false)

        stage.fade(visible: true)
        stage.control.isUserInteractionEnabled = false
        try await stage.fadesLand()

        #expect(!stage.control.isHidden)
    }
}
#endif
