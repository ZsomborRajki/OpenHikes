//
//  ScreenshotDisplayGesture.swift
//  OpenHikesUITests
//
//  XCTest's element gestures can resolve the Duo's inactive cover display.
//  Its event records also accept an explicit display ID. Keep that private
//  API in screenshot automation, guarded by selector checks, like hinge's
//  guarded simulator interfaces. No app target compiles this file.
//
//  The one functional test that reaches for it needs what no element
//  gesture has either: two fingers that do not land together
//  (``spread(around:by:secondFingerAfter:on:)``).
//

import ObjectiveC
import UIKit
import XCTest

@MainActor
enum ScreenshotDisplayGesture {
    private typealias RecordInit = @convention(c) (AnyObject, Selector, AnyObject, UInt, Int) -> AnyObject?
    private typealias TouchInit = @convention(c) (AnyObject, Selector, CGPoint, Double) -> AnyObject?
    private typealias Move = @convention(c) (AnyObject, Selector, CGPoint, Double) -> Void
    private typealias Lift = @convention(c) (AnyObject, Selector, Double) -> Void
    private typealias Synthesize = @convention(c) (
        AnyObject, Selector, AutoreleasingUnsafeMutablePointer<NSError?>
    ) -> Bool

    private static let dragDuration = 0.5
    /// How long a finger rests where its path ends before it lifts, so the
    /// gesture ends as a drag and leaves no fling behind.
    private static let holdBeforeLift = 0.2
    private static let tapDuration = 0.1
    private static let fingerSpacing: CGFloat = 30
    /// When the second touch of a one-finger zoom goes down after the first:
    /// past the first one's lift, and well inside a double tap's interval.
    private static let secondTouchDelay = 0.2

    /// One finger's part in a gesture: down at the first point at `start`
    /// seconds in, across to the last, and up.
    private struct Stroke {
        var start = 0.0
        let points: [CGPoint]
    }

    static func tapWithTwoFingers(at point: CGPoint, on display: ScreenshotDisplay) -> Bool {
        send(on: display, strokes: [
            Stroke(points: [CGPoint(x: point.x - fingerSpacing, y: point.y)]),
            Stroke(points: [CGPoint(x: point.x + fingerSpacing, y: point.y)]),
        ])
    }

    static func drag(from start: CGPoint, to end: CGPoint, on display: ScreenshotDisplay) -> Bool {
        send(on: display, strokes: [Stroke(points: [start, end])])
    }

    /// MapKit's one-finger zoom: a tap, then the same spot pressed again at
    /// once, held and drawn `distance` points down — up, for a negative one.
    /// Unlike a pinch it zooms by any amount, and never turns the map.
    static func zoomWithOneFinger(at point: CGPoint, drawing distance: CGFloat, on display: ScreenshotDisplay) -> Bool {
        send(on: display, strokes: [
            Stroke(points: [point]),
            Stroke(start: secondTouchDelay, points: [point, CGPoint(x: point.x, y: point.y + distance)]),
        ])
    }

    /// Two fingers side by side, moved together: what tilts a map. XCTest has
    /// no element gesture for it on any display.
    static func dragWithTwoFingers(from start: CGPoint, to end: CGPoint, on display: ScreenshotDisplay) -> Bool {
        send(on: display, strokes: [-fingerSpacing, fingerSpacing].map { offset in
            Stroke(points: [CGPoint(x: start.x + offset, y: start.y), CGPoint(x: end.x + offset, y: end.y)])
        })
    }

    /// A pinch as a hand makes one: two fingers drawn apart from either side
    /// of `point`, the second landing `delay` seconds after the first, which
    /// has moved by then. XCTest's own pinch puts both down in one instant,
    /// which is the one case a recognizer that counts fingers as it begins
    /// gets right.
    static func spread(
        around point: CGPoint,
        by distance: CGFloat,
        secondFingerAfter delay: Double,
        on display: ScreenshotDisplay
    ) -> Bool {
        // A point half way, so the first finger is told to have moved
        // before the second is down, whatever the event stream fills in.
        func path(_ side: CGFloat) -> [CGPoint] {
            [0, distance / 2, distance].map { CGPoint(x: point.x + side * (fingerSpacing + $0), y: point.y) }
        }
        return send(on: display, strokes: [
            Stroke(points: path(-1)),
            Stroke(start: delay, points: path(1)),
        ])
    }

    /// Sends one finger along each of `strokes`, from its own start: down at
    /// its first point, across each of the others in even steps, and up. A
    /// stroke of one point is a tap.
    private static func send(on display: ScreenshotDisplay, strokes: [Stroke]) -> Bool {
        let screen = display.screen
        let recordSelector = NSSelectorFromString("initWithName:displayID:interfaceOrientation:")
        let touchSelector = NSSelectorFromString("initForTouchAtPoint:offset:")
        let moveSelector = NSSelectorFromString("moveToPoint:atOffset:")
        let liftSelector = NSSelectorFromString("liftUpAtOffset:")
        let sendSelector = NSSelectorFromString("synthesizeWithError:")
        guard screen.responds(to: NSSelectorFromString("displayID")),
              let displayID = screen.value(forKey: "displayID") as? UInt,
              let recordClass = NSClassFromString("XCSynthesizedEventRecord"),
              let touchClass = NSClassFromString("XCPointerEventPath"),
              let recordMethod = class_getInstanceMethod(recordClass, recordSelector),
              let touchMethod = class_getInstanceMethod(touchClass, touchSelector),
              let moveMethod = class_getInstanceMethod(touchClass, moveSelector),
              let liftMethod = class_getInstanceMethod(touchClass, liftSelector),
              let sendMethod = class_getInstanceMethod(recordClass, sendSelector),
              let allocated = class_createInstance(recordClass, 0) else {
            XCTFail("this XCTest does not support display-specific gesture records")
            return false
        }
        let makeRecord = unsafeBitCast(method_getImplementation(recordMethod), to: RecordInit.self)
        let recordName = "Screenshot gesture" as AnyObject
        guard let record = makeRecord(allocated as AnyObject, recordSelector, recordName, displayID, 1),
              let object = record as? NSObject,
              object.responds(to: NSSelectorFromString("addPointerEventPath:")) else { return false }
        let makeTouch = unsafeBitCast(method_getImplementation(touchMethod), to: TouchInit.self)
        let move = unsafeBitCast(method_getImplementation(moveMethod), to: Move.self)
        let lift = unsafeBitCast(method_getImplementation(liftMethod), to: Lift.self)
        for stroke in strokes {
            let path = stroke.points
            guard let start = path.first,
                  let allocatedTouch = class_createInstance(touchClass, 0),
                  let touch = makeTouch(
                      allocatedTouch as AnyObject, touchSelector, display.natural(start), stroke.start
                  ) else {
                return false
            }
            for step in path.indices.dropFirst() {
                let elapsed = dragDuration * Double(step) / Double(path.count - 1)
                move(touch, moveSelector, display.natural(path[step]), stroke.start + elapsed)
            }
            lift(touch, liftSelector, stroke.start + (path.count > 1 ? dragDuration + holdBeforeLift : tapDuration))
            object.perform(NSSelectorFromString("addPointerEventPath:"), with: touch)
        }
        var error: NSError?
        let synthesize = unsafeBitCast(method_getImplementation(sendMethod), to: Synthesize.self)
        let success = synthesize(record, sendSelector, &error)
        if !success { XCTFail("display gesture failed: \(String(describing: error))") }
        return success
    }
}
