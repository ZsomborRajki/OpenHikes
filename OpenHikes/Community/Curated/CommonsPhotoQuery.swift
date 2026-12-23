//
//  CommonsPhotoQuery.swift
//  OpenHikes
//
//  What this app asks Wikimedia Commons, and how it reads what comes back.
//
//  Two questions, in this order. `list=geosearch` gives a page id and the
//  camera's position for each geotagged file in a circle, nearest the center
//  first, which is enough to choose by place. `prop=imageinfo` then describes
//  the chosen ones only: asked of every candidate, it would fetch hundreds of
//  descriptions to show a dozen.
//
//  What Commons requires, measured against the live service in 2026:
//
//  - **An identifying User-Agent with a way to make contact**
//    (``TileCache/userAgent``), or a limit of ten requests a minute.
//  - **Only standard thumbnail widths.** 400 pixels answered HTTP 400; 500,
//    960, 1280 and 1920 answered 200. The URL is the one the API hands back,
//    never one assembled here.
//  - **Patience.** The geosearch answered `cirrussearch-too-busy-error` to 11
//    of 115 requests made one a second.
//
//  What is kept is a JPEG at least ``minimumWidth`` wide, with no use
//  restrictions, under a license this app can honor with a credit and a link
//  (``CommonsLicense``). That leaves out survey tiles, maps, scans and pictures
//  flagged for consent.
//

import CoreLocation
import Foundation
import OpenHikesData

