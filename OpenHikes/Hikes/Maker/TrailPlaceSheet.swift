//
//  TrailPlaceSheet.swift
//  OpenHikes
//
//  Apple Maps' place card, for whatever the hiker picks on the maker's map:
//  open ground, one of the trail's places, one of its stops or a photograph.
//  It says where the spot is and what is known about it, and offers **Add
//  Stop**, saying first where the stop would go (`TrailStopPlacement.swift`).
//  A stop's card offers to take it out instead.
//
//  Presented from inside the maker's screen (*Present modals from inside the
//  sheet's contents* in `AGENTS.md`). Its smaller detents leave the map live,
//  so tapping another pin moves the card there.
//

import Algorithms
import CoreLocation
import MapKit
import OpenHikesShared
import SwiftUI

/// Presents the place sheet off ``TrailDraftController/selection``. A modifier,
/// because one is a render boundary: a `.sheet` in ``TrailDraftView``'s body
/// would rebuild the list of stops on every tap on the map.
struct TrailPlaceSheetPresenter: ViewModifier {
    let maker: TrailDraftController
    /// For a photograph's full-screen viewer, whose *Show on Map* moves it.
    let mapController: MapController

    func body(content: Content) -> some View {
        content.sheet(isPresented: Binding(
            get: { maker.selection != nil },
            set: { if !$0 { maker.select(nil) } }
        )) {
            TrailPlaceSheet(maker: maker, mapController: mapController)
        }
    }
}

struct TrailPlaceSheet: View {
    let maker: TrailDraftController
    let mapController: MapController

    /// Where the card rests. A new selection leaves it wherever the hiker put
    /// it. State of this view and not of the presenter, so that every
    /// presentation starts from the middle again.
    @State private var detent: PresentationDetent = .medium

    var body: some View {
        Group {
            if let selection = maker.selection,
               let card = TrailPlaceCard(
                   selection,
                   in: maker.draft,
                   droppedPin: maker.droppedPin,
                   photos: maker.photos.photos
               ) {
                TrailPlaceCardView(
                    maker: maker,
                    selection: selection,
                    card: card,
                    mapController: mapController,
                    allowsScrolling: detent == .large
                )
            } else {
                // What the card was about has gone, such as a stop deleted from
                // the list under it.
                Color.clear.onAppear { maker.select(nil) }
            }
        }
        // The smallest detent is the map sheet's own: the title and the ✕.
        .presentationDetents(
            [SheetPresentation.compactDetent, .medium, .large],
            selection: $detent
        )
        .presentationBackgroundInteraction(.enabled(upThrough: .medium))
        // Left to adapt, a vertically compact phone presents a sheet as a
        // full-screen cover, which would hide the map.
        .presentationCompactAdaptation(.none)
        // The map's own buttons stay live behind the card, and what they open
        // has to come up over it.
        .presentsMapControlsOverCard()
        .makesRoomForPhotoOnMap($detent)
    }
}

private struct TrailPlaceCardView: View {
    let maker: TrailDraftController
    /// What brings the card back to its top when it changes. Not `card`, which
    /// is rebuilt every time a leg is routed.
    let selection: TrailDraftSelection
    let card: TrailPlaceCard
    let mapController: MapController
    let allowsScrolling: Bool

    /// The address MapKit found, `nil` until it answers and for a spot it
    /// cannot place. Written only by the question about the coordinate the card
    /// is on now (``TrailDraftController/address(at:show:)``).
    @State private var address: String?

    /// For the tip about this card's *Add Stop*, retired when it is used.
    @Environment(\.appTips) private var tips

    /// Room between the grabber and the title, as the map sheet leaves above
    /// its search field.
    private static let topPadding: CGFloat = 20

    /// Short detents still resize on a drag. At the tallest one, wrapped
    /// actions and accessibility text can scroll to their location rows.
    var body: some View {
        PlaceCardScroll(selection: selection, allowsScrolling: allowsScrolling) {
            VStack(alignment: .leading, spacing: StatCardMetrics.sectionSpacing) {
                if let photo = card.photo {
                    TrailDraftPhotoHeader(photo: photo, found: { maker.photos.photos }, mapController: mapController)
                }
                header
                actions
                TrailPlaceFactsAndLocation(
                    facts: card.facts,
                    address: address,
                    coordinate: card.coordinate,
                    openStreetMapURL: card.openStreetMapURL,
                    wikidataItem: card.wikidataItem
                )
            }
            .padding(.horizontal)
            .padding(.top, Self.topPadding)
        }
        .frame(maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .top)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("trail-place-sheet")
        .task(id: [card.latitude, card.longitude]) {
            address = nil
            await maker.address(at: card.coordinate) { address = $0 }
        }
    }

