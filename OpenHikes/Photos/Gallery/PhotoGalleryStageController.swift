//
//  PhotoGalleryStageController.swift
//  OpenHikes
//
//  The window a full-screen gallery is in, and the flight of a photograph
//  between it and its tile — see ``PhotoGallery`` for why it is a window.
//
//  Three layers, bottom to top: the black, the photograph in the air, and the
//  gallery itself, which is SwiftUI's and has no background. The photograph
//  flies *under* the bars, because that is where it comes to rest. While it is
//  up the gallery's own pages draw nothing, and once it has landed the page
//  under it is the same picture in the same place, so it can simply go.
//
//  Every move is made from wherever the photograph is: a *Back* pressed while
//  it is still on its way up, or a drag let go of half way, turns the same
//  picture round rather than starting another.
//

import SwiftUI
import UIKit

final class PhotoGalleryStageController: UIViewController, PhotoGalleryStaging {
    private let gallery: PhotoGallery
    private let host: UIHostingController<AnyView>
    private let backdrop = UIView()
    /// The photograph in the air.
    private let flyer = UIImageView()

    private var window: UIWindow?
    /// The window that had the keyboard, to have it back.
    private weak var lastKeyWindow: UIWindow?
    /// The app's status bar as the gallery found it.
    private var appStatusBar: (style: UIStatusBarStyle, isHidden: Bool) = (.default, false)
    /// Whether the gallery is on its way out, and the screen the app's again.
    private var isFalling = false
    /// The tile standing empty while its photograph is up.
    private weak var emptied: PhotoGalleryAnchorView?
    /// Which photograph is in the air, or `nil` with none.
    private var flying: PhotoGallerySource?
    /// Counts the moves, so the end of one that another has overtaken does
    /// nothing.
    private var move = 0
    /// Where the photograph was when a drag picked it up, and where in it the
    /// finger was.
    private var grip: (frame: CGRect, point: CGPoint)?

    init(gallery: PhotoGallery, content: AnyView) {
        self.gallery = gallery
        host = UIHostingController(rootView: content)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("The gallery's stage is created in code only")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        backdrop.backgroundColor = .black
        backdrop.frame = view.bounds
        backdrop.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(backdrop)

        flyer.contentMode = .scaleAspectFill
        flyer.clipsToBounds = true
        flyer.layer.cornerCurve = .continuous
        flyer.accessibilityIgnoresInvertColors = true
        flyer.isHidden = true
        view.addSubview(flyer)

        addChild(host)
        host.view.backgroundColor = .clear
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)

        let drag = UIPanGestureRecognizer(target: self, action: #selector(dragged))
        drag.maximumNumberOfTouches = 1
        drag.delegate = self
        view.addGestureRecognizer(drag)
        addKeys()
    }

    // The gallery's own until it goes, and from then on what the app had: the
    // clock is over the app's screen again well before this window is gone.
    override var childForStatusBarHidden: UIViewController? { isFalling ? nil : host }
    override var prefersStatusBarHidden: Bool { appStatusBar.isHidden }
    override var childForStatusBarStyle: UIViewController? { nil }
    override var preferredStatusBarStyle: UIStatusBarStyle { isFalling ? appStatusBar.style : .lightContent }
    override var preferredStatusBarUpdateAnimation: UIStatusBarAnimation { .fade }

    // MARK: - Up

    func rise(from source: PhotoGallerySource) {
        guard let scene = Self.scene else { return }
        lastKeyWindow = scene.keyWindow
        if let bar = scene.statusBarManager { appStatusBar = (bar.statusBarStyle, bar.isStatusBarHidden) }
        putUp(UIWindow(windowScene: scene))
        gallery.pages.onPicture = { [weak self] in self?.pictureArrived($1, of: $0) }
        backdrop.alpha = 0
        host.view.alpha = 0
        guard let tile = liftOff(source, reducingMotion: UIAccessibility.isReduceMotionEnabled) else {
            fadeIn()
            return
        }
        flyer.frame = tile.frame
        flyer.layer.cornerRadius = tile.anchor.cornerRadius
        fly {
            self.flyer.frame = PhotoGalleryFlight.fittedRect(for: tile.image.size, in: self.view.bounds)
            self.flyer.layer.cornerRadius = 0
            self.backdrop.alpha = 1
            self.host.view.alpha = 1
        } landing: {
            self.land()
        }
    }

    private func putUp(_ stage: UIWindow) {
        // The backdrop is black whatever the device is set to, so everything
        // in here is drawn for the dark.
        stage.overrideUserInterfaceStyle = .dark
        stage.backgroundColor = .clear
        // The app is still there underneath, and VoiceOver would read it.
        stage.accessibilityViewIsModal = true
        stage.rootViewController = self
        window = stage
        stage.makeKeyAndVisible()
    }

