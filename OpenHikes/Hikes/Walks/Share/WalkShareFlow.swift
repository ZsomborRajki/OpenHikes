//
//  WalkShareFlow.swift
//  OpenHikes
//
//  *Share* from a walk's summary, and *Share Picture* from a hike's own
//  screen: the walk as a picture, arranged in ``WalkShareEditor``.
//
//  It opens straight on the card. The picture under it is the first of the
//  walk's own photographs, or the trail on a map for a hike with none, so
//  there is always a card to look at, and a different picture is one tap on
//  the editor's strip. Choosing used to be a screen before the editor, and a
//  hike with no photographs met a single button on an empty page.
//
//  The hike's own photographs are offered first, the walk's before the rest,
//  since those are the pictures of this walk; the library is the strip's last
//  tile, for a picture the app never filed. The layout is remembered rather
//  than held here, so it is there on the next card.
//

import OpenHikesData
import OpenHikesShared
import SwiftUI

struct WalkShareFlow: View {
    /// The hike's line as the screen that opened this read it. The walk's
    /// figures and drawings are made from it here, off the main actor.
    let line: ShownLine
    /// The trail as a walk's summary prepared it, when this was opened from
    /// one, so the line is not walked a second time.
    var prepared: WalkSummaryTrail?
    /// The walk and its card, kept by the sheet so a turn of the phone does
    /// not throw them away — see ``WalkShareSession``.
    let session: WalkShareSession
    var store: HikePhotoStore = .shared

    /// For its `defaults`, where the layout is remembered: the app's own, so
    /// a UI-testing launch's are fresh like every other setting it reads.
    @Environment(OpenHikesModel.self) private var appModel

    var body: some View {
        NavigationStack {
            Group {
                if let editor = session.editor, let walk = session.walk {
                    WalkShareEditor(
                        model: editor,
                        photos: Self.offered(
                            walk.hike?.orderedPhotos ?? [],
                            walkedFrom: walk.startedAt,
                            to: walk.endedAt
                        ),
                        store: store
                    )
                } else {
                    // The walk's drawings are being made: a moment, on a
                    // line already read, or once the line has been.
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
    /// Both halves are safe to run again, which a turn of the phone does:
    /// the flow is presented afresh by the new host, on the same session,
    /// while the first one's work is cancelled wherever it had got to. The
    /// first picture is the editor's own work, which no turn cancels — see
    /// ``WalkShareEditorModel/openOnFirstPicture(_:load:)``.
    private func open() async {
        guard let walk = session.walk else { return }
        if session.editor == nil {
            // The card is made once, so not from a line still being read: a
            // walk ended from the map opens its hike and its summary at
            // once, and a card made before the line landed would keep no
            // trail and no climb for as long as it is open.
            guard await line.landedLine() != nil, let card = await makeCard(of: walk) else { return }
            session.editor = WalkShareEditorModel(
                card: card,
                defaults: appModel.defaults,
                mapRenderer: WalkShareMap.forThisLaunch()
            )
        }
        guard let editor = session.editor else { return }
        // A flow presented again after a turn: a finger that was down on
        // the one it replaced lifted with it.
        editor.endGestures()
        let first = Self.offered(walk.hike?.orderedPhotos ?? [], walkedFrom: walk.startedAt, to: walk.endedAt).first
        editor.openOnFirstPicture(first.map { .photo($0.id) }) { [store] in
            guard let first else { return nil }
            return await WalkSharePictureLoading.image(of: first, in: store)
        }
    }

    /// What the card says about `walk`, or `nil` when this flow was closed
    /// or turned away while it was being worked out.
    private func makeCard(of walk: HikeWalk) async -> WalkShareCard? {
        let generation = session.generation
        let key = WalkSummaryRouteKey(walk: walk, line: line)
        var trail = prepared.flatMap { $0.key == key ? $0 : nil }
        if trail == nil, !key.route.isEmpty {
            trail = try? await WalkSummaryTrail.prepare(along: key)
        }
        guard !Task.isCancelled, session.generation == generation else { return nil }
        // Whether the trail is still the one the walk was walked along. When
        // it is not, the card draws the trail's outline without the covered
        // stretches and leaves the climb off — see ``WalkShareFigures``.
        let matches = trail?.matches(walk, on: line) ?? false
        let ranges = walk.coverage.ranges
        let drawing = await Self.drawing(of: ranges, along: trail?.profile, walked: matches)
        guard !Task.isCancelled, session.generation == generation else { return nil }
        let hike = walk.hike
        return WalkShareCard(
            figures: WalkShareFigures(
                walk: walk,
                title: hike?.displayTitle ?? String(localized: "Hike"),
                profile: matches ? trail?.profile : nil
            ),
            shape: drawing.shape,
            elevation: drawing.elevation,
            track: drawing.track,
            tint: hike?.tintOpaque ?? .green
        )
    }
}
