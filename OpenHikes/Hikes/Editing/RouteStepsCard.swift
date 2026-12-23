//
//  RouteStepsCard.swift
//  OpenHikes
//
//  What *Edit Route* offers beyond cutting the ends off: see
//  `RouteTrimSession+Steps.swift` for what each step does.
//
//  Two faces: the way in, and once a stretch is being picked, what can be done
//  with it. Views of their own, so that what they read is not the screen's.
//

import OpenHikesData
import SwiftUI

struct RouteStepsCard: View {
    let session: RouteTrimSession

    var body: some View {
        if session.isSelectingStretch {
            RouteStretchVerbs(session: session)
        } else {
            PlaceCardList {
                Button {
                    Task { await session.beginStretch() }
                } label: {
                    PlaceCardActionLabel(
                        title: String(localized: "Change a Stretch"),
                        systemImage: "point.topleft.down.to.point.bottomright.curvepath"
                    )
                }
                .buttonStyle(.plain)
                .disabled(!session.canMakeSteps)
                .accessibilityIdentifier("route-stretch-begin")
                RouteWholeLineMenu(session: session)
                if !session.steps.isEmpty {
                    Button {
                        Task { await session.undo() }
                    } label: {
                        PlaceCardActionLabel(
                            title: String(localized: "Undo"),
                            systemImage: "arrow.uturn.backward.circle"
                        )
                    }
                    .buttonStyle(.plain)
                    // Held, not hidden, while a step is drawn: one change at
                    // a time.
                    .disabled(!session.canUndo)
                    .accessibilityIdentifier("route-step-undo")
                }
            }
        }
    }
}

/// What is done to the whole route, in one menu.
struct RouteWholeLineMenu: View {
    let session: RouteTrimSession

    var body: some View {
        Menu {
            Button("Reverse", systemImage: "arrow.left.arrow.right") {
                Task { await session.reverse() }
            }
            if session.isLoop {
                // The start handle says where the loop is to begin.
                Button {
                    Task { await session.startLoopAtCut() }
                } label: {
                    Label("Start Loop Here", systemImage: "flag")
                    if !session.canStartLoopAtCut {
                        Text("Drag the start handle to the new start first.")
                    }
                }
                .disabled(!session.canStartLoopAtCut)
            } else if !session.keptEndsMeet {
                // A line whose ends meet across a pause has no shape, and
                // still nothing to come back from.
                Button("Out and Back", systemImage: "arrow.uturn.right") {
                    Task { await session.goOutAndBack() }
                }
                Button("Close Loop", systemImage: "arrow.triangle.capsulepath") {
                    Task { await session.closeLoop() }
                }
            }
        } label: {
            HStack {
                PlaceCardActionLabel(title: String(localized: "Whole Route"), systemImage: "ellipsis.circle")
                if session.isRouting {
                    ProgressView()
                }
            }
        }
        .buttonStyle(.plain)
        .disabled(!session.canMakeSteps)
        .accessibilityIdentifier("route-whole-menu")
    }
}

/// What can be done with the stretch the two handles pick out.
struct RouteStretchVerbs: View {
    let session: RouteTrimSession

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            PlaceCardList(title: String(localized: "Stretch")) {
                row(
                    String(localized: "Follow Trails"),
                    systemImage: "point.bottomleft.forward.to.point.topright.scurvepath",
                    identifier: "route-stretch-follow"
                ) {
                    await session.followTrailsAcrossStretch()
                }
                row(
                    String(localized: "Straighten"),
                    systemImage: "line.diagonal",
                    identifier: "route-stretch-straighten"
                ) {
                    await session.straightenStretch()
                }
                row(String(localized: "Remove"), systemImage: "scissors", identifier: "route-stretch-remove") {
                    await session.takeOutStretch()
                }
                // The whole line taken out would leave no hike.
                .disabled(session.picksWholeLine)
                row(String(localized: "Cancel"), systemImage: "xmark", identifier: "route-stretch-cancel") {
                    await session.endStretch()
                }
            }
            Text("Drag the two handles to the ends of the stretch, here or on the map.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private func row(
        _ title: String,
        systemImage: String,
        identifier: String,
        action: @escaping () async -> Void
    ) -> some View {
        Button {
            Task { await action() }
        } label: {
            HStack {
                PlaceCardActionLabel(title: title, systemImage: systemImage)
                if session.isRouting, identifier == "route-stretch-follow" {
                    ProgressView()
                }
            }
        }
        .buttonStyle(.plain)
        .disabled(!session.canMakeSteps)
        .accessibilityIdentifier(identifier)
    }
}