nonisolated enum CommonsPhotoQuery {
    /// The MediaWiki Action API on Commons.
    static let endpoint = URL(string: "https://commons.wikimedia.org/w/api.php")!

    /// The thumbnail width asked for, in pixels: one of the standard steps. A
    /// dozen photographs at 960 are about two and a half megabytes, at 220 KB
    /// each against 390 KB at 1280.
    static let thumbnailWidth = 960

    /// The narrowest original kept. A smaller one is an icon, a crop or a scan.
    static let minimumWidth = 640

    /// How many page ids one `imageinfo` request may name: the API's limit for
    /// a client without a bot flag.
    static let imageInfoBatch = 50

    /// How many files one geosearch returns at most, by the same limit.
    static let geosearchLimit = 500

    /// How long the client waits for an answer, in seconds. Commons answers in
    /// well under one.
    static let timeoutInterval: TimeInterval = 15

    static let photographType = "image/jpeg"

    /// The hosts a photograph is downloaded from: a thumbnail from
    /// `thumb.wikimedia.org`, and an original narrower than ``thumbnailWidth``
    /// from `upload.wikimedia.org`. Checked, because the privacy policy names
    /// these two as the only ones.
    static let imageHosts: Set<String> = ["thumb.wikimedia.org", "upload.wikimedia.org"]

    /// The `File:` namespace, where every image on Commons lives.
    private static let fileNamespace = 6
    private static let successRange = 200..<300
    private static let rateLimitedCode = 429

    /// The error codes that mean *ask again shortly* rather than *no*.
    private static let busyCodes: Set<String> = [
        "cirrussearch-too-busy-error",
        "maxlag",
        "ratelimited",
    ]

    // MARK: - The requests

    /// Every geotagged file whose camera stood inside `area`.
    /// `gsprimary=primary`, because the primary coordinate is where the camera
    /// was and the secondary one where the subject is.
    static func geosearch(around area: CommunitySearchArea) -> URLRequest {
        get([
            URLQueryItem(name: "list", value: "geosearch"),
            URLQueryItem(name: "gscoord", value: "\(area.latitude)|\(area.longitude)"),
            URLQueryItem(name: "gsradius", value: String(Int(area.radiusMeters.rounded(.up)))),
            URLQueryItem(name: "gsnamespace", value: String(fileNamespace)),
            URLQueryItem(name: "gsprimary", value: "primary"),
            URLQueryItem(name: "gslimit", value: String(geosearchLimit)),
        ])
    }

    /// The thumbnail, type, size, date and license of up to
    /// ``imageInfoBatch`` files.
    static func imageInfo(of pageIDs: [Int]) -> URLRequest {
        let ids = pageIDs.prefix(imageInfoBatch).map(String.init).joined(separator: "|")
        return get([URLQueryItem(name: "pageids", value: ids)] + imageInfoFields)
    }

    /// The same details of the one file named `title`, without the namespace,
    /// as a Wikidata item names its image (``WikidataPlaceSource``).
    static func imageInfo(ofFileTitled title: String) -> URLRequest {
        imageInfo(ofFilesTitled: [title])
    }

    /// The same details of up to ``imageInfoBatch`` files named in `titles`,
    /// for ``CommonsPhotoRefetch``. Read by ``files(named:from:timeZone:)``.
    ///
    /// No `redirects`: `imageinfo` follows a renamed file by itself, answering
    /// under the name it was asked by.
    static func imageInfo(ofFilesTitled titles: [String]) -> URLRequest {
        let named = titles.prefix(imageInfoBatch).map { "\(fileNamespacePrefix)\($0)" }
        return get([URLQueryItem(name: "titles", value: named.joined(separator: "|"))] + imageInfoFields)
    }

    /// The longest address a question by name may grow to. Wikimedia refuses a
    /// longer one with `414 URI Too Long`, for all of its names: fifty were
    /// answered at 8,163 characters and refused at 11,763. Percent-encoded
    /// Cyrillic or Chinese names pass the limit long before ``imageInfoBatch``
    /// is reached.
    static let maximumRequestLength = 8000

    /// How many of `titles`, from the first, fit one
    /// ``imageInfo(ofFilesTitled:)``. Always at least one: Commons caps a name
    /// at 255 bytes.
    static func imageInfoCount(fitting titles: [String]) -> Int {
        var count = min(titles.count, imageInfoBatch)
        while count > 1, requestLength(imageInfo(ofFilesTitled: Array(titles.prefix(count)))) > maximumRequestLength {
            count -= 1
        }
        return count
    }

    private static func requestLength(_ request: URLRequest) -> Int {
        request.url?.absoluteString.utf8.count ?? 0
    }

    /// The name of the file on the Commons page at `page`, without its
    /// namespace, or `nil` for an address that is not a file's page there. The
    /// page is all a saved copy keeps of where it came from
    /// (``HikePhotoLicense/sourceURL``). A file name cannot hold a `/`, so the
    /// rest of the path is the whole name.
    static func fileTitle(of page: URL) -> String? {
        guard page.scheme == "https", page.host() == endpoint.host() else { return nil }
        let path = page.path(percentEncoded: false)
        let prefix = articlePath + fileNamespacePrefix
        guard path.hasPrefix(prefix), path.count > prefix.count else { return nil }
        return String(path.dropFirst(prefix.count))
    }

    /// Every revision of the file named `title`, up to ``imageInfoBatch`` of
    /// them, each with its SHA-1 and its thumbnail, for a saved copy the file
    /// has moved past (``HikePhotoLicense/fileSHA1``). Read by
    /// ``thumbnail(ofRevision:from:)``.
    static func revisions(ofFileTitled title: String) -> URLRequest {
        get([
            URLQueryItem(name: "titles", value: "\(fileNamespacePrefix)\(title)"),
            URLQueryItem(name: "prop", value: "imageinfo"),
            URLQueryItem(name: "iiprop", value: "url|sha1"),
            URLQueryItem(name: "iiurlwidth", value: String(thumbnailWidth)),
            URLQueryItem(name: "iilimit", value: String(imageInfoBatch)),
        ])
    }

    private static let articlePath = "/wiki/"
    private static let fileNamespacePrefix = "File:"

    private static var imageInfoFields: [URLQueryItem] {
        [
            URLQueryItem(name: "prop", value: "imageinfo"),
            URLQueryItem(name: "iiprop", value: "url|mime|size|timestamp|sha1|extmetadata"),
            URLQueryItem(name: "iiurlwidth", value: String(thumbnailWidth)),
            URLQueryItem(
                name: "iiextmetadatafilter",
                value: Metadata.allCases.map(\.rawValue).joined(separator: "|")
            ),
        ]
    }

    static func download(_ url: URL) -> URLRequest {
        identified(URLRequest(url: url))
    }

    private static func get(_ items: [URLQueryItem]) -> URLRequest {
        var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false)
        components?.queryItems = [
            URLQueryItem(name: "action", value: "query"),
            URLQueryItem(name: "format", value: "json"),
            // Arrays rather than objects keyed by page id, and plain booleans.
            URLQueryItem(name: "formatversion", value: "2"),
        ] + items
        // `URLComponents` leaves a `+` as it is, and MediaWiki reads one in a
        // query as a space. A file's name can hold one.
        let query = components?.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        components?.percentEncodedQuery = query
        // Cannot fail, because the endpoint is a literal and `URLComponents`
        // encodes every value.
        var request = URLRequest(url: components?.url ?? endpoint)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return identified(request)
    }

    private static func identified(_ request: URLRequest) -> URLRequest {
        var request = request
        request.timeoutInterval = timeoutInterval
        request.setValue(TileCache.userAgent, forHTTPHeaderField: "User-Agent")
        return request
    }

    // MARK: - The answers

    /// The body of a successful response, or the failure its status was.
    static func body(of data: Data, statusCode: Int) throws -> Data {
        if statusCode == rateLimitedCode { throw CommonsPhotoFailure.busy }
        guard successRange.contains(statusCode) else {
            throw CommonsPhotoFailure.server(statusCode: statusCode)
        }
        return data
    }

    /// The geotagged files a geosearch found, nearest the center first.
    static func candidates(from data: Data) throws -> [CommonsPhotoCandidate] {
        let answer = try JSONDecoder().decode(GeoSearchAnswer.self, from: data)
        if let error = answer.error { throw failure(for: error) }
        return (answer.query?.geosearch ?? []).compactMap { hit in
            let candidate = CommonsPhotoCandidate(pageID: hit.pageid, latitude: hit.lat, longitude: hit.lon)
            return CLLocationCoordinate2DIsValid(candidate.coordinate) ? candidate : nil
        }
    }

    /// The files an `imageinfo` answer describes that this app may show.
    ///
    /// - Parameter timeZone: The zone a capture time with none of its own is
    ///   read in, as a camera's EXIF time is.
    static func files(from data: Data, timeZone: TimeZone = .current) throws -> [CommonsFile] {
        try imageInfo(from: data, timeZone: timeZone).files
    }

    /// The files an `imageinfo` answer describes that this app may show, and
    /// every page it answered about: see ``CommonsImageInfo``.
    static func imageInfo(from data: Data, timeZone: TimeZone = .current) throws -> CommonsImageInfo {
        let answer = try JSONDecoder().decode(ImageInfoAnswer.self, from: data)
        if let error = answer.error { throw failure(for: error) }
        let pages = answer.query?.pages ?? []
        return CommonsImageInfo(
            files: pages.compactMap { page in
                guard let pageID = page.pageid, let info = page.imageinfo.first else { return nil }
                return file(pageID: pageID, info: info, timeZone: timeZone)
            },
            // A thumbnail Commons failed to make this once is not an answer
            // about the file.
            answered: Set(pages.compactMap { page in
                page.missing || page.imageinfo.first.map({ $0.thumberror == nil }) == true ? page.pageid : nil
            })
        )
    }

    /// What an answer to ``imageInfo(ofFilesTitled:)`` says about each of
    /// `titles`, keyed by the name as it was asked. A name the answer says
    /// nothing about is left out, because that is not a *no*.
    ///
    /// Commons spells a name back the way it files it, with spaces for
    /// underscores and a capital first letter, and lists which name became
    /// which under `normalized`.
    static func files(
        named titles: [String],
        from data: Data,
        timeZone: TimeZone = .current
    ) throws -> [String: CommonsAnswer<CommonsFile>] {
        let answer = try JSONDecoder().decode(ImageInfoAnswer.self, from: data)
        if let error = answer.error { throw failure(for: error) }
        let renamed = Dictionary((answer.query?.normalized ?? []).map { ($0.from, $0.to) }) { first, _ in first }
        let pages = Dictionary(
            (answer.query?.pages ?? []).compactMap { page in page.title.map { ($0, page) } }
        ) { first, _ in first }
        var answers: [String: CommonsAnswer<CommonsFile>] = [:]
        for title in titles {
            let asked = fileNamespacePrefix + title
            guard let page = pages[renamed[asked] ?? asked] else { continue }
            if let pageID = page.pageid, let info = page.imageinfo.first {
                // A failure of the moment, not a *no*.
                guard info.thumberror == nil else { continue }
                answers[title] = file(pageID: pageID, info: info, timeZone: timeZone)
                    .map(CommonsAnswer.found) ?? .refused
            } else if page.missing || page.invalid {
                answers[title] = .refused
            }
        }
        return answers
    }

    /// The thumbnail of the revision whose SHA-1 is `sha1`, in an answer to
    /// ``revisions(ofFileTitled:)``. Refused when the file or that revision is
    /// gone, or further back than the answer reaches.
    static func thumbnail(ofRevision sha1: String, from data: Data) throws -> CommonsAnswer<URL> {
        let answer = try JSONDecoder().decode(ImageInfoAnswer.self, from: data)
        if let error = answer.error { throw failure(for: error) }
        guard let page = answer.query?.pages.first else { return .unanswered }
        if page.missing || page.invalid { return .refused }
        guard !page.imageinfo.isEmpty else { return .unanswered }
        guard let revision = page.imageinfo.first(where: { $0.sha1 == sha1 }) else { return .refused }
        guard revision.thumberror == nil else { return .unanswered }
        return shownThumbnail(revision.thumburl).map(CommonsAnswer.found) ?? .refused
    }

    /// A thumbnail address the API handed back, if it is HTTPS on one of
    /// ``imageHosts``.
    private static func shownThumbnail(_ address: String?) -> URL? {
        guard let url = address.flatMap(URL.init(string:)),
              url.scheme == "https",
              url.host().map(imageHosts.contains) == true
        else { return nil }
        return url
    }

    private static func failure(for error: APIError) -> CommonsPhotoFailure {
        busyCodes.contains(error.code) ? .busy : .refused(code: error.code)
    }

    private static func file(pageID: Int, info: ImageInfo, timeZone: TimeZone) -> CommonsFile? {
        let field = { (name: Metadata) in info.extmetadata[name.rawValue]?.text }
        guard info.mime == photographType,
              (info.width ?? 0) >= minimumWidth,
              field(.restrictions)?.isEmpty ?? true,
              let thumbnail = shownThumbnail(info.thumburl),
              let source = info.descriptionurl.flatMap(URL.init(string:)),
              let licenseName = field(.licenseName).flatMap(CommonsLicense.accepted),
              let capturedAt = CommonsDate.capturedAt(
                  field(.dateTimeOriginal),
                  uploaded: info.timestamp,
                  timeZone: timeZone
              )
        else { return nil }
        return CommonsFile(
            pageID: pageID,
            thumbnailURL: thumbnail,
            credit: CommonsPhotoCredit(
                author: CommonsText.author(field(.artist)),
                license: HikePhotoLicense(
                    name: licenseName,
                    url: field(.licenseURL).flatMap(CommonsText.link),
                    sourceURL: source,
                    fileSHA1: info.sha1
                )
            ),
            capturedAt: capturedAt
        )
    }

    /// The `extmetadata` fields read, which is also the filter the request
    /// sends.
    enum Metadata: String, CaseIterable {
        case artist = "Artist"
        case dateTimeOriginal = "DateTimeOriginal"
        case licenseName = "LicenseShortName"
        case licenseURL = "LicenseUrl"
        case restrictions = "Restrictions"
    }
}

