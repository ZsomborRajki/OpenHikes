//
//  TrailPointDecodingTests.swift
//  OpenHikesTests
//
//  What an Overpass element without tags does to the answer it came in.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import Testing

@Suite("Trail point decoding")
struct TrailPointDecodingTests {
    @Test("an element with no tags is left out, and the rest of the answer is read", arguments: [
        "",
        #","tags":null"#,
        #","tags":{}"#,
    ])
    func anElementWithoutTagsCostsOnlyItself(tags: String) throws {
        let answer = Data(#"""
        {"elements":[
        {"type":"node","id":1,"lat":47.60,"lon":12.95\#(tags)},
        {"type":"node","id":2,"lat":47.61,"lon":12.96,"tags":{"natural":"peak","name":"Watzmann"}}
        ]}
        """#.utf8)

        let places = try TrailPointDecoding.found(in: answer)

        #expect(places.map(\.name) == ["Watzmann"])
        #expect(places.first?.symbol == .summit)
    }

    @Test("tags that are not words refuse the answer")
    func malformedTagsAreRefused() {
        let answer = Data(#"{"elements":[{"type":"node","id":1,"lat":47.60,"lon":12.95,"tags":[]}]}"#.utf8)

        #expect(throws: TrailGraphProviderError.self) { try TrailPointDecoding.found(in: answer) }
    }
}
