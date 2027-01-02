//
//  VectorTilePainter+Roads.swift
//  OpenHikes
//
//  The roads of a drawn tile and the paths among them, in the order
//  OpenStreetMap Carto draws them: tunnels, then the ground, then bridges, and
//  at each level every casing before any surface, so a junction reads as one
//  road. The paths come first of the surfaces, under every road they meet.
//
//  The paths and the service roads are the vector extras' where a tile has
//  them, in place of the basemap's, which drops what Carto draws each by and
//  joins a road's ways into one line, so nothing can be said of them by their
//  ids. The roads being built are the extras' alone. The extras' layers of
//  paths and service roads hold every way of their kind from the zoom the map
//  first draws one, so the basemap's stand in only on a tile without that
//  layer.
//

import CoreGraphics

nonisolated extension VectorTilePainter {
    private enum Level: CaseIterable {
        case tunnel
        case ground
        case bridge

        init(_ feature: MapboxVectorTile.Feature) {
            self = feature.flag("is_tunnel") ? .tunnel : feature.flag("is_bridge") ? .bridge : .ground
        }
    }

    private struct StyledRoad {
        let outline: CGPath
        let line: VectorTileStyle.Line
        /// How wide it is drawn at the tile's zoom.
        let width: CGFloat
        /// How much of that is casing on each side: 0 where it has none.
        let casingSide: CGFloat
        let order: Int
        let level: Level
    }

    private struct StyledPath {
        let outline: CGPath
        let look: VectorTileStyle.PathLook
        let level: Level
    }

    func paintRoads() {
        let roads = styledRoads().sorted { $0.order < $1.order }
        let paths = styledPaths()
        for level in Level.allCases {
            let surfaces = roads.filter { $0.level == level }
            for road in surfaces { strokeCasing(road) }
            paint(paths.filter { $0.level == level }, on: level)
            if level == .ground { paintConstruction() }
            for road in surfaces { strokeInside(road) }
        }
    }

    /// What the tile's ways cover of its ground, for ``VectorTileGroundCover``:
    /// each way on the ground or over it, solid and as wide as it is drawn at
    /// this zoom, its casing or band included. The strokes ``paintRoads()``
    /// draws would not do: they leave a path broken and see-through, and stroke
    /// a tunnel, which covers nothing.
    func paintWayCover() {
        for road in styledRoads() where road.level != .tunnel {
            strokeCover(road.outline, width: road.width)
        }
        for path in styledPaths() where path.level != .tunnel {
            let isCased = path.level == .bridge && z >= VectorTileStyle.pathBridgeZ
            let band = isCased || z >= VectorTileStyle.pathBandZ ? path.look.bandWidth : 0
            strokeCover(path.outline, width: max(path.look.width, band, isCased ? path.look.bridgeCasingWidth : 0))
        }
        for road in styledConstruction() {
            strokeCover(road.outline, width: road.line.width.value(at: z))
        }
    }

    private func strokeCover(_ path: CGPath, width: CGFloat) {
        guard width > 0 else { return }
        context.saveGState()
        context.addPath(path)
        context.setStrokeColor(gray: 0, alpha: 1)
        context.setLineWidth(width * unit)
        context.setLineJoin(.round)
        context.setLineCap(.round)
        context.strokePath()
        context.restoreGState()
    }

    // MARK: Roads

    /// The basemap's roads, with the extras' service roads in place of its own
    /// where the tile has them.
    private func styledRoads() -> [StyledRoad] {
        let service = features(in: VectorTileRasterizer.serviceRoadsLayer, type: .line)
        let basemap = features(in: "roads", type: .line).compactMap { feature, geometry -> StyledRoad? in
            guard let kind = feature.string("kind") else { return nil }
            let detail = feature.string("kind_detail")
            if !service.isEmpty, VectorTileStyle.isServiceRoad(kind: kind, detail: detail) { return nil }
            return VectorTileStyle.road(kind: kind, detail: detail, service: feature.string("service"))
                .map { styled($0, feature, geometry) }
        }
        let own = service.compactMap { feature, geometry in
            VectorTileStyle.serviceRoad(service: feature.string("service")).map { styled($0, feature, geometry) }
        }
        return basemap + own
    }

    private func styled(
        _ road: VectorTileStyle.Road,
        _ feature: MapboxVectorTile.Feature,
        _ geometry: VectorTileGeometry
    ) -> StyledRoad {
        let line = road.line(at: z)
        let level = Level(feature)
        return StyledRoad(
            outline: geometry.path(of: feature),
            line: line,
            width: line.width.value(at: z),
            casingSide: line.casing.map { width(of: $0.side, on: level) } ?? 0,
            order: road.order,
            level: level
        )
    }

    /// None in a tunnel, where the road itself is drawn over the whole width.
    private func width(of side: VectorTileStyle.CasingSide, on level: Level) -> CGFloat {
        switch level {
        case .bridge: side.bridge.value(at: z)
        case .ground: side.ground.value(at: z)
        case .tunnel: 0
        }
    }

    private func strokeCasing(_ road: StyledRoad) {
        guard let casing = road.line.casing, road.casingSide > 0 else { return }
        strokePixels(
            road.outline,
            casing.color,
            width: road.width,
            // A bridge's ends square where the bridge does, rather than ringing
            // a short bridge with a round cap.
            cap: road.level == .bridge ? .butt : .round,
            as: .casing
        )
    }

    /// The road inside its casing. A way with a casing is a street, and its
    /// color a surface; a railway, a lift or a ferry is a line.
    private func strokeInside(_ road: StyledRoad) {
        var line = road.line
        if road.level == .tunnel { line.alpha *= VectorTileRasterizer.tunnelAlpha }
        if line.casing == nil {
            strokeWithCenter(road.outline, line)
        } else {
            let width = road.width - 2 * road.casingSide
            strokePixels(road.outline, line.color, width: width, cap: .round, alpha: line.alpha, as: .surface)
        }
    }

    private func paintConstruction() {
        for road in styledConstruction() {
            // The line is the surface of the road it is to be.
            strokeWithCenter(road.outline, road.line, cap: .butt, as: .surface)
        }
    }

    /// The roads being built that are drawn at this zoom.
    private func styledConstruction() -> [(outline: CGPath, line: VectorTileStyle.Line)] {
        features(in: VectorTileRasterizer.constructionLayer, type: .line).compactMap { feature, geometry in
            VectorTileStyle.construction(
                kind: feature.string("kind"),
                z: z,
                service: feature.string("service")
            )
            .map { (outline: geometry.path(of: feature), line: $0) }
        }
    }

    // MARK: Paths

    /// The extras' paths where the tile has them, and otherwise the basemap's.
    private func styledPaths() -> [StyledPath] {
        let own = features(in: VectorTileRasterizer.pathsLayer, type: .line)
        let basemap = features(in: "roads", type: .line).filter { $0.0.string("kind") == VectorTileStyle.pathKind }
        return (own.isEmpty ? basemap : own).compactMap { feature, geometry in
            let traits = own.isEmpty
                ? VectorTileStyle.pathTraits(detail: feature.string("kind_detail"), access: feature.string("access"))
                : VectorTileStyle.pathTraits(
                    kind: feature.string("kind"),
                    surface: feature.string("surface"),
                    tracktype: feature.string("tracktype"),
                    access: feature.string("access")
                )
            guard let traits, let look = VectorTileStyle.path(traits, z: z, palette: palette) else { return nil }
            return StyledPath(outline: geometry.path(of: feature), look: look, level: Level(feature))
        }
    }

    /// One level's paths: the casings of the bridges and the tunnels, then the
    /// band under each path, then the paths. On the ground the band lets the
    /// ground through; on a bridge and in a tunnel it is solid, and is what the
    /// casing is the edge of.
    private func paint(_ paths: [StyledPath], on level: Level) {
        let isCased = level == .tunnel || (level == .bridge && z >= VectorTileStyle.pathBridgeZ)
        for path in paths where isCased {
            if level == .tunnel {
                strokePixels(
                    path.outline,
                    VectorTileStyle.pathTunnelCasingColor,
                    width: path.look.tunnelCasingWidth,
                    dash: VectorTileStyle.pathTunnelCasingDash
                )
            } else {
                strokePixels(path.outline, VectorTileStyle.pathBridgeCasingColor, width: path.look.bridgeCasingWidth)
            }
        }
        if isCased || z >= VectorTileStyle.pathBandZ {
            for path in paths {
                strokePixels(
                    path.outline,
                    VectorTileStyle.pathBand,
                    width: path.look.bandWidth,
                    cap: level == .bridge ? .butt : .round,
                    alpha: isCased ? 1 : VectorTileStyle.pathBandAlpha,
                    as: .halo
                )
            }
        }
        for path in paths {
            strokePixels(
                path.outline,
                path.look.color,
                width: path.look.width,
                dash: path.look.dash,
                cap: path.look.cap,
                alpha: path.look.alpha
            )
        }
    }

    /// A line of `width` pixels of a 256-pixel tile, its dashes in the same
    /// pixels: Carto's units for a path, whose dashes do not widen with it as a
    /// ``VectorTileStyle/Line``'s do.
    func strokePixels(
        _ path: CGPath,
        _ color: CGColor,
        width: CGFloat,
        dash: [CGFloat] = [],
        cap: CGLineCap = .butt,
        alpha: CGFloat = 1,
        as role: VectorTilePalette.Role = .line
    ) {
        guard width > 0 else { return }
        context.saveGState()
        context.setAlpha(alpha)
        context.addPath(path)
        context.setStrokeColor(palette.color(color, as: role))
        context.setLineWidth(width * unit)
        context.setLineJoin(.round)
        context.setLineCap(cap)
        if !dash.isEmpty {
            context.setLineDash(phase: 0, lengths: dash.map { $0 * unit })
        }
        context.strokePath()
        context.restoreGState()
    }
}
