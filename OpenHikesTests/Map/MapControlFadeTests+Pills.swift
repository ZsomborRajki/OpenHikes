//
//  MapControlFadeTests+Pills.swift
//  OpenHikesTests
//
//  The camera pill and the maker's, offered and withdrawn through the
//  controllers the map follows: what the coordinator does as one goes leaves it
//  the whole of its fade.
//

#if os(iOS)
@testable import OpenHikes
import Testing
import UIKit

extension MapControlFadeTests {
    enum Pill: CaseIterable {
        case camera
        case maker
    }

    /// A pill already up, with no map under it: one in a window asks for tiles.
    private struct StagedPill {
        let stage: Stage
        /// What the sheet reports as a screen is pushed or popped.
        let setOffered: (Bool) -> Void
        private let coordinator = MapView.Coordinator()

        init(_ pill: Pill) throws {
            switch pill {
            case .camera:
                let controls = MapPhotoControlsView(
                    onCamera: { /* never tapped */ },
                    onLibrary: { /* never tapped */ }
                )
                let capture = PhotoCaptureController()
                capture.attach(to: Fixture.hike(in: try Fixture.modelContext())) { _ in nil }
                coordinator.photoControls = controls
                coordinator.observePhotoControls(capture)
                stage = try Stage(controls)
                setOffered = { capture.setHostScreenPresent($0) }
            case .maker:
                let controls = MapTrailDraftControlsView(
                    onDraw: { /* never tapped */ },
                    onRecord: { /* never tapped */ },
                    onEndWalkAndRecord: { /* never tapped */ }
                )
                let maker = TrailDraftController()
                maker.setHostScreenPresent(false)
                coordinator.trailDraftControls = controls
                coordinator.observeTrailDraftControls(
                    maker,
                    recording: RecordingEntry(
                        isLive: { false },
                        start: { _ in /* never tapped */ },
                        openRequests: HikeOpenRequests()
                    )
                )
                stage = try Stage(controls)
                setOffered = { maker.setHostScreenPresent(!$0) }
            }
            stage.control.translatesAutoresizingMaskIntoConstraints = false
            try #require(!stage.control.isHidden, "precondition: the pill is up")
        }

        /// Withdraws the pill and returns with its fade-out under way.
        func withdraw() async {
            setOffered(false)
            await settleDelegateHop(until: "the pill to be on its way out") { [control = stage.control] in
                !control.isUserInteractionEnabled
            }
        }
    }

    @Test("a pill that is withdrawn is hidden once its fade has landed, not before", arguments: Pill.allCases)
    func aWithdrawnPillFadesOut(_ pill: Pill) async throws {
        let staged = try StagedPill(pill)
        defer { staged.stage.dismiss() }
        let control = staged.stage.control

        await staged.withdraw()
        #expect(!control.isHidden, "hidden as it is withdrawn, the pill has no fade to be seen")
        try await staged.stage.fadesLand()

        #expect(control.isHidden)
        #expect(!control.isUserInteractionEnabled)
    }

    @Test("a pill offered again before its fade-out lands stays", arguments: Pill.allCases)
    func aPillOfferedAgainStays(_ pill: Pill) async throws {
        let staged = try StagedPill(pill)
        defer { staged.stage.dismiss() }
        let control = staged.stage.control

        await staged.withdraw()
        try #require(!control.isHidden, "precondition: the fade-out has not landed")
        staged.setOffered(true)
        await settleDelegateHop(until: "the pill to be on its way back") { control.isUserInteractionEnabled }
        try await staged.stage.fadesLand()

        #expect(!control.isHidden)
        #expect(control.alpha == 1)
        #expect(control.isUserInteractionEnabled)
    }
}
#endif
