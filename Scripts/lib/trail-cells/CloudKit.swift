//
//  CloudKit.swift
//  trail-cells
//
//  The public database, over CloudKit Web Services, with a server-to-server
//  key.
//
//  The app reaches CloudKit through the framework, as whoever is signed in to
//  the phone. A script has nobody signed in, so it signs each request itself:
//  the key is an ECDSA P-256 pair whose public half is entered in the CloudKit
//  Console, under the container's *Tokens & Keys*, and whose private half
//  stays on this machine. Apple's reference says a request
//  made with one accesses the public database "as the developer who created
//  the key", which is what lets it write record types only the `reviewer`
//  role may write — see `CommunitySchema`. `whoami` prints the account a key
//  acts as, for checking that against the role's members.
//
//  What is signed is the date, the SHA-256 of the body and the path, joined
//  with colons. The signature and the date travel as headers.
//

import CryptoKit
import Foundation

struct CloudKitError: Error, CustomStringConvertible {
    var description: String
}

/// The private half of a server-to-server key, and the id the Console gave
/// its public half.
struct ServerKey: Sendable {
    let id: String
    private let key: P256.Signing.PrivateKey

    init(id: String, pemFile: String) throws {
        self.id = id
        do {
            key = try P256.Signing.PrivateKey(
                pemRepresentation: String(contentsOfFile: pemFile, encoding: .utf8)
            )
        } catch {
            throw CloudKitError(description: "\(pemFile) is not a P-256 private key in PEM form: \(error)")
        }
    }

    /// The three headers that make a request this key's.
    func headers(forBody body: Data, subpath: String, at date: Date) throws -> [String: String] {
        let stamp = ISO8601DateFormatter().string(from: date)
        let bodyHash = Data(SHA256.hash(data: body)).base64EncodedString()
        let message = "\(stamp):\(bodyHash):\(subpath)"
        let signature = try key.signature(for: Data(message.utf8)).derRepresentation.base64EncodedString()
        return [
            "X-Apple-CloudKit-Request-KeyID": id,
            "X-Apple-CloudKit-Request-ISO8601Date": stamp,
            "X-Apple-CloudKit-Request-SignatureV1": signature,
        ]
    }
}

/// One container's public database in one environment.
struct PublicDatabase: Sendable {
    static let defaultEndpoint = "https://api.apple-cloudkit.com"
    /// The most operations or names one request may carry.
    static let batchLimit = 200
    private static let attempts = 4

    var endpoint: String
    var container: String
    var environment: String
    var key: ServerKey

    func subpath(_ operation: String) -> String {
        "/database/1/\(container)/\(environment)/public/\(operation)"
    }
}

// MARK: - Command line

extension PublicDatabase {
    static func whoAmI(_ options: inout Options) async throws {
        let database = try Target(&options).database(&options)
        try options.finish()
        print(try await database.caller())
    }

    /// The headers a request would carry, for checking a key against the
    /// Console without sending anything — and for the script tests, which
    /// verify the signature with openssl.
    static func sign(_ options: inout Options) throws {
        let key = try ServerKey(id: try options.required("--key-id"), pemFile: try options.required("--key-file"))
        let subpath = try options.required("--subpath")
        let bodyFile = try options.value("--body-file")
        let stamp = try options.required("--date")
        try options.finish()
        guard let date = ISO8601DateFormatter().date(from: stamp) else {
            throw UsageError(description: "--date '\(stamp)' is not an ISO 8601 date.")
        }
        let body = try bodyFile.map { try Data(contentsOf: URL(fileURLWithPath: $0)) } ?? Data()
        for (name, value) in try key.headers(forBody: body, subpath: subpath, at: date).sorted(by: { $0.key < $1.key }) {
            print("\(name): \(value)")
        }
    }

    /// Which database a command is about.
    struct Target {
        var container: String
        var environment: String
        var endpoint: String

        init(_ options: inout Options) throws {
            environment = try options.required("--environment")
            guard ["development", "production"].contains(environment) else {
                throw UsageError(description: "--environment is development or production, not '\(environment)'.")
            }
            container = try options.required("--container")
            endpoint = try options.value("--endpoint") ?? PublicDatabase.defaultEndpoint
        }

        func database(_ options: inout Options) throws -> PublicDatabase {
            PublicDatabase(
                endpoint: endpoint,
                container: container,
                environment: environment,
                key: try ServerKey(id: try options.required("--key-id"), pemFile: try options.required("--key-file"))
            )
        }
    }
}

// MARK: - The operations

extension PublicDatabase {
    /// What the database holds under each of `names`: its fields, or that it
    /// holds nothing.
    func lookup(_ names: [String], desiredKeys: [String]) async throws -> [String: RecordAnswer] {
        var answers: [String: RecordAnswer] = [:]
        for batch in names.chunked(into: Self.batchLimit) {
            let response: RecordsResponse = try await post(
                "records/lookup",
                LookupRequest(records: batch.map(LookupRequest.Name.init), desiredKeys: desiredKeys)
            )
            for record in response.records {
                guard let name = record.recordName else { continue }
                answers[name] = RecordAnswer(record)
            }
        }
        return answers
    }

    /// Applies `operations`, and answers the ones the server refused.
    func modify(_ operations: [Operation]) async throws -> [String: String] {
        var refused: [String: String] = [:]
        for batch in operations.chunked(into: Self.batchLimit) {
            let response: RecordsResponse = try await post("records/modify", ModifyRequest(operations: batch))
            for record in response.records {
                guard let code = record.serverErrorCode else { continue }
                refused[record.recordName ?? "?"] = "\(code): \(record.reason ?? "no reason given")"
            }
        }
        return refused
    }

