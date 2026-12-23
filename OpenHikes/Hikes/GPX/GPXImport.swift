//
//  GPXImport.swift
//  OpenHikes
//
//  Reads a .gpx file with Foundation's XML parser. Prefers track points,
//  falling back to route points, then waypoints.
//

import Algorithms
import CoreLocation
import Foundation
import OpenHikesData
import OpenHikesShared

nonisolated enum GPXImport {
    struct Point: Sendable {
        let coordinate: CLLocationCoordinate2D
        let elevation: Double?
        let time: Date?
    }

    /// A `<wpt>` the file marked as a photograph: where one was taken, and
    /// when. It becomes a ``HikePhoto`` with ``HikePhoto/isPlaceOnly`` set.
    ///
    /// `<link>` is ignored, including one ``HikeArchive`` wrote: this importer
    /// is handed a lone `.gpx`, with no archive around it to resolve the path
    /// against.
    struct Photograph: Sendable {
        let coordinate: CLLocationCoordinate2D
        let elevation: Double?
        /// Required, because any stand-in for a missing `<time>` would sort the
        /// photograph where it was not taken.
        let capturedAt: Date
    }

    struct Track: Sendable {
        let name: String?
        let trackDescription: String?
        let author: String?
        let keywords: String?
        /// When the walk began: its first timestamped point, or, for a lone
        /// track with none, the file's own `<time>`
        /// (``GPXImport/firstStamp(of:)``).
        let startTime: Date?
        let points: [Point]
        let route: [RouteCoordinate]
        let distanceMeters: Double
        let photographs: [Photograph]
        /// Every other `<wpt>`, whichever app wrote the file.
        let places: [TrailPlace]
        /// Where each of ``places`` stands among the file's places, rising.
        /// ``GPXImport/placesKept(of:)`` needs it to keep the file's first ones
        /// once they are shared out among several tracks.
        let placeOffsets: [Int]

        /// Built from `<trkseg>`-shaped runs rather than one flat list, so that
        /// the leg joining two segments is a pause (``RouteBoundary``) and
        /// counts for no distance.
        ///
        /// A pause and not ``RouteProvenance/inferred``, even in another app's
        /// file that segments for its own reasons: a segment break is the
        /// *writer* saying the recording stopped there, where an inference
        /// would be a claim of ours about ground nobody recorded.
        ///
        /// `route` is ``route(of:)``'s line through `segments`, for a caller
        /// that has drawn it already, so that a file at the point limit does
        /// not hold its lines twice. Left empty, the track draws its own.
        init(
            name: String?,
            trackDescription: String?,
            author: String?,
            keywords: String?,
            startTime: Date?,
            segments: [[Point]],
            route: [RouteCoordinate] = [],
            photographs: [Photograph] = [],
            places: [(offset: Int, element: TrailPlace)] = []
        ) {
            self.name = name
            self.trackDescription = trackDescription
            self.author = author
            self.keywords = keywords
            self.startTime = startTime
            self.photographs = photographs
            self.places = places.map(\.element)
            placeOffsets = places.map(\.offset)
            points = Array(segments.joined())
            self.route = route.isEmpty ? Self.route(of: segments) : route
            distanceMeters = self.route.lengthMeters
        }

        /// The one line through `segments`, with each leg that joins two of
        /// them marked as a ``RouteBoundary/paused``. ``GPXTrackSplit`` shares
        /// a file's waypoints out along these lines before the tracks exist,
        /// and the marks keep a waypoint on a join off a track that never
        /// walked there.
        static func route(of segments: [[Point]]) -> [RouteCoordinate] {
            var coordinates: [RouteCoordinate] = []
            coordinates.reserveCapacity(segments.reduce(0) { $0 + $1.count })
            for (offset, segment) in segments.enumerated() {
                for (index, point) in segment.enumerated() {
                    coordinates.append(
                        RouteCoordinate(
                            latitude: point.coordinate.latitude,
                            longitude: point.coordinate.longitude,
                            elevation: point.elevation,
                            timestamp: point.time,
                            // The mark belongs to the point a segment *opens*
                            // with, because a boundary describes the leg
                            // arriving at a point.
                            boundary: offset > 0 && index == 0 ? .paused : nil
                        )
                    )
                }
            }
            return coordinates
        }
    }

    /// Parses the file at `url`, which has to hold exactly one track. A
    /// one-point file parses *successfully*: refusing it is the import's call
    /// (``ImportFailure/tooShort``).
    static func load(from url: URL, limits: Limits = .standard) throws(ImportFailure) -> Track {
        let tracks = try contents(of: try document(at: url, limits: limits), limits: limits).tracks
        guard tracks.count == 1, let track = tracks.first else { throw .multipleTracks }
        return track
    }

    /// The file read and parsed, before any of it is judged as a track.
    private static func document(at url: URL, limits: Limits) throws(ImportFailure) -> ParsedDocument {
        // Asked of the file system first, because `Data(contentsOf:)` brings
        // the whole file in as one allocation.
        if let reportedSize = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
           reportedSize > limits.maximumFileSizeBytes { throw .tooLarge }
        guard let data = try? Data(contentsOf: url), !data.isEmpty else { throw .unreadable }
        // A file vended by a document provider may report no size.
        guard data.count <= limits.maximumFileSizeBytes else { throw .tooLarge }

        let documentParser = DocumentParser(maximumPointCount: limits.maximumPointCount)
        let parser = XMLParser(data: data)
        parser.delegate = documentParser
        parser.shouldProcessNamespaces = true
        parser.shouldReportNamespacePrefixes = false
        parser.shouldResolveExternalEntities = false
        // An aborted parse and a malformed one both come back `false`.
        guard parser.parse() else {
            throw documentParser.hasExceededPointLimit ? .tooLarge : .unreadable
        }
        return documentParser.document
    }

    /// Parses the file at `url` into one track per `<trk>` (or `<rte>`) that
    /// carries usable points, in the order the file lists them.
    ///
    /// Each becomes its own hike, never one line joined across the gaps, and
    /// the file's loose `<wpt>`s go to the track they lie on
    /// (``GPXTrackSplit``). Past ``Limits/maximumTrackCount`` the file is
    /// refused as ``ImportFailure/tooLarge``.
    static func loadAll(from url: URL, limits: Limits = .standard) throws(ImportFailure) -> Contents {
        try contents(of: try document(at: url, limits: limits), limits: limits)
    }

    private static func contents(of document: ParsedDocument, limits: Limits) throws(ImportFailure) -> Contents {
        // Chosen on what the file *contains*, not on what survives validation,
        // so that a file full of unprojectable `<trkpt>`s says its track is
        // unusable instead of importing a route's few turn markers in its
        // place.
        let hasTrackPoints = document.trackSegments.contains { !$0.points.isEmpty }
        let hasGeometryOfItsOwn = hasTrackPoints
            || document.routeSegments.contains { !$0.points.isEmpty }
        // The words go with the flavour the points came from: `<rte>`s and
        // `<trk>`s are counted apart, and one's index names nothing in the
        // other's table.
        let (source, words) = if hasTrackPoints {
            (document.trackSegments, document.trackWords)
        } else if document.routeSegments.contains(where: { !$0.points.isEmpty }) {
            (document.routeSegments, document.routeWords)
        } else {
            // Waypoints are loose children of `<gpx>`, so the whole file is
            // their one container.
            ([ParsedSegment(containerIndex: 0, points: document.waypoints)], document.trackWords)
        }

        let usable: [(container: Int, points: [Point])] = source.compactMap { segment in
            let points = droppingPlaceholders(
                from: segment.points.compactMap(point),
                isRecordedTrack: hasTrackPoints
            )
            return points.isEmpty ? nil : (segment.containerIndex, points)
        }
        guard !usable.isEmpty else { throw .noUsablePoints }
        // Grouped on the segments that survived, so that a `<trk>` with no
        // usable point neither becomes a hike nor stops the others.
        let grouped: [(container: Int, segments: [[Point]])] = usable.chunked(on: \.container)
            .map { container, segments in (container, segments.map(\.points)) }
        // A `<trk>` of fewer than two points is left out whenever another has a
        // line. Counted, a stray one-point track beside a real one would make
        // the file a split, which drops the waypoints off the line and the
        // file's own words. A file whose every track is a single point keeps
        // them all, so that the import still refuses it as too short.
        let isLine = { (segments: [[Point]]) in segments.reduce(0) { $0 + $1.count } >= 2 }
        let containers = grouped.contains { isLine($0.segments) } ? grouped.filter { isLine($0.segments) } : grouped
        guard containers.count <= limits.maximumTrackCount else { throw .tooLarge }
        guard containers.count > 1 else {
            let only = containers[0]
            let track = singleTrack(
                from: document,
                words: words.of(only.container),
                segments: only.segments,
                hasGeometryOfItsOwn: hasGeometryOfItsOwn
            )
            return Contents(tracks: [track])
        }
        return splitTracks(from: document, words: words, containers: containers)
    }

    /// The one hike a single-track file becomes: the file's own name, notes and
    /// waypoints all belong to it.
    private static func singleTrack(
        from document: ParsedDocument,
        words: ContainerWords.Entry,
        segments: [[Point]],
        hasGeometryOfItsOwn: Bool
    ) -> Track {
        Track(
            name: nonEmpty(words.name)
                ?? nonEmpty(document.fileWords.chosen.name),
            // Bounded here, where the file enters (``BoundedText``);
            // ``HikeImport`` bounds the name. Whichever source wins is picked
            // first and cut second.
            trackDescription: BoundedText.bounded(
                nonEmpty(words.description)
                    ?? nonEmpty(words.comment)
                    ?? nonEmpty(document.fileWords.chosen.description),
                to: .notes
            ),
            author: BoundedText.bounded(document.fileWords.chosen.author, to: .credit),
            keywords: BoundedText.bounded(document.fileWords.chosen.keywords, to: .keywords),
            // The file's `<time>` only for a line with no clock of its own.
            startTime: firstStamp(of: segments) ?? document.fileWords.chosen.time,
            segments: segments,
            // Only when the route came from somewhere else: a file whose
            // waypoints *are* its geometry would have a photograph or a place
            // pinned to every vertex of its line.
            photographs: hasGeometryOfItsOwn
                ? document.waypoints.compactMap(photograph)
                : [],
            // Uncapped: the cap is the import's to spend, and cut here nothing
            // could count what it left out.
            places: hasGeometryOfItsOwn
                ? Array(document.waypoints.compactMap(place).enumerated())
                : []
        )
    }

    /// One hike per track of a file that holds several.
    ///
    /// Each keeps its own `<name>`, `<desc>` and start. The file's own name and
    /// `<time>` belong to no one day, so no track is given them. The author and
    /// keywords go with every one. The loose `<wpt>`s are shared out by
    /// ``GPXTrackSplit``, and one that lies on no track is dropped.
    ///
    /// Each track is measured as the line its hike will store. Joined flat, the
    /// leg between two `<trkseg>`s would be measured as trail, and take a
    /// waypoint from the day that did pass it.
    private static func splitTracks(
        from document: ParsedDocument,
        words: ContainerWords,
        containers: [(container: Int, segments: [[Point]])]
    ) -> Contents {
        let routes = containers.map { Track.route(of: $0.segments) }
        // Uncapped, numbered by where each stands in the file: see
        // ``maximumPlaces``.
        let places = document.waypoints.compactMap(place)
        let photographs = document.waypoints.compactMap(photograph)
        let split = GPXTrackSplit(routes)
        let placesByTrack = split.assign(Array(places.enumerated()), at: \.element.clCoordinate)
        let photographsByTrack = split.assign(photographs, at: \.coordinate)
        let placed = placesByTrack.joined().count + photographsByTrack.joined().count
        let tracks = containers.enumerated().map { offset, container in
            let own = words.of(container.container)
            return Track(
                name: nonEmpty(own.name),
                trackDescription: BoundedText.bounded(
                    nonEmpty(own.description) ?? nonEmpty(own.comment),
                    to: .notes
                ),
                author: BoundedText.bounded(document.fileWords.chosen.author, to: .credit),
                keywords: BoundedText.bounded(document.fileWords.chosen.keywords, to: .keywords),
                startTime: firstStamp(of: container.segments),
                segments: container.segments,
                route: routes[offset],
                photographs: photographsByTrack[offset],
                places: placesByTrack[offset]
            )
        }
        return Contents(tracks: tracks, unplacedWaypoints: places.count + photographs.count - placed)
    }

    /// The first time among `segments`' points: when a timed track began, and
    /// so its hike's date, whether it is alone in its file or one of several.
    /// Never the file's own `<time>` first: GPX makes that the file's creation
    /// date, and a New Year's Eve walk exported after the holidays would land
    /// in January.
    ///
    /// Read through the segments, because a flattened copy of a
    /// half-million-point file is an array for one timestamp.
    private static func firstStamp(of segments: [[Point]]) -> Date? {
        segments.lazy.joined().first { $0.time != nil }?.time
    }

    /// How many `<wpt>`s of a file may become places in one import.
    ///
    /// A cap, because every place is a ``TrailPoint`` row and so a CloudKit
    /// record in the hiker's private database. Not a refusal, because the line
    /// is fine. Per import and not per track, or a file of many tracks could
    /// write thousands. No hand-made route reaches it: a long alpine traverse
    /// carries a few dozen.
    ///
    /// Spent on the tracks the hiker chose, in the file's order
    /// (``placesKept(of:)``), so that a place on an unticked track costs no
    /// slot. The confirmation counts what it cuts, and a file of one track,
    /// which asks nothing, says so afterwards (``HikeImportPlaceNotice``).
    static let maximumPlaces = 200

    /// A `<wpt>` read as a marked place, or `nil` for one that is a photograph
    /// or has no usable coordinate.
    ///
    /// `<sym>` is read through ``TrailPlaceSymbol``'s own raw values, so a file
    /// this app wrote round-trips. Anything else keeps its name and note and
    /// gets no symbol, rather than a guess at somebody else's table. The name
    /// and note are bounded here, where the file enters (``BoundedText``).
    private static func place(_ waypoint: ParsedPoint) -> TrailPlace? {
        guard !isPhotograph(waypoint), let point = point(waypoint) else { return nil }
        return TrailPlace(
            coordinate: point.coordinate,
            name: BoundedText.boundedOrEmpty(waypoint.name, to: .title),
            symbol: waypoint.symbol.flatMap(symbol(named:)),
            note: BoundedText.boundedOrEmpty(waypoint.note, to: .notes),
            osm: waypoint.osm
        )
    }

    /// A `<wpt>` read as a photograph, or `nil` for one that is not.
    /// ``isPhotograph(symbol:name:isTimed:photographName:)`` is the rule.
    private static func photograph(_ waypoint: ParsedPoint) -> Photograph? {
        guard isPhotograph(waypoint) else { return nil }
        // The track point's own guards, so a photograph is refused where a
        // track point would be.
        guard let point = point(waypoint), let capturedAt = point.time else { return nil }
        return Photograph(
            coordinate: point.coordinate,
            elevation: point.elevation,
            capturedAt: capturedAt
        )
    }

    private static func point(_ waypoint: ParsedPoint) -> Point? {
        // Rejected, where `Mercator` clamps to keep drawing safe: a track
        // within 5° of a pole is bad data, not something to move onto the map's
        // edge.
        guard
            let lat = waypoint.latitude, let lon = waypoint.longitude,
            Mercator.isRepresentable(latitude: lat, longitude: lon)
        else { return nil }
        return Point(
            coordinate: CLLocationCoordinate2D(latitude: lat, longitude: lon),
            // `Double.init` accepts `nan`, `1e400` and a placeholder like
            // `-9999`; ``PlausibleElevation`` refuses them all. The point keeps
            // its coordinate, because a route can do without a height and not
            // without a point.
            elevation: PlausibleElevation.validated(waypoint.elevation),
            time: waypoint.time
        )
    }

    /// Whether a `<wpt>` is labelled as one of our photographs. One predicate
    /// for both readings, so that no `<wpt>` is a photograph and a place.
    private static func isPhotograph(_ waypoint: ParsedPoint) -> Bool {
        isPhotograph(symbol: waypoint.symbol, name: waypoint.name, isTimed: waypoint.time != nil)
    }

    private static func nonEmpty(_ string: String?) -> String? {
        guard let trimmed = string?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else { return nil }
        return trimmed
    }
}

