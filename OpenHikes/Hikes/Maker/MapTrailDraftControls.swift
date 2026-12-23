//
//  MapTrailDraftControls.swift
//  OpenHikes
//
//  The *make a trail* and *record* buttons, on the map's leading edge.
//
//  They share ``MapPhotoControlsView``'s slot, and the two can never both be
//  up: the camera is offered only while a screen is pushed that has a hike to
//  photograph, and these only while **no** screen is pushed. Neither type
//  knows of the other.
//
//  *Record* is the lower, where a thumb reaches first, and on the map so that
//  it can be reached at the compact detent.
//
//  UIKit, because it follows the sheet through
//  ``MapView/Coordinator/applySheetTop(on:)`` with no SwiftUI pass in
//  between.
//

import Foundation
import MapKit

#if os(iOS)
import OpenHikesData
import UIKit

/// The pill itself. ``MapView/Coordinator/applySheetTop(on:)`` positions it
/// with the rest of the column.
final class MapTrailDraftControlsView: UIView {
    /// The glyph a route is drawn with everywhere in the app. `nonisolated`,
    /// like the record glyph's, because the first-run tips draw them and are
    /// not main-actor isolated.
    nonisolated static let symbolName = "point.topleft.down.to.point.bottomright.curvepath"
    /// The record button's glyph.
    nonisolated static let recordSymbolName = "record.circle"

    private let onDraw: () -> Void
    private let onRecord: () -> Void
    private let onEndWalkAndRecord: () -> Void
    /// Kept for ``setWalkToEnd(_:)``.
    private(set) var recordButton: UIButton?
    private var recordGlass: UIVisualEffectView?
    /// What ``setRecording(_:)`` last drew, so a repeat is free.
    private(set) var isRecording = false
    /// What ``setWalkToEnd(_:)`` last offered, so a repeat is free.
    private(set) var walkToEnd: String?

    init(
        onDraw: @escaping () -> Void,
        onRecord: @escaping () -> Void,
        onEndWalkAndRecord: @escaping () -> Void
    ) {
        self.onDraw = onDraw
        self.onRecord = onRecord
        self.onEndWalkAndRecord = onEndWalkAndRecord
        super.init(frame: .zero)
        buildHierarchy()
        applyRecordingAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("MapTrailDraftControlsView is created in code only")
    }

    /// Takes the record button out of the pill while a recording is under way.
    /// The recording's capsule has Stop
    /// (`MapCoordinator+ActivityCapsule.swift`), and a red button above it that
    /// only opened the recording would read as a second one. The map is told to
    /// lay out, so the pill is one button tall at once.
    func setRecording(_ recording: Bool) {
        guard recording != isRecording else { return }
        isRecording = recording
        applyRecordingAppearance()
    }

    /// Has the record button ask before it ends the walk along `trail`, or
    /// record straight away when `trail` is `nil`: a hiker walks or records,
    /// never both (``RecordingEntry``). A menu, because it opens from the tap
    /// that asked, and dismissing it is the Cancel.
    func setWalkToEnd(_ trail: String?) {
        guard trail != walkToEnd else { return }
        walkToEnd = trail
        guard let recordButton else { return }
        guard let trail else {
            recordButton.menu = nil
            recordButton.showsMenuAsPrimaryAction = false
            return
        }
        let endAndRecord = UIAction(
            title: String(localized: "End Hike and Record"),
            image: UIImage(systemName: Self.recordSymbolName)
        ) { [onEndWalkAndRecord] _ in onEndWalkAndRecord() }
        recordButton.menu = UIMenu(
            title: String(localized: "End your hike on \(trail) and start recording?"),
            children: [endAndRecord]
        )
        recordButton.showsMenuAsPrimaryAction = true
    }

    private func applyRecordingAppearance() {
        guard let recordGlass, recordGlass.isHidden != isRecording else { return }
        recordGlass.isHidden = isRecording
        superview?.setNeedsLayout()
    }