    /// The account this key acts as.
    func caller() async throws -> String {
        let response: CallerResponse = try await send(
            try signed(operation: "users/caller", body: nil),
            describing: "users/caller"
        )
        return response.userRecordName
    }

    /// The bytes behind an asset field's download URL.
    func download(_ asset: AssetValue) async throws -> Data {
        guard let text = asset.downloadURL,
              // The URL carries a `${f}` where a file name may go.
              let url = URL(string: text.replacingOccurrences(of: "${f}", with: "asset"))
        else { throw CloudKitError(description: "an asset came back without a download URL.") }
        let (data, response) = try await URLSession.shared.data(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw CloudKitError(description: "downloading an asset answered \(response).")
        }
        return data
    }
}

// MARK: - Sending

private extension PublicDatabase {
    func post<Response: Decodable>(_ operation: String, _ body: some Encodable) async throws -> Response {
        try await send(try signed(operation: operation, body: JSONEncoder().encode(body)), describing: operation)
    }

    func signed(operation: String, body: Data?) throws -> URLRequest {
        let subpath = subpath(operation)
        guard let url = URL(string: endpoint + subpath) else {
            throw CloudKitError(description: "\(endpoint + subpath) is not a URL.")
        }
        var request = URLRequest(url: url)
        request.httpMethod = body == nil ? "GET" : "POST"
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        for (name, value) in try key.headers(forBody: body ?? Data(), subpath: subpath, at: Date()) {
            request.setValue(value, forHTTPHeaderField: name)
        }
        return request
    }

    /// Sends `request`, again after a pause when the answer is one that asks
    /// for that, and decodes what comes back.
    func send<Response: Decodable>(_ request: URLRequest, describing what: String) async throws -> Response {
        var pause: TimeInterval = 1
        for attempt in 1...Self.attempts {
            do {
                let (data, response) = try await URLSession.shared.data(for: request)
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                if (200..<300).contains(status) {
                    return try JSONDecoder().decode(Response.self, from: data)
                }
                let failure = try? JSONDecoder().decode(ServiceFailure.self, from: data)
                guard attempt < Self.attempts, failure?.retryAfter != nil || status >= 500 else {
                    throw CloudKitError(description: Self.explain(failure, status: status, body: data, what: what))
                }
                pause = max(pause, failure?.retryAfter ?? 0)
            } catch let error as URLError where attempt < Self.attempts {
                TrailCellsTool.printError("\(what): \(error.localizedDescription); trying again.")
            }
            try await Task.sleep(for: .seconds(pause))
            pause *= 2
        }
        throw CloudKitError(description: "\(what) did not answer.")
    }

    static func explain(_ failure: ServiceFailure?, status: Int, body: Data, what: String) -> String {
        let code = failure?.serverErrorCode ?? "HTTP \(status)"
        let reason = failure?.reason ?? String(decoding: body.prefix(300), as: UTF8.self)
        let hint = switch code {
        case "AUTHENTICATION_FAILED":
            " Check that the key id is one of this container's server-to-server keys in this "
                + "environment, and that the PEM file is the private half of the public key entered there."
        case "ACCESS_DENIED":
            " The account the key acts as may not write this record type. Run `whoami` and check that "
                + "account is in the role the type's WRITE and CREATE are granted to, in this environment."
        default:
            ""
        }
        return "\(what) failed — \(code): \(reason)\(hint)"
    }
}

// MARK: - The wire

/// What a lookup says about one name.
enum RecordAnswer {
    case found([String: FieldValue])
    case missing
    case failed(String)

    init(_ record: RecordResult) {
        switch record.serverErrorCode {
        case nil:
            self = .found(record.fields ?? [:])
        case "NOT_FOUND":
            self = .missing
        case let code?:
            self = .failed("\(code): \(record.reason ?? "no reason given")")
        }
    }
}

struct RecordsResponse: Decodable {
    var records: [RecordResult]
}

struct RecordResult: Decodable {
    var recordName: String?
    var serverErrorCode: String?
    var reason: String?
    var fields: [String: FieldValue]?
}

/// A field as a lookup answers it: one of the three shapes this tool reads.
enum FieldValue: Decodable {
    case text(String)
    case number(Double)
    case asset(AssetValue)
    case other

    private enum CodingKeys: String, CodingKey {
        case value
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let text = try? container.decode(String.self, forKey: .value) {
            self = .text(text)
        } else if let number = try? container.decode(Double.self, forKey: .value) {
            self = .number(number)
        } else if let asset = try? container.decode(AssetValue.self, forKey: .value) {
            self = .asset(asset)
        } else {
            self = .other
        }
    }
}

struct AssetValue: Decodable {
    var downloadURL: String?
}

struct ServiceFailure: Decodable {
    var serverErrorCode: String?
    var reason: String?
    var retryAfter: Double?
}

struct CallerResponse: Decodable {
    var userRecordName: String
}

struct LookupRequest: Encodable {
    struct Name: Encodable {
        var recordName: String
    }

    var records: [Name]
    var desiredKeys: [String]
}

struct ModifyRequest: Encodable {
    var operations: [Operation]
}

struct Operation: Encodable, Sendable {
    /// Pruning updates the manifest before it deletes any records.
    var operationType: String
    var record: Record

    struct Record: Encodable, Sendable {
        var recordType: String?
        var recordName: String
        var fields: [String: Field]?
    }

    struct Field: Encodable, Sendable {
        var value: Int64
        let type = "INT64"
    }
}

extension Array {
    func chunked(into size: Int) -> [[Element]] {
        stride(from: 0, to: count, by: size).map { Array(self[$0..<Swift.min($0 + size, count)]) }
    }
}