/// What an `imageinfo` answer said: the files this app may show, and which
/// pages it said anything about.
///
/// Two sets, because a page that fails a check is answered *no*, and one the
/// answer is silent about was not answered: Commons' own limits cut an answer
/// short. Written down as *no*, it would hide a photograph for thirty days. A
/// page Commons calls missing is answered.
nonisolated struct CommonsImageInfo: Equatable, Sendable {
    var files: [CommonsFile]
    var answered: Set<Int>
}

/// What asking Commons for one thing came to. A refusal is remembered for the
/// launch, and an unanswered question is asked again.
nonisolated enum CommonsAnswer<Value: Equatable & Sendable>: Equatable, Sendable {
    case found(Value)
    /// Commons answered, and has none this app may show, or none that is still
    /// the picture a copy's credit describes.
    case refused
    /// No connection, Low Data Mode, a busy or failed answer, a download cut
    /// short.
    case unanswered

    /// What `next` comes to for the value found, or this answer when none was.
    func then<Next>(_ next: (Value) async -> CommonsAnswer<Next>) async -> CommonsAnswer<Next> {
        switch self {
        case .found(let value): await next(value)
        case .refused: .refused
        case .unanswered: .unanswered
        }
    }
}

/// A geotagged file, before anything is known about it but where its camera
/// stood.
nonisolated struct CommonsPhotoCandidate: CommonsPaged, Equatable, Sendable {
    var pageID: Int
    var latitude: Double
    var longitude: Double

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

/// One file this app may show: its thumbnail, its credit and when it was taken.
/// `Codable` for ``CommonsPhotoStore``, which writes it down.
nonisolated struct CommonsFile: Codable, Equatable, Sendable {
    var pageID: Int
    var thumbnailURL: URL
    var credit: CommonsPhotoCredit
    var capturedAt: Date
}

/// Why asking Commons produced nothing usable. Never shown to a hiker: a strip
/// is drawn without its Commons photographs.
nonisolated enum CommonsPhotoFailure: LogOnlyError, Equatable {
    /// Too busy, rate-limited or lagging: worth one more try, a moment later.
    case busy
    /// The API answered with an error of its own that is not about load.
    case refused(code: String)
    case server(statusCode: Int)
}

// MARK: - The wire format

nonisolated private struct APIError: Decodable {
    let code: String
}

nonisolated private struct GeoSearchAnswer: Decodable {
    struct Query: Decodable {
        let geosearch: [Hit]
    }

    struct Hit: Decodable {
        let pageid: Int
        let lat: Double
        let lon: Double
    }

    let query: Query?
    let error: APIError?
}

nonisolated private struct ImageInfoAnswer: Decodable {
    struct Query: Decodable {
        let pages: [Page]
        /// Which name asked became which name answered.
        let normalized: [Normalization]

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            pages = try container.decodeIfPresent([Page].self, forKey: .pages) ?? []
            normalized = try container.decodeIfPresent([Normalization].self, forKey: .normalized) ?? []
        }

        enum CodingKeys: String, CodingKey {
            case pages = "pages"
            case normalized = "normalized"
        }
    }

    struct Normalization: Decodable {
        let from: String
        let to: String
    }

    /// One page of the answer. One that does not exist has no `imageinfo` and
    /// is marked `missing`, which tells it from a page an answer cut short said
    /// nothing about. A name that cannot be a page is marked `invalid`, and has
    /// no id.
    struct Page: Decodable {
        let pageid: Int?
        let title: String?
        let imageinfo: [ImageInfo]
        let missing: Bool
        let invalid: Bool

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            imageinfo = try container.decodeIfPresent([ImageInfo].self, forKey: .imageinfo) ?? []
            pageid = try container.decodeIfPresent(Int.self, forKey: .pageid)
            title = try container.decodeIfPresent(String.self, forKey: .title)
            missing = try container.decodeIfPresent(Bool.self, forKey: .missing) ?? false
            invalid = try container.decodeIfPresent(Bool.self, forKey: .invalid) ?? false
        }

        enum CodingKeys: String, CodingKey {
            case imageinfo = "imageinfo"
            case pageid = "pageid"
            case title = "title"
            case missing = "missing"
            case invalid = "invalid"
        }
    }

    let query: Query?
    let error: APIError?
}