    private func buildHierarchy() {
        let draw = MapGlassPill.button(
            symbol: Self.symbolName,
            label: String(localized: "Make a trail"),
            identifier: "map-trail-maker-button",
            action: onDraw
        )
        // The UI tests start a recording by this identifier.
        let record = MapGlassPill.button(
            symbol: Self.recordSymbolName,
            label: String(localized: "Record a hike"),
            identifier: "record-hike-button",
            action: onRecord
        )
        // The configuration's color: a plain button on glass does not carry its
        // tint to its glyph.
        record.button.configuration?.baseForegroundColor = .systemRed
        recordGlass = record.glass
        recordButton = record.button

        MapGlassPill.install([draw.glass, record.glass], in: self)
    }
}
#endif

#if os(iOS)
/// Where the pill is put on the map. Here because `MapView.swift` is at its
/// length limit.
extension MapView {
    /// The *make a trail* and *record* pill, in the slot the camera pill sits
    /// in.
    ///
    /// A constraint belongs to one view, so
    /// ``placeInCreditLineSlot(_:on:_:alignedTo:)`` builds this pill a pair of
    /// its own against the same anchors, and
    /// ``MapView/Coordinator/applyCreditLineClearance()`` activates the one the
    /// current provider calls for.
    func addTrailDraftControls(
        to mapView: MKMapView,
        _ coordinator: Coordinator,
        alignedTo guide: UILayoutGuide
    ) {
        // Each tap retires the first-run tip about its button. On an empty list
        // it is a new hiker's first hike, which leaves the other button's tip
        // its turn (``CreationTipsAudience``).
        let controls = MapTrailDraftControlsView(
            onDraw: { [trailMaker, weak coordinator] in
                coordinator?.pillUsed(retiring: MakeTrailTip())
                trailMaker.requestOpen()
            },
            onRecord: { [recordingEntry, weak coordinator] in
                coordinator?.pillUsed(retiring: RecordHikeTip())
                recordingEntry.requestRecording()
            },
            onEndWalkAndRecord: { [recordingEntry] in recordingEntry.endWalkAndRecord() }
        )
        // Starts out of the way, or it would flash in over a screen that is
        // already pushed before `observeTrailDraftControls` has answered.
        coordinator.trailDraftClearance = placeInCreditLineSlot(
            controls,
            on: mapView,
            coordinator,
            alignedTo: guide
        )
        coordinator.trailDraftControls = controls
        coordinator.applyCreditLineClearance()
    }
}
#endif

extension MapView.Coordinator {
    /// Observes whether a trail can be made right now and shows or hides the
    /// pill, so that navigating never re-renders the map. The record button in
    /// the same pill is observed here too.
    func observeTrailDraftControls(
        _ controller: TrailDraftController,
        recording entry: RecordingEntry
    ) {
        trackTrailDraftControls(controller)
        trackRecordingEntry(entry)
    }

    private func trackTrailDraftControls(_ controller: TrailDraftController) {
        trailDraftController = controller
        applyTrailDraftControlsVisibility(animated: false)
        reobserving(self, controller) {
            _ = controller.isAvailable
        } onChange: { coordinator, model in
            coordinator.applyTrailDraftControlsVisibility(animated: true)
            coordinator.trackTrailDraftControls(model)
        }
    }

    private func applyTrailDraftControlsVisibility(animated: Bool) {
        #if os(iOS)
        guard let trailDraftControls else { return }
        let visible = trailDraftController?.isAvailable == true
        trailDraftControls.fadeMapControl(
            visible: visible,
            restingAlpha: sheetAlpha,
            animated: animated
        ) { [weak self] in
            guard let self else { return false }
            return trailDraftController?.isAvailable != true
        }
        // The junction warnings button stands on whichever pill is up.
        applyJunctionButtonPlacement()
        // A tip about one of these buttons goes and comes back with them.
        syncMapTips(animated: animated)
        #endif
    }

    /// Keeps the record button, and whether it asks before ending a walk, in
    /// step with the recorder and the walk.
    private func trackRecordingEntry(_ entry: RecordingEntry) {
        #if os(iOS)
        trailDraftControls?.setRecording(entry.isRecording)
        trailDraftControls?.setWalkToEnd(entry.walkToEnd)
        #endif
        reobserving(self, entry) {
            _ = entry.isRecording
            _ = entry.walkToEnd
        } onChange: { coordinator, model in
            coordinator.trackRecordingEntry(model)
        }
    }
}