nonisolated private extension GPXImport {
    private struct ParsedPoint {
        var latitude: Double?
        var longitude: Double?
        var elevation: Double?
        var time: Date?
        /// Read for a `<wpt>` only: a long track that names its points would
        /// pay three string stores a point for what nothing reads.
        var name: String?
        var symbol: String?
        var note: String?
        /// The OpenStreetMap element a `<link href>` names, which is what
        /// ``GPXExport`` writes for a place that came from there. `nil` for any
        /// other link.
        var osm: TrailPlaceOSM?
    }

    /// One run of points that the file itself kept together: a `<trkseg>`, or a
    /// `<rte>`.
    private struct ParsedSegment {
        /// Which `<trk>`/`<rte>` this run came from. Segments of one track are
        /// a paused recording; separate tracks are separate walks.
        let containerIndex: Int
        var points: [ParsedPoint] = []
    }

    /// The `<name>`, `<desc>` and `<cmt>` of each `<trk>`, or of each `<rte>`,
    /// by container index.
    private struct ContainerWords {
        struct Entry {
            var name, description, comment: String?
        }

        var entries: [Int: Entry] = [:]

        func of(_ container: Int) -> Entry { entries[container] ?? Entry() }
    }

    private struct ParsedDocument {
        var fileWords = FileWordSources()
        /// Each `<trk>`'s own words and each `<rte>`'s, by its index among its
        /// own kind, which is a segment's ``ParsedSegment/containerIndex``.
        var trackWords = ContainerWords()
        var routeWords = ContainerWords()
        var trackSegments: [ParsedSegment] = []
        var routeSegments: [ParsedSegment] = []
        var waypoints: [ParsedPoint] = []
    }

    private final class DocumentParser: NSObject, XMLParserDelegate {
        /// GPX element names. XML is case-sensitive and `XMLParser` reports the
        /// local name verbatim, so these are compared as they are.
        private enum Element {
            static let root = "gpx"
            static let track = "trk"
            static let trackSegment = "trkseg"
            static let trackPoint = "trkpt"
            static let route = "rte"
            static let routePoint = "rtept"
            static let waypoint = "wpt"
            static let metadata = "metadata"
            static let author = "author"
            static let name = "name"
            static let description = "desc"
            static let comment = "cmt"
            static let keywords = "keywords"
            static let elevation = "ele"
            static let time = "time"
            static let symbol = "sym"
            static let link = "link"
            /// What ``path`` holds for an element of another namespace, and for
            /// everything inside one. A `#` cannot begin an XML name.
            static let foreign = "#foreign"
        }

        private enum PointKind {
            case track
            case route
            case waypoint
        }

        private struct PendingPoint {
            let kind: PointKind
            let element: String
            var value: ParsedPoint
        }

        /// How a `<time>` is read — see `GPXImport+Time.swift`.
        private let times = TimeReader()
        private let maximumPointCount: Int
        private var path: [String] = []
        /// The namespace of the file's root, `nil` for a file that names none.
        /// Taken from the root rather than listed, so that GPX 1.0, 1.1 and an
        /// exporter's own spelling of either all read as themselves.
        private var documentNamespace: String?
        /// How many elements deep the parse is inside one of another namespace.
        /// An extension can reuse GPX's own names, and a Garmin or Strava
        /// `<…:trkpt>` must not become a point of the track, nor anything
        /// inside it.
        private var foreignDepth = 0
        private var text = ""
        private var currentTrackIndex = -1
        private var currentRouteIndex = -1
        /// Whether a run is open to append to, per flavour. A point that
        /// arrives with none open opens one: GPX allows a `<trkpt>` only inside
        /// a `<trkseg>`, but files in the wild write `<trk><trkpt/></trk>`, and
        /// their points still belong to the track.
        private var hasOpenTrackSegment = false
        private var hasOpenRouteSegment = false
        private var pendingPoint: PendingPoint?
        private var parsedPointCount = 0

        var document = ParsedDocument()
        /// Set the moment the file goes past ``maximumPointCount``, which is
        /// also when the parse is abandoned, since `XMLParser.parse()` reports
        /// a stop and a malformed document alike.
        private(set) var hasExceededPointLimit = false

        init(maximumPointCount: Int) {
            self.maximumPointCount = maximumPointCount
        }

        func parser(
            _ parser: XMLParser,
            didStartElement elementName: String,
            namespaceURI: String?,
            qualifiedName qName: String?,
            attributes attributeDict: [String: String]
        ) {
            text = ""
            let namespace = namespaceURI.flatMap { $0.isEmpty ? nil : $0 }
            if path.isEmpty { documentNamespace = namespace }
            guard foreignDepth == 0, namespace == documentNamespace else {
                foreignDepth += 1
                path.append(Element.foreign)
                return
            }
            // No `lowercased()`: it would allocate a `String` for every tag of
            // names that are lower case already.
            path.append(elementName)

            switch elementName {
            case Element.track:
                currentTrackIndex += 1
                // A `<trk>` opening inside another is not valid GPX, but it is
                // well-formed XML. The outer track's run ends here, so that the
                // nested track's points do not land in it.
                hasOpenTrackSegment = false
            case Element.trackSegment: openTrackSegment()
            case Element.metadata: document.fileWords.hasMetadata = true
            case Element.route:
                currentRouteIndex += 1
                hasOpenRouteSegment = false
                openRouteSegment()
            case Element.trackPoint: pendingPoint = PendingPoint(
                kind: .track,
                element: elementName,
                value: point(from: attributeDict)
            )
            case Element.routePoint: pendingPoint = PendingPoint(
                kind: .route,
                element: elementName,
                value: point(from: attributeDict)
            )
            case Element.waypoint: pendingPoint = PendingPoint(
                kind: .waypoint,
                element: elementName,
                value: point(from: attributeDict)
            )
            // A waypoint's own `<link>`. The element is already on `path`, so
            // its parent is one further back.
            case Element.link:
                guard var point = pendingPoint, point.kind == .waypoint,
                      path.dropLast().last == point.element,
                      let href = attributeDict["href"], let url = URL(string: href),
                      let osm = TrailPlaceOSM(url: url) else { break }
                point.value.osm = osm
                pendingPoint = point
            default: break
            }
        }

        func parser(
            _ parser: XMLParser,
            foundCharacters string: String
        ) {
            text.append(string)
        }

        func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
            guard let string = String(bytes: CDATABlock, encoding: .utf8) else { return }
            text.append(string)
        }

        func parser(
            _ parser: XMLParser,
            didEndElement elementName: String,
            namespaceURI: String?,
            qualifiedName qName: String?
        ) {
            guard foreignDepth == 0 else {
                foreignDepth -= 1
                path.removeLast()
                text = ""
                return
            }
            let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            updatePendingPoint(element: elementName, value: value)
            apply(value: value, for: elementName)
            switch elementName {
            case Element.trackSegment, Element.track: hasOpenTrackSegment = false
            case Element.route: hasOpenRouteSegment = false
            default: break
            }
            path.removeLast()
            text = ""
            // Here and not in `finishPoint`, because this is where the parser
            // is in scope.
            if hasExceededPointLimit { parser.abortParsing() }
        }

        private func updatePendingPoint(
            element: String,
            value: String
        ) {
            guard var point = pendingPoint,
                  path.dropLast().last == point.element else { return }
            switch element {
            case Element.elevation: point.value.elevation = Double(value)
            case Element.time: point.value.time = date(from: value)
            // Only for a waypoint: see ``ParsedPoint/name``.
            case Element.name where point.kind == .waypoint: point.value.name = value
            case Element.symbol where point.kind == .waypoint: point.value.symbol = value
            case Element.description where point.kind == .waypoint: point.value.note = value
            default: return
            }
            pendingPoint = point
        }

        private func apply(value: String, for element: String) {
            switch element {
            case Element.trackPoint, Element.routePoint, Element.waypoint: finishPoint(element)
            case Element.name where isMetadataAuthorChild: document.fileWords.metadata.author = value
            // GPX 1.0's `<author>` is the name itself; 1.1's only holds elements.
            case Element.author where isRootChild: document.fileWords.root.author = value
            case _ where isRootChild: document.fileWords.root.read(value, for: element, times: times)
            case _ where isDirectChild(of: Element.metadata):
                document.fileWords.metadata.read(value, for: element, times: times)
            default: applyContainerWord(value, for: element)
            }
        }

        private func applyContainerWord(_ value: String, for element: String) {
            let field: WritableKeyPath<ContainerWords.Entry, String?>
            switch element {
            case Element.name: field = \.name
            case Element.description: field = \.description
            case Element.comment: field = \.comment
            default: return
            }
            if isTrackChild {
                document.trackWords.entries[currentTrackIndex, default: .init()][keyPath: field] = value
            } else if isRouteChild {
                document.routeWords.entries[currentRouteIndex, default: .init()][keyPath: field] = value
            }
        }

        /// The element being closed sits directly inside `parent`. Asked for
        /// every tag of the file, so it compares one name and builds no array.
        private func isDirectChild(of parent: String) -> Bool {
            path.dropLast().last == parent
        }

        /// Asks the root's name as well as the depth: a `<trk>` that is itself
        /// the root keeps its `<name>` as a track's.
        private var isRootChild: Bool {
            path.count == 2 && isDirectChild(of: Element.root)
        }

        private var isTrackChild: Bool {
            currentTrackIndex >= 0 && isDirectChild(of: Element.track)
        }

        private var isRouteChild: Bool {
            currentRouteIndex >= 0 && isDirectChild(of: Element.route)
        }

        private var isMetadataAuthorChild: Bool {
            isDirectChild(of: Element.author)
                && path.dropLast(2).last == Element.metadata
        }

        private func point(
            from attributes: [String: String]
        ) -> ParsedPoint {
            ParsedPoint(
                latitude: attributes["lat"].flatMap(Double.init),
                longitude: attributes["lon"].flatMap(Double.init)
            )
        }

        /// Starts a run even for the empty `<trkseg>` an exporter leaves
        /// behind: ``GPXImport/contents(of:limits:)`` drops those.
        private func openTrackSegment() {
            document.trackSegments.append(
                ParsedSegment(containerIndex: max(currentTrackIndex, 0))
            )
            hasOpenTrackSegment = true
        }

        private func openRouteSegment() {
            document.routeSegments.append(
                ParsedSegment(containerIndex: max(currentRouteIndex, 0))
            )
            hasOpenRouteSegment = true
        }

        private func finishPoint(_ element: String) {
            guard let point = pendingPoint, point.element == element else { return }
            switch point.kind {
            case .track:
                if !hasOpenTrackSegment { openTrackSegment() }
                document.trackSegments[document.trackSegments.count - 1].points.append(point.value)
            case .route:
                if !hasOpenRouteSegment { openRouteSegment() }
                document.routeSegments[document.routeSegments.count - 1].points.append(point.value)
            case .waypoint: document.waypoints.append(point.value)
            }
            pendingPoint = nil
            // Counted across all three flavours: memory does not care which
            // array a point landed in.
            parsedPointCount += 1
            if parsedPointCount > maximumPointCount { hasExceededPointLimit = true }
        }

        private func date(from value: String) -> Date? {
            times.date(from: value)
        }
    }
}