    /// The tile `source` can fly out of, with its photograph taken off it and
    /// put in the air, or `nil` where it has to fade.
    private func liftOff(
        _ source: PhotoGallerySource,
        reducingMotion: Bool
    ) -> (anchor: PhotoGalleryAnchorView, frame: CGRect, image: UIImage)? {
        guard !reducingMotion,
              let anchor = gallery.sources.anchor(for: source, visibleIn: view),
              let frame = anchor.visibleFrame(in: view),
              let image = anchor.image
        else { return nil }
        take(image, of: source, at: frame)
        empty(anchor)
        return (anchor, frame, image)
    }

    private func fadeIn() {
        fly(for: PhotoGalleryFlight.fadeDuration, bouncing: false) {
            self.backdrop.alpha = 1
            self.host.view.alpha = 1
        } landing: {
            self.land()
        }
    }

    /// The photograph is where its page draws it, so the page takes over.
    private func land() {
        gallery.pages.areEmptied = false
        flying = nil
        empty(nil)
        // Faded rather than taken away: the page drew itself in the same
        // frame, or in the next one, and this covers either.
        UIView.animate(withDuration: PhotoGalleryFlight.handoverDuration) {
            self.flyer.alpha = 0
        }
        UIAccessibility.post(notification: .screenChanged, argument: nil)
    }

    // MARK: - Down

    func fall(from source: PhotoGallerySource, _ ending: PhotoGallery.Ending) {
        // Everything under this is the hiker's again from the moment it is
        // asked to go, the next tap included.
        isFalling = true
        setNeedsStatusBarAppearanceUpdate()
        window?.isUserInteractionEnabled = false
        window?.accessibilityViewIsModal = false
        lastKeyWindow?.makeKey()
        gallery.pages.onPicture = nil
        switch ending {
        case .givingWay:
            strike()
        case .returning where flyBack(to: source):
            break
        case .returning, .revealingTheMap, .withItsPhotograph:
            fadeOut()
        }
    }

    /// Sends the photograph back into its tile, and says whether it has one to
    /// go to.
    private func flyBack(to source: PhotoGallerySource) -> Bool {
        guard !UIAccessibility.isReduceMotionEnabled,
              let anchor = gallery.sources.anchor(for: source, visibleIn: view),
              let frame = anchor.visibleFrame(in: view),
              pickUp(source)
        else { return false }
        empty(anchor)
        fly {
            self.flyer.frame = frame
            self.flyer.layer.cornerRadius = anchor.cornerRadius
            self.backdrop.alpha = 0
            self.host.view.alpha = 0
        } landing: {
            // The tile's own picture first, and then a moment for it to be
            // drawn under this one.
            self.empty(nil)
            UIView.animate(withDuration: PhotoGalleryFlight.handoverDuration) {
                self.flyer.alpha = 0
            } completion: { _ in
                self.strike()
            }
        }
        return true
    }

    private func fadeOut() {
        fly(for: PhotoGalleryFlight.fadeDuration, bouncing: false) {
            self.view.alpha = 0
        } landing: {
            self.strike()
        }
    }

    /// Takes the window down, and with it everything that held it.
    private func strike() {
        move += 1
        empty(nil)
        // Not while another is on its way up already: the pages are its own.
        if !gallery.isOpen { gallery.pages.areEmptied = false }
        window?.isHidden = true
        window?.rootViewController = nil
        window = nil
    }

    // MARK: - In the air

    /// Takes the photograph off its page, or keeps hold of the one already in
    /// the air. Says whether there is one.
    private func pickUp(_ source: PhotoGallerySource) -> Bool {
        if flying == source { return true }
        guard let page = gallery.pages.view(showing: source), let image = page.picture.image else { return false }
        take(image, of: source, at: page.pictureFrame(in: view))
        return true
    }

    private func take(_ image: UIImage, of source: PhotoGallerySource, at frame: CGRect) {
        flying = source
        flyer.layer.removeAllAnimations()
        flyer.image = image
        flyer.frame = frame
        flyer.layer.cornerRadius = 0
        flyer.alpha = 1
        flyer.isHidden = false
        gallery.pages.areEmptied = true
    }

    /// A page has decoded the full picture while its thumbnail is still on the
    /// way up, so the one in the air is as sharp as the one it lands on.
    private func pictureArrived(_ image: UIImage, of source: PhotoGallerySource) {
        guard flying == source else { return }
        flyer.image = image
    }

