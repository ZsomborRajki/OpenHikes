//
//  WalkShareFigureTextTests.swift
//  OpenHikesTests
//
//  A share card's figure split into its numbers and its units, which is what
//  lets the card draw the unit small beside the number.
//

@testable import OpenHikes
import Testing

@Suite("Walk share figure text")
struct WalkShareFigureTextTests {
    private typealias Run = WalkShareFigureText.Run

    @Test("a number and its unit are two runs, the space with the unit")
    func numberThenUnit() {
        #expect(WalkShareFigureText.runs(of: "11 km") == [
            Run(text: "11", isNumber: true),
            Run(text: " km", isNumber: false),
        ])
        #expect(WalkShareFigureText.runs(of: "62%") == [
            Run(text: "62", isNumber: true),
            Run(text: "%", isNumber: false),
        ])
    }

    @Test("a duration alternates, and the space between its parts is not number")
    func duration() {
        #expect(WalkShareFigureText.runs(of: "3h 50m") == [
            Run(text: "3", isNumber: true),
            Run(text: "h ", isNumber: false),
            Run(text: "50", isNumber: true),
            Run(text: "m", isNumber: false),
        ])
    }

    @Test(
        "a decimal or grouping mark between digits stays with the number",
        arguments: ["2.8 km/h", "2,8 km/h", "1,234 m", "1 234 m", "1\u{202F}234 m", "1’234 m", "3:50 h"]
    )
    func marksInsideANumber(value: String) throws {
        let runs = WalkShareFigureText.runs(of: value)

        try #require(runs.count == 2)
        #expect(runs[0].isNumber && !runs[1].isNumber)
        #expect(runs[1].text.first == " ", "the space before the unit goes with the unit")
    }

    @Test("a mark that only follows a number is not part of it")
    func trailingMark() {
        #expect(WalkShareFigureText.runs(of: "5.") == [
            Run(text: "5", isNumber: true),
            Run(text: ".", isNumber: false),
        ])
    }

    @Test("the runs joined are the figure, whatever it is", arguments: ["", "km", "12", "3h 50m", "−4 °C", "1 234,5 m"])
    func runsRejoin(value: String) {
        #expect(WalkShareFigureText.runs(of: value).map(\.text).joined() == value)
    }
}
