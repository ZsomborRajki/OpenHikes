//
//  CuratedTrailSourceTests+Geometry.swift
//  OpenHikesTests
//
//  What a search keeps when the listing pass gets through and the geometry pass
//  is refused. That is ordinary: Overpass allows an address a handful of slots,
//  and one search spends two of them.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import Testing

extension CuratedTrailSourceTests {
    /// The rows are real trails with names and pins, and stay without their
    /// lines.
    @Test("a refused geometry pass keeps the rows the listing pass paid for")
    func aRefusedGeometryPassKeepsTheRows() async throws {
        let (source, stub) = Self.makeSource([
            Self.ok(Self.listingBody),
            OverpassHTTPResponse(
                data: Data(),
                statusCode: Self.httpRateLimited,
                headers: ["retry-after": "120"]
            ),
        ])

        let completion = try await Self.completion(source)

        #expect(
            completion.trails.map(\.name) == ["Near Loop", "Far Path"],
            "both day hikes are still offered, nearest first"
        )
        // Outside the macro: a key path passed to `allSatisfy` reads as a
        // throwing call inside `#expect`, and a closure would trip
        // `prefer_key_path`.
        let everyLineMissing = completion.trails.allSatisfy(\.route.isEmpty)
        #expect(everyLineMissing, "there are no lines, and nothing here pretends otherwise")
        #expect(completion.notice == .outage(.rateLimited(retryAfter: 120)))
        #expect(await stub.requestCount == 2, "the refusal is not retried into")
    }

    /// A relation that was deleted or is too fragmented to assemble will never
    /// have a line, so the refusal of the others must not keep its row.
    @Test("a route with nothing to draw stays out of a refused page")
    func anUndrawableRouteStaysOut() async throws {
        // Three day hikes the second time: one drawn already, one Overpass has
        // nothing for, and one not asked about yet, which is what makes the
        // second geometry pass happen.
        let secondListing = """
        {"elements":[
            {"type":"relation","id":11,"tags":{"name":"Near Loop","route":"hiking"},
            "bounds":{"minlat":47.620,"minlon":12.970,"maxlat":47.628,"maxlon":12.980}},
            {"type":"relation","id":44,"tags":{"name":"Newcomer","route":"hiking"},
            "bounds":{"minlat":47.650,"minlon":13.000,"maxlat":47.658,"maxlon":13.010}},
            {"type":"relation","id":22,"tags":{"name":"Far Path","route":"hiking"},
            "bounds":{"minlat":47.700,"minlon":13.050,"maxlat":47.708,"maxlon":13.060}}
        ]}
        """
        let (source, _) = Self.makeSource([
            Self.ok(Self.listingBody),
            // Answers about one of the two it was asked for, so the other is
            // cached as having nothing to draw.
            Self.ok("""
            {"elements":[
                {"type":"relation","id":11,"tags":{"name":"Near Loop","route":"hiking"},
                "bounds":{"minlat":47.620,"minlon":12.970,"maxlat":47.628,"maxlon":12.980},
                "members":[{"type":"way","role":"","geometry":[
                    {"lat":47.620,"lon":12.970},{"lat":47.628,"lon":12.980}]}]}
            ]}
            """),
            Self.ok(secondListing),
            OverpassHTTPResponse(
                data: Data(),
                statusCode: Self.httpRateLimited,
                headers: ["retry-after": "120"]
            ),
        ])
        _ = try await Self.completion(source)

        let completion = try await Self.completion(source)

        #expect(
            completion.trails.map(\.name) == ["Near Loop", "Newcomer"],
            "the route with nothing to draw is not kept by somebody else's refusal"
        )
        #expect(
            completion.trails.first { $0.name == "Newcomer" }?.route.isEmpty == true,
            "the one that was refused is the one standing without a line"
        )
        #expect(completion.notice == .outage(.rateLimited(retryAfter: 120)))
    }
}