    private var header: some View {
        PlaceCardHeader {
            TrailPlaceBadge(systemImage: card.systemImage, tint: card.tint)
        } title: {
            Text(card.title)
                .lineLimit(2)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("trail-place-title")
        } subtitle: {
            if let subtitle = card.subtitle {
                Text(subtitle)
            }
            // Where *Add Stop* would put it, said before it is pressed.
            if let hint = card.placementHint {
                Text(hint)
                    .accessibilityIdentifier("trail-place-placement")
            }
        } trailing: {
            // A round glass button, as the recording card's controls are.
            Button("Close", systemImage: "xmark") { maker.select(nil) }
                .glassButtonStyle()
                .placeCardControl()
                .accessibilityIdentifier("trail-place-close")
        }
    }

    private var actions: some View {
        TrailPlaceActions {
            switch card.primary {
            case let .addStop(name, leg, reach):
                // Beside the start of an open route, closing the loop is what
                // the spot is most likely for, so it leads.
                if card.offersClosingLoop { closeLoopButton(prominent: true) }
                action(
                    "Add Stop",
                    systemImage: "plus",
                    prominent: !card.offersClosingLoop,
                    role: nil,
                    identifier: "trail-place-add-stop"
                ) {
                    maker.select(nil)
                    // The pin has become the stop: one marker on one spot.
                    if card.isDroppedPin { maker.removeDroppedPin() }
                    maker.addStop(at: card.coordinate, named: name, preferringLeg: leg, onLineWithin: reach)
                    HapticMoment.targetHit.play()
                    if card.isDroppedPin { tips?.used(MakerMapStopsTip()) }
                }
            case .removeStop(let id):
                // Drawn as destructive, because the card's one filled button is
                // otherwise the accent of *Add Stop*.
                action(
                    "Remove Stop",
                    systemImage: "trash",
                    prominent: true,
                    role: .destructive,
                    identifier: "trail-place-remove-stop"
                ) {
                    maker.select(nil)
                    maker.removeStop(id: id)
                }
                if card.offersClosingLoop { closeLoopButton(prominent: false) }
            }
            shareButton
            // A photograph is not the maker's to remove: the *Photos* chip
            // takes them off the map.
            if case .addStop = card.primary, card.photo == nil { removeButton }
        }
    }

    /// *Close Loop*: the route goes back to where it began. On a pin dropped
    /// beside the start, which then has nothing left to mark, and on the
    /// start's own card.
    private func closeLoopButton(prominent: Bool) -> some View {
        action(
            "Close Loop",
            systemImage: "point.forward.to.point.capsulepath",
            prominent: prominent,
            role: nil,
            identifier: "trail-place-close-loop"
        ) {
            maker.select(nil)
            if card.isDroppedPin { maker.removeDroppedPin() }
            maker.setReturnsToStart(true)
            HapticMoment.targetHit.play()
        }
    }

    /// *Remove Pin* takes the dropped pin off the map, and *Remove* takes one
    /// of the trail's places off the trail.
    private var removeButton: some View {
        action(
            card.removablePlace == nil ? "Remove Pin" : "Remove",
            systemImage: card.removablePlace == nil ? "mappin.slash" : "trash",
            prominent: false,
            role: card.removablePlace == nil ? nil : .destructive,
            identifier: "trail-place-remove"
        ) {
            if let place = card.removablePlace {
                maker.select(nil)
                maker.removePlace(id: place)
            } else {
                maker.removeDroppedPin()
            }
        }
    }

    private var shareButton: some View {
        ShareLink(
            item: TrailPlaceCoordinates.mapsURL(card.coordinate, named: card.title),
            subject: Text(card.title),
            message: Text(shareMessage)
        ) {
            Label("Share", systemImage: "square.and.arrow.up")
                .labelStyle(TrailPlaceActionLabelStyle())
        }
        .buttonStyle(.bordered)
        .accessibilityIdentifier("trail-place-share")
    }

    private var shareMessage: String {
        [card.title, address, TrailPlaceCoordinates.text(card.coordinate)]
            .compacted()
            .joined(separator: "\n")
    }

    @ViewBuilder
    private func action(
        _ title: LocalizedStringKey,
        systemImage: String,
        prominent: Bool,
        role: ButtonRole?,
        identifier: String,
        perform: @escaping () -> Void
    ) -> some View {
        let label = Label(title, systemImage: systemImage)
            .labelStyle(TrailPlaceActionLabelStyle())
        Group {
            if prominent {
                Button(role: role, action: perform) { label }
                    .buttonStyle(.borderedProminent)
                    .tint(role == .destructive ? .red : nil)
            } else {
                Button(role: role, action: perform) { label }.buttonStyle(.bordered)
            }
        }
        .accessibilityIdentifier(identifier)
    }
}
