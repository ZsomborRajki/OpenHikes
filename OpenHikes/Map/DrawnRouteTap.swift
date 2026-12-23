//
//  DrawnRouteTap.swift
//  OpenHikes
//
//  What a tap on the hiker's own drawn route opens.
//
//  A reference type holding a closure: the destination is a push into a
//  navigation stack the map cannot see. ``OpenHikesView`` sets the handler
//  once and the coordinator calls it, so nothing here is observed.
//

@MainActor
final class DrawnRouteTap {
    private var handler: (() -> Void)?

    /// Points a tap on the drawn line at the screen it should open.
    func onOpen(_ open: @escaping () -> Void) {
        handler = open
    }

    /// Opens the drawn route's hike. Nothing happens before ``onOpen(_:)``.
    func open() {
        handler?()
    }
}
