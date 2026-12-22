//
//  TrailPlaceFactLinkTests.swift
//  OpenHikesDataTests
//
//  Where a tap on a place's phone number or website leads. The tags are
//  free text from strangers, so half of this is what must not become a link.
//

import Foundation
@testable import OpenHikesData
import Testing

@Suite("Trail place links")
struct TrailPlaceFactLinkTests {
    private static func link(_ kind: TrailPlaceFact.Kind, _ value: String) -> String? {
        TrailPlaceFact(kind: kind, value: value).link?.absoluteString
    }

    @Test(
        "a phone tag dials its first number",
        arguments: [
            ("+49 8652 4350", "tel:+4986524350"),
            ("+49 8652 4350;+49 171 1234567", "tel:+4986524350"),
            ("+49 8652 4350; +49 171 1234567", "tel:+4986524350"),
            (";+49 8652 4350", "tel:+4986524350"),
            ("yes;+49 8652 4350", "tel:+4986524350"),
            ("112;140", "tel:112"),
            // Lists written with something other than the semicolon.
            ("+49 8652 4350, +49 171 1234567", "tel:+4986524350"),
            ("+49 8652 4350 / +49 171 1234567", "tel:+4986524350"),
            ("+49 8652 4350\n+49 171 1234567", "tel:+4986524350"),
            ("08652/4350", "tel:086524350"),
            ("+41 79 123'45'67", "tel:+41791234567"),
            ("+49\u{A0}8652\u{2013}4350", "tel:+4986524350"),
            ("(+49) 8652 4350", "tel:+4986524350"),
        ]
    )
    func phoneDialsItsFirstNumber(value: String, link: String) {
        #expect(Self.link(.phone, value) == link)
    }

    @Test(
        "a bracketed zero is dropped after a country code that is dialed without it",
        arguments: [
            ("+49 (0)8652 4350", "tel:+4986524350"),
            ("+44(0)20 7946 0018", "tel:+442079460018"),
            ("+43 [0] 5412 66200", "tel:+43541266200"),
            ("0049 (0)8652 4350", "tel:004986524350"),
            ("+39 (0)471 123456", "tel:+390471123456"),
            ("0039 (0)471 123456", "tel:00390471123456"),
            ("+378 (0)549 882914", "tel:+3780549882914"),
            ("+225 (0)7 07 12 34 56", "tel:+2250707123456"),
            // No country code: the zero is dialed.
            ("(0)8652 4350", "tel:086524350"),
        ]
    )
    func bracketedZero(value: String, link: String) {
        #expect(Self.link(.phone, value) == link)
    }

    @Test(
        "an extension or a word is not dialed with the number",
        arguments: [
            ("+49 8652 4350 ext. 12", "tel:+4986524350"),
            ("+49 8652 4350 x12", "tel:+4986524350"),
            ("+49 8652 4350 #12", "tel:+4986524350"),
            ("08652 4350+12", "tel:086524350"),
            ("Tel. +49 8652 4350 (hut)", "tel:+4986524350"),
            ("24/7 +49 8652 4350", "tel:+4986524350"),
        ]
    )
    func extensionIsNotDialed(value: String, link: String) {
        #expect(Self.link(.phone, value) == link)
    }

    /// `isNumber` accepts all of these characters. Only the decimal digits are
    /// keys of a telephone, whatever script they are written in.
    @Test(
        "digits of another script are dialed as ASCII, and other numerals are not dialed",
        arguments: [
            ("+٩٦٢ ٣ ٢١٥ ٦٠٢٠", "tel:+96232156020"),
            ("＋８１－２６３－９５－２００１", "tel:+81263952001"),
            ("+49 8652 4350²", "tel:+4986524350"),
            ("+49 8652 4350 ½", "tel:+4986524350"),
        ]
    )
    func otherNumerals(value: String, link: String) {
        #expect(Self.link(.phone, value) == link)
    }

    @Test(
        "a phone tag with no whole number in it is no link",
        arguments: [
            "yes", "", ";", "+", "+49", "12", "½²³", "٫", "Hut 2: ask inside",
            // Cut short by its words.
            "1-800-HIKING", "+49 8652 HUT",
            // Two numbers run together.
            "+49 8652 4350 / 0171 1234567",
        ]
    )
    func noNumberNoLink(value: String) {
        #expect(Self.link(.phone, value) == nil)
    }

    @Test(
        "a website tag opens its first page",
        arguments: [
            ("https://hut.example", "https://hut.example"),
            ("HTTP://hut.example/a", "HTTP://hut.example/a"),
            ("https://hut.example;https://alpenverein.example", "https://hut.example"),
            ("https://hut.example; https://alpenverein.example", "https://hut.example"),
            ("https://hut.example ;HTTPS://alpenverein.example", "https://hut.example"),
            ("https://hut.example;www.alpenverein.example", "https://hut.example"),
            ("https://x.example/a;b=1", "https://x.example/a;b=1"),
        ]
    )
    func websiteOpensItsFirstPage(value: String, link: String) {
        #expect(Self.link(.website, value) == link)
    }

    @Test(
        "a website tag that names no web page is no link",
        arguments: [
            "yes", "", ";", "www.hut.example", "httpfoo://hut.example", "javascript:alert(1)",
            "tel:+4986524350", "https:", "https://", "https://hut.example;alpenverein.example",
        ]
    )
    func noPageNoLink(value: String) {
        #expect(Self.link(.website, value) == nil)
    }

    @Test("no other fact is a link", arguments: TrailPlaceFact.Kind.allCases)
    func otherFactsAreNoLink(kind: TrailPlaceFact.Kind) {
        guard kind != .phone, kind != .website else { return }
        #expect(Self.link(kind, "https://hut.example") == nil)
        #expect(Self.link(kind, "+49 8652 4350") == nil)
    }
}