nonisolated private struct ImageInfo: Decodable {
    let descriptionurl: String?
    /// Read leniently: MediaWiki encodes an empty object as `[]`, which would
    /// otherwise cost the whole answer.
    let extmetadata: [String: Metadatum]
    let mime: String?
    /// What a saved copy is pinned to: see ``HikePhotoLicense/fileSHA1``.
    let sha1: String?
    /// Why Commons made no thumbnail this time, in place of `thumburl`.
    let thumberror: String?
    let thumburl: String?
    let timestamp: String?
    let width: Int?

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        descriptionurl = try container.decodeIfPresent(String.self, forKey: .descriptionurl)
        extmetadata = (try? container.decodeIfPresent([String: Metadatum].self, forKey: .extmetadata)) ?? [:]
        mime = try container.decodeIfPresent(String.self, forKey: .mime)
        sha1 = try container.decodeIfPresent(String.self, forKey: .sha1)
        thumberror = try? container.decodeIfPresent(String.self, forKey: .thumberror)
        thumburl = try container.decodeIfPresent(String.self, forKey: .thumburl)
        timestamp = try container.decodeIfPresent(String.self, forKey: .timestamp)
        width = try container.decodeIfPresent(Int.self, forKey: .width)
    }

    enum CodingKeys: String, CodingKey {
        case descriptionurl = "descriptionurl"
        case extmetadata = "extmetadata"
        case mime = "mime"
        case sha1 = "sha1"
        case thumberror = "thumberror"
        case thumburl = "thumburl"
        case timestamp = "timestamp"
        case width = "width"
    }
}

/// One `extmetadata` field. A value that is not a string costs that field and
/// not the whole answer.
nonisolated private struct Metadatum: Decodable {
    let text: String?

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        text = try? container.decode(String.self, forKey: .value)
    }

    enum CodingKeys: String, CodingKey {
        case value = "value"
    }
}
