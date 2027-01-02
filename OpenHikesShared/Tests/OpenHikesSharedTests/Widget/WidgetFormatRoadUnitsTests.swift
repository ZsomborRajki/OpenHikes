//
//  WidgetFormatRoadUnitsTests.swift
//  OpenHikesSharedTests
//

import Foundation
@testable import OpenHikesShared
import Testing

@Suite("What a region's road units are kept under")
struct WidgetFormatRoadUnitsTests {
    /// `Locale.current` is the only locale that carries the setting beside an
    /// unchanged identifier, and a suite cannot change it, so the key is made from
    /// its two parts here.
    @Test("one identifier under two measurement systems is two answers")
    func keyHoldsTheMeasurementSystem() {
        let region = WidgetFormat.RoadUnitsKey(Locale(identifier: "en_US"))
        #expect(region == WidgetFormat.RoadUnitsKey(identifier: "en_US", measurementSystem: .us))
        #expect(region != WidgetFormat.RoadUnitsKey(identifier: "en_US", measurementSystem: .metric))
    }

    @Test("a locale's own measurement system decides both the distance and the height")
    func heightAgreesWithDistance() {
        let metric = Locale(identifier: "en_US@measure=metric")
        #expect(WidgetFormat.length(meters: 5000, locale: metric).hasSuffix("km"))
        #expect(WidgetFormat.elevation(meters: 1250, locale: metric).hasSuffix("m"))
        #expect(WidgetFormat.elevation(meters: 1250, locale: Locale(identifier: "en_US")).hasSuffix("ft"))
    }
}
