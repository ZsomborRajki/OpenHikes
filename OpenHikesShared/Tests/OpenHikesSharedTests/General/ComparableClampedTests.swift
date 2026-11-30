//
//  ComparableClampedTests.swift
//  OpenHikesSharedTests
//
//  Pins `clamped(to:)`, and above all its answer for NaN, which the two
//  hand-typed spellings it replaced disagreed on: the lower bound, so the
//  answer is always in the range.
//

@testable import OpenHikesShared
import Testing

@Suite("Clamping to a range")
struct ComparableClampedTests {
    @Test("a value inside the range is itself, the bounds included", arguments: [0.0, 0.25, 1.0])
    func insideIsItself(value: Double) {
        #expect(value.clamped(to: 0...1) == value)
    }

    @Test("a value below the range is its lower bound")
    func belowIsLowerBound() {
        #expect((-0.5).clamped(to: 0.0...1) == 0)
        #expect((-Double.infinity).clamped(to: 0.0...1) == 0)
        #expect((-3).clamped(to: 0...9) == 0)
    }

    @Test("a value above the range is its upper bound")
    func aboveIsUpperBound() {
        #expect(1.5.clamped(to: 0.0...1) == 1)
        #expect(Double.infinity.clamped(to: 0.0...1) == 1)
        #expect(12.clamped(to: 0...9) == 9)
    }

    @Test("NaN is the lower bound, never NaN")
    func notANumberIsLowerBound() {
        #expect(Double.nan.clamped(to: 0...1) == 0)
        #expect(Double.nan.clamped(to: -85...85) == -85)
        #expect(Double.signalingNaN.clamped(to: 2...3) == 2)
    }

    @Test("a range of one value holds everything to it")
    func singleValueRange() {
        #expect(0.7.clamped(to: 0...0) == 0)
        #expect(Double.nan.clamped(to: 0...0) == 0)
    }
}
