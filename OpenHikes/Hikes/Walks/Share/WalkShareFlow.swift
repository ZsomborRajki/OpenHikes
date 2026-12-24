//
//  WalkShareFlow.swift
//  OpenHikes
//
//  *Share* from a walk's summary, and *Share Picture* from a hike's own
//  screen: the walk as a picture, arranged in ``WalkShareEditor``.
//
//  It opens straight on the card, on the first of the walk's own photographs
//  or, for a hike with none, the trail on a map.
//

import OpenHikesData
import OpenHikesShared
import SwiftUI

struct WalkShareFlow: View {
    /// The hike's line as the screen that opened this read it.
    let line: ShownLine
    /// The trail as a walk's summary prepared it, when this was opened from
    /// one.
    var prepared: WalkSummaryTrail?
    /// Kept by the sheet so a turn of the phone keeps the card: see
    /// ``WalkShareSession``.
    let session: WalkShareSession
    var store: HikePhotoStore = .shared

    /// For its `defaults`, where the layout is remembered (a UI-testing
    /// launch's are its own), and the icon the card is signed with.
    @Environment(OpenHikesModel.self) private var appModel

    var body: some View {
        NavigationStack {
            Group {
                if let editor = session.editor, let walk = session.walk {
                    WalkShareEditor(
                        model: editor,
                        photos: Self.offered(for: walk),
                        store: store
                    )
                } else {
                    // The walk's drawings are being made.
                    ProgressView()
                        .controlSize(.large)
                        .tint(.white)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(.black)
                }
            }
            #if os(iOS)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    DismissButton(role: .close)
                }
            }
        }
        .task { await open() }
    }

    /// Makes the card, then puts it on its first picture.
    ///
    /// Both halves are safe to run again, because a turn of the phone presents
    /// the flow afresh on the same session and cancels the first one's work.
    /// The first picture is the editor's own work, which no turn cancels: see
    /// ``WalkShareEditorModel/openOnFirstPicture(_:load:)``.
    private func open() async {
        guard let walk = session.walk else { return }
        if session.editor == nil {
            // The card is made once, so not from a line still being read: it
            // would keep no trail and no climb for as long as it is open.
            guard await line.landedLine() != nil, let card = await makeCard(of: walk) else { return }
            session.editor = WalkShareEditorModel(
                card: card,
                defaults: appModel.defaults,
                mapRenderer: WalkShareMap.forThisLaunch()
            )
        }
        guard let editor = session.editor else { return }
        // A finger that was down on a flow a turn replaced lifted with it.
        editor.endGestures()
        let first = Self.offered(for: walk).first
        editor.openOnFirstPicture(first.map { .photo($0.id) }) { [store] in
            guard let first else { return nil }
            return await WalkSharePictureLoading.image(of: first, in: store)
        }
    }

    /// `nil` when this flow was closed or turned away meanwhile.
    private func makeCard(of walk: HikeWalk) async -> WalkShareCard? {
        let generation = session.generation
        let key = WalkSummaryRouteKey(walk: walk, line: line)
        var trail = prepared.flatMap { $0.key == key ? $0 : nil }
        if trail == nil, !key.route.isEmpty {
            trail = try? await WalkSummaryTrail.prepare(along: key)
        }
        guard !Task.isCancelled, session.generation == generation else { return nil }
        // On a trail changed since the walk, the card draws the outline without
        // the covered stretches and leaves the climb off.
        let walkedProfile = trail?.walkedProfile(of: walk, on: line)
        let ranges = walk.coverage.ranges
        let drawing = await Self.drawing(of: ranges, along: trail?.profile, walked: walkedProfile != nil)
        guard !Task.isCancelled, session.generation == generation else { return nil }
        let hike = walk.hike
        return WalkShareCard(
            figures: WalkShareFigures(
                walk: walk,
                title: hike?.displayTitle ?? String(localized: "Hike"),
                profile: walkedProfile
            ),
            shape: drawing.shape,
            elevation: drawing.elevation,
            track: drawing.track,
            tint: hike?.tintOpaque ?? .green,
            icon: appModel.appIcons.choice
        )
    }
}