    private func empty(_ anchor: PhotoGalleryAnchorView?) {
        guard emptied !== anchor else { return }
        emptied?.isEmptied = false
        emptied = anchor
        anchor?.isEmptied = true
    }

    private func fly(
        for duration: TimeInterval = PhotoGalleryFlight.duration,
        bouncing: Bool = true,
        _ changes: @escaping () -> Void,
        landing: @escaping () -> Void
    ) {
        move += 1
        let this = move
        UIView.animate(
            withDuration: duration,
            delay: 0,
            usingSpringWithDamping: bouncing ? PhotoGalleryFlight.damping : 1,
            initialSpringVelocity: 0,
            options: [.beginFromCurrentState, .allowUserInteraction],
            animations: changes
        ) { _ in
            guard this == self.move else { return }
            landing()
        }
    }

    private static var scene: UIWindowScene? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
    }
}

// MARK: - Putting a photograph away by hand

extension PhotoGalleryStageController: UIGestureRecognizerDelegate {
    /// Only a drag downwards, of a photograph at its own size: sideways is the
    /// pager's, and a zoomed picture is moved about by a drag. Nothing while a
    /// photograph is in the air, which is over before a finger is ready.
    func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        guard let drag = recognizer as? UIPanGestureRecognizer else { return true }
        guard let page = gallery.page, flying == nil else { return false }
        let velocity = drag.velocity(in: view)
        guard velocity.y > abs(velocity.x) else { return false }
        return gallery.pages.view(showing: page)?.isZoomed != true
    }

    @objc private func dragged(_ drag: UIPanGestureRecognizer) {
        let translation = drag.translation(in: view)
        switch drag.state {
        case .began:
            grab(at: drag.location(in: view))
        case .changed:
            follow(translation)
        case .ended:
            let ends = PhotoGalleryFlight.endsGallery(
                translation: translation.y,
                velocity: drag.velocity(in: view).y,
                in: view.bounds.height
            )
            grip = nil
            if ends { gallery.close() } else { settle() }
        default:
            grip = nil
            settle()
        }
    }

    private func grab(at point: CGPoint) {
        guard let page = gallery.page, pickUp(page) else { return }
        move += 1
        empty(gallery.sources.anchor(for: page, visibleIn: view))
        grip = (flyer.frame, point)
    }

    /// Keeps the part of the photograph that was touched under the finger, as
    /// the picture shrinks and the black around it goes.
    private func follow(_ translation: CGPoint) {
        let progress = PhotoGalleryFlight.dragProgress(translation.y, in: view.bounds.height)
        backdrop.alpha = 1 - progress * progress
        host.view.alpha = PhotoGalleryFlight.barsAlpha(at: progress)
        guard let grip else { return }
        let scale = PhotoGalleryFlight.dragScale(at: progress)
        flyer.frame = CGRect(
            x: grip.point.x + translation.x - (grip.point.x - grip.frame.minX) * scale,
            y: grip.point.y + translation.y - (grip.point.y - grip.frame.minY) * scale,
            width: grip.frame.width * scale,
            height: grip.frame.height * scale
        )
    }

    /// Puts a photograph that was let go of too soon back where it was.
    private func settle() {
        let rest = flyer.image.map { PhotoGalleryFlight.fittedRect(for: $0.size, in: view.bounds) }
        fly {
            if let rest { self.flyer.frame = rest }
            self.backdrop.alpha = 1
            self.host.view.alpha = 1
        } landing: {
            self.land()
        }
    }

    // MARK: - Without a finger

    override var canBecomeFirstResponder: Bool { true }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        becomeFirstResponder()
    }

    private func addKeys() {
        let keys = [
            (UIKeyCommand.inputLeftArrow, #selector(turnLeft)),
            (UIKeyCommand.inputRightArrow, #selector(turnRight)),
            (UIKeyCommand.inputEscape, #selector(putAway)),
        ]
        for (key, action) in keys {
            let command = UIKeyCommand(input: key, modifierFlags: [], action: action)
            // Before the scroll view, which would move by a little on an arrow
            // key rather than by a page.
            command.wantsPriorityOverSystemBehavior = true
            addKeyCommand(command)
        }
    }

    @objc private func turnLeft() {
        gallery.turn(by: view.effectiveUserInterfaceLayoutDirection == .rightToLeft ? 1 : -1)
    }

    @objc private func turnRight() {
        gallery.turn(by: view.effectiveUserInterfaceLayoutDirection == .rightToLeft ? -1 : 1)
    }

    @objc private func putAway() {
        gallery.close()
    }

    /// The two-finger scrub that means *back* to VoiceOver.
    override func accessibilityPerformEscape() -> Bool {
        gallery.close()
        return true
    }
}
