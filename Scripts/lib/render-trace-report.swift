#!/usr/bin/env swift
//
//  render-trace-report.swift
//  Scripts/lib
//
//  Turns a recording made by `Scripts/render-trace.sh` into a report of which
//  of the app's SwiftUI bodies ran, how often, during which step of which UI
//  test, and what — where SwiftUI can name it — made each one run.
//
//  What it reads is SwiftUI's own events, as the recording holds them: a
//  tracepoint at the start and the end of every body, naming the view type and
//  its module, and a signpost for every dynamic property (`@State`,
//  `@Environment`, `@Binding`, `@AppStorage`, …) that joined a view, changed
//  or left. Neither needs anything compiled into the app, which is the point:
//  the harness this replaces needed a signpost in every body it measured, and
//  a body nobody had instrumented was a body nobody measured. Instruments had
//  an instrument that made bodies and updates of them until Xcode 27.3; now
//  `recordedBodies` and `recordedUpdates` do.
//
//  The steps come from the result bundle. Every XCUITest action — a launch, a
//  tap, a wait — is an activity with a wall-clock start, and the trace carries
//  the wall-clock instant it started recording, so a body evaluation is
//  attributed to the last step that had begun before it. That is what turns a
//  count into a question: "Tap Done" evaluating the map screen's root is a
//  finding, the same count during the launch is not.
//
//  Each body is given the dynamic properties of its view type that were
//  updated since that type's previous body, in the same launch. Two
//  refinements make that worth reading. A property's first value is reported
//  as an update "from <initialState>", which is the view being built rather
//  than changed, so it is dropped. And an update whose old and new values
//  print identically is marked *prints unchanged*, which is one of two things:
//  a value SwiftUI cannot compare, so that any new one is a change whatever it
//  holds — a `Binding` rebuilt around the same answer, a fresh `DismissAction`
//  — or a refresh the instrument records that changed nothing.
//  `Self._logChanges()` tells the two apart, and the first is the cheapest
//  evaluation to remove.
//
//  A body with no update at all is *unexplained*. SwiftUI re-evaluates a body
//  for three reasons — a dynamic property changed, an `@Observable` it read
//  changed, or its parent handed it a new value — and only the first is in
//  the trace. So unexplained is not a verdict; it is where to put
//  `Self._logChanges()` next.
//
//  `Scripts/render-trace.sh` compiles this with optimisation and runs the
//  binary; it says why. Run as a script, it gives the same report, slower:
//    swift Scripts/lib/render-trace-report.swift \
//      --trace <recording.trace> --result-bundle <run.xcresult> \
//      --output <directory> [--baseline <earlier bodies.tsv>] [--module <prefix>]
//      [--processes <file of the app's process ids>] [--cpu <cpu.txt>]
//

import Foundation

// MARK: - Command line

/// What the app's own modules are named with, as opposed to SwiftUI's and
/// UIKit's: a Debug build puts them in `OpenHikes.debug.dylib`. The widget's
/// begin `OpenWidget`, and are not the app's.
let appModulePrefix = "OpenHikes"

struct Options {
    var trace = ""
    var resultBundle = ""
    var output = ""
    var baseline: String?
    /// The modules whose views are reported. Which launches and which tests
    /// the recording covers is read from the app's whatever this is.
    var modulePrefix = appModulePrefix
    /// The app's process ids on the recorded simulator, one a line. Without
    /// it every process is counted — see ``appProcesses(listedIn:)``.
    var processes: String?
    /// How busy the machine's CPU was while it recorded, or `nil` for a
    /// recording made before the script wrote it down — see ``MachineLoad``.
    var cpu: String?
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("error: \(message)\n".utf8))
    exit(1)
}

func parseOptions() -> Options {
    var options = Options()
    var arguments = CommandLine.arguments.dropFirst()
    func value(for flag: String) -> String {
        guard let next = arguments.popFirst(), !next.hasPrefix("--") else {
            fail("\(flag) needs a value")
        }
        return next
    }
    while let argument = arguments.popFirst() {
        switch argument {
        case "--trace": options.trace = value(for: argument)
        case "--result-bundle": options.resultBundle = value(for: argument)
        case "--output": options.output = value(for: argument)
        case "--baseline": options.baseline = value(for: argument)
        case "--module": options.modulePrefix = value(for: argument)
        case "--processes": options.processes = value(for: argument)
        case "--cpu": options.cpu = value(for: argument)
        default: fail("unknown argument \(argument)")
        }
    }
    if options.trace.isEmpty { fail("--trace is required") }
    if options.resultBundle.isEmpty { fail("--result-bundle is required") }
    if options.output.isEmpty { fail("--output is required") }
    return options
}

// MARK: - Running the two tools

/// Through `env` rather than at `/usr/bin/xcrun`, so the `xcrun` that runs is
/// the first on `PATH` — which is how Scripts/run-script-tests.sh hands this
/// fixture tables instead of a recording.
///
/// Returns what the tool printed. A table goes through ``Export`` instead.
func xcrun(_ arguments: [String]) -> Data {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    process.arguments = ["xcrun"] + arguments
    let output = Pipe()
    let errors = Pipe()
    process.standardOutput = output
    process.standardError = errors
    do {
        try process.run()
    } catch {
        fail("could not run xcrun \(arguments.joined(separator: " ")): \(error)")
    }
    // Read before waiting: an answer larger than the pipe's buffer would
    // otherwise block the child on a write nobody is reading.
    let data = output.fileHandleForReading.readDataToEndOfFile()
    let message = errors.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else {
        let detail = String(decoding: message, as: UTF8.self)
        fail("xcrun \(arguments.prefix(3).joined(separator: " ")) failed: \(detail)")
    }
    return data
}

// MARK: - xctrace's table format

/// One cell of an exported row: what Instruments displays, and the raw value
/// underneath it (nanoseconds, for a time or a duration).
struct Cell {
    var display: String
    var raw: String
}

/// Reads `xctrace export --xpath` output into rows keyed by column mnemonic.
///
/// The format deduplicates: the first time a value appears it carries an `id`,
/// and every later appearance is an empty element whose `ref` names it. Ids
/// are global across the table and can be defined *inside* another cell — each
/// word of a narrative is an element of its own — so every id'd element is
/// remembered, not only a row's direct children.
final class TableReader: NSObject, XMLParserDelegate {
    private(set) var columns: [String] = []
    private(set) var rows: [[String: Cell]] = []

    /// An id'd element that has started and not yet ended.
    private struct OpenElement {
        let id: String
        let name: String
        let display: String
        let depth: Int
        let topLevel: Bool
        var text = ""
    }

    private var values: [String: Cell] = [:]
    private var inSchema = false
    private var inMnemonic = false
    private var mnemonic = ""
    private var rowDepth: Int?
    private var depth = 0
    private var row: [Cell] = []
    /// Innermost last. An element with a `ref`, or a sentinel, defines
    /// nothing and is never here.
    private var open: [OpenElement] = []
    /// Which kinds of element are worth remembering for a later `ref`. `nil`
    /// remembers every one; a table as large as `kdebug`, whose times are
    /// almost all unique, names the few it is read for.
    private let remembered: Set<String>?
    /// Handed each row instead of keeping it, for a table too large to hold.
    private let onRow: (([String: Cell]) -> Void)?

    private init(remembered: Set<String>?, onRow: (([String: Cell]) -> Void)?) {
        self.remembered = remembered
        self.onRow = onRow
    }

    /// Reads `stream` to its end, or to the first thing in it that is not
    /// the XML expected, which `failure` then describes.
    static func read(
        _ stream: InputStream,
        remembering remembered: Set<String>? = nil,
        onRow: (([String: Cell]) -> Void)? = nil
    ) -> (reader: TableReader, failure: String?) {
        let reader = TableReader(remembered: remembered, onRow: onRow)
        let parser = XMLParser(stream: stream)
        parser.delegate = reader
        guard parser.parse() else {
            return (reader, parser.parserError.map { "\($0)" } ?? "unknown error")
        }
        return (reader, nil)
    }

    func parser(
        _ parser: XMLParser,
        didStartElement name: String,
        namespaceURI: String?,
        qualifiedName: String?,
        attributes: [String: String] = [:]
    ) {
        depth += 1
        switch name {
        case "schema":
            inSchema = true
            return
        case "mnemonic" where inSchema:
            inMnemonic = true
            mnemonic = ""
            return
        case "row":
            rowDepth = depth
            row = []
            return
        default:
            break
        }
        guard let rowDepth else { return }
        let topLevel = depth == rowDepth + 1
        if let reference = attributes["ref"] {
            if topLevel { row.append(values[reference] ?? Cell(display: "", raw: "")) }
        } else if let id = attributes["id"] {
            open.append(OpenElement(id: id, name: name, display: attributes["fmt"] ?? "", depth: depth, topLevel: topLevel))
        } else if topLevel {
            // A `<sentinel/>`: the column has no value in this row.
            row.append(Cell(display: "", raw: ""))
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inMnemonic {
            mnemonic += string
        } else if !open.isEmpty {
            open[open.count - 1].text += string
        }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement name: String,
        namespaceURI: String?,
        qualifiedName: String?
    ) {
        defer { depth -= 1 }
        switch name {
        case "schema":
            inSchema = false
            return
        case "mnemonic" where inSchema:
            inMnemonic = false
            columns.append(mnemonic)
            return
        case "row":
            var keyed: [String: Cell] = [:]
            for (index, cell) in row.enumerated() where index < columns.count {
                keyed[columns[index]] = cell
            }
            if let onRow {
                onRow(keyed)
            } else {
                rows.append(keyed)
            }
            rowDepth = nil
            return
        default:
            break
        }
        // Only the end tag of the innermost id'd element closes it; a `ref`
        // or a sentinel inside it ends deeper.
        guard let last = open.last, last.depth == depth else { return }
        open.removeLast()
        let cell = Cell(display: last.display, raw: last.text)
        if remembered?.contains(last.name) ?? true { values[last.id] = cell }
        if last.topLevel { row.append(cell) }
    }
}

/// The instant the recording began, which every row's time is relative to.
func traceStart(of trace: String) -> Date {
    let toc = String(decoding: xcrun(["xctrace", "export", "--input", trace, "--toc"]), as: UTF8.self)
    guard let open = toc.range(of: "<start-date>"),
          let close = toc.range(of: "</start-date>", range: open.upperBound..<toc.endIndex) else {
        fail("the trace has no start date; was the recording saved?")
    }
    let text = String(toc[open.upperBound..<close.lowerBound])
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    guard let date = formatter.date(from: text) else { fail("unreadable trace start date \(text)") }
    return date
}

/// One of the recording's tables, being exported: started when it is made,
/// and read a row at a time as `xctrace` writes it.
///
/// Through a pipe rather than a file, so that reading overlaps the export
/// instead of waiting for it to finish: the slower of the two is the wait,
/// and the parser never holds more of the table than the row it is on.
///
/// Each export is one `xctrace` reading the whole recording on its own, so
/// all of them are started at once, before any is read: the longest is then
/// the wait, not the sum. One that is not being read yet stops on its full
/// pipe until it is.
final class Export {
    let schema: String
    private let process = Process()
    private let output = Pipe()
    private let errors = Pipe()
    /// What the tool said on its standard error, drained as it comes so that
    /// a tool with much to say never stops on a full pipe.
    private var message = Data()
    private let drained = DispatchGroup()

    init(_ schema: String, of trace: String) {
        self.schema = schema
        // Through `env` for the reason ``xcrun(_:)`` gives.
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = [
            "xcrun", "xctrace", "export", "--input", trace,
            "--xpath", "/trace-toc/run[@number=\"1\"]/data/table[@schema=\"\(schema)\"]",
        ]
        process.standardOutput = output
        process.standardError = errors
        do {
            try process.run()
        } catch {
            fail("could not export \(schema): \(error)")
        }
        drained.enter()
        DispatchQueue.global().async { [self] in
            message = errors.fileHandleForReading.readDataToEndOfFile()
            drained.leave()
        }
    }

    /// Reads the table to its end, a row at a time when `onRow` is given,
    /// and fails if the export or the reading did, saying what the tool said.
    @discardableResult
    func read(
        remembering remembered: Set<String>? = nil,
        onRow: (([String: Cell]) -> Void)? = nil
    ) -> TableReader {
        let descriptor = output.fileHandleForReading.fileDescriptor
        guard let stream = InputStream(fileAtPath: "/dev/fd/\(descriptor)") else {
            fail("could not read the export of \(schema)")
        }
        let (reader, failure) = TableReader.read(stream, remembering: remembered, onRow: onRow)
        // A reader that stopped early leaves the export writing into a pipe
        // nobody reads, so it is closed before the export is waited for.
        stream.close()
        try? output.fileHandleForReading.close()
        process.waitUntilExit()
        drained.wait()
        let said = String(decoding: message, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        // A reader that stopped early is reported as such, whatever became
        // of the export after its pipe was closed, with anything the tool
        // said: an export that failed leaves a table cut short or none at
        // all, which is what stops the reader.
        if let failure {
            fail("could not read the export of \(schema): \(failure)" + (said.isEmpty ? "" : "; xctrace said: \(said)"))
        }
        guard process.terminationStatus == 0 else {
            fail("xctrace export of \(schema) failed: \(said.isEmpty ? "it said nothing" : said)")
        }
        return reader
    }
}

/// Runs each job on a thread of its own and returns when all have.
func concurrently(_ jobs: () -> Void...) {
    DispatchQueue.concurrentPerform(iterations: jobs.count) { jobs[$0]() }
}

// MARK: - SwiftUI's events

/// "Main Thread (0x2590) (OpenHikes, pid: 1134)" is process 1134.
func processID(in thread: String) -> Int32? {
    guard let label = thread.range(of: "pid: ", options: .backwards) else { return nil }
    return Int32(thread[label.upperBound...].prefix { $0.isNumber })
}

/// One evaluation of one view's body, in any process.
struct RecordedBody {
    /// Nanoseconds since the recording began, as ``nanoseconds`` is its length.
    let start: Double
    let nanoseconds: Double
    let view: String
    /// Empty where SwiftUI names none, as it does for some views of its own.
    let module: String
    let process: Int32?
}

/// Every body the recording holds, and the processes of those it could not
/// name, one for each.
///
/// SwiftUI marks a body with a pair of tracepoints, code 5 of its subclass:
/// a `START` whose arguments are the signpost's id and the ids of two
/// strings, the view type's name and its module's, and an `END` whose first
/// is the signpost's id again. That id is the same for every body, so it is
/// what tells an `END` from the one after it, which carries more of what the
/// first had no room for; what pairs the two is the thread, whose innermost
/// open body is the one that ends. A body still open when the recording
/// stopped is not one it can time, and is left out.
///
/// The names are a table of their own, by id. SwiftUI names a string just
/// before it uses it and takes the name away just after, which is a second
/// row for the id with nothing in it.
func recordedBodies(events: Export, names: Export) -> (bodies: [RecordedBody], unnamed: [Int32?]) {
    struct OpenBody {
        let start: Double
        let signpost: String
        let view: String
        let module: String
    }
    let bodyCode = "0x5"
    var nameByID: [String: String] = [:]
    var open: [String: [OpenBody]] = [:]
    var closed: [(body: OpenBody, end: Double, thread: String)] = []
    // A row at the very instant of the one before it refers to that row's time
    // instead of giving its own, and the times are what is not remembered. It
    // has to be read all the same: a START passed over leaves its END to close
    // the body around it.
    var time = 0.0
    concurrently({
        names.read(remembering: ["kdebug-string", "raw-string"]) { row in
            guard let id = row["raw-string-id"]?.raw, let name = row["raw-string"]?.raw, !name.isEmpty else { return }
            nameByID[id] = name
        }
    }, {
        events.read(remembering: ["thread", "kdebug-code", "kdebug-func", "kdebug-arg"]) { row in
            if let own = Double(row["time"]?.raw ?? "") { time = own }
            guard row["code"]?.display == bodyCode,
                  let thread = row["thread"]?.display,
                  let signpost = row["arg1"]?.raw else { return }
            switch row["function"]?.display {
            case "START":
                let body = OpenBody(
                    start: time,
                    signpost: signpost,
                    view: row["arg2"]?.raw ?? "",
                    module: row["arg3"]?.raw ?? ""
                )
                open[thread, default: []].append(body)
            case "END" where open[thread]?.last?.signpost == signpost:
                guard let body = open[thread]?.popLast() else { return }
                closed.append((body, time, thread))
            default:
                break
            }
        }
    })
    var unnamed: [Int32?] = []
    let bodies: [RecordedBody] = closed.compactMap { body, end, thread in
        // A module of 0 is SwiftUI naming none. Any other id ought to be in
        // the table, and a body whose module is not cannot be told from the
        // app's, so it is counted rather than passed over.
        guard let view = nameByID[body.view], let module = body.module == "0" ? "" : nameByID[body.module] else {
            unnamed.append(processID(in: thread))
            return nil
        }
        return RecordedBody(
            start: body.start,
            nanoseconds: end - body.start,
            view: view,
            module: module,
            process: processID(in: thread)
        )
    }
    return (bodies, unnamed)
}

/// One change of one view's dynamic property, in any process.
struct RecordedUpdate {
    let time: Double
    let property: String
    let view: String
    let module: String
    /// Nil for the first value a property is given, which is the view being
    /// built rather than changed.
    let oldValue: String?
    let newValue: String
    let process: Int32?
}

/// Every property update the recording holds, how many of SwiftUI's signposts
/// it could not read, and the processes that sent any.
///
/// SwiftUI says each of these in a signpost's message, a property by its
/// address:
///
///     Attached: State<Bool> [ 0x107489800 ] to MapSheet (in OpenHikes.debug.dylib) at offset +16 [10] (0x6)
///     Updated: State<Bool> [ 0x107489800 ] - false
///     Detached: [ 0x107489800 ]
///
/// So an update's view is the one its address was last attached to, and the
/// value it changed from is the one it was last updated to. An update of an
/// address nothing was seen to attach is left out, because it names no view:
/// the app's own `@State` and `@Environment`, on `OpenHikesApp`, are these.
func recordedUpdates(signposts: Export) -> (updates: [RecordedUpdate], unread: Int, senders: Set<Int32>) {
    struct Link {
        let view: String
        let module: String
        var value: String?
    }
    var links: [String: Link] = [:]
    var updates: [RecordedUpdate] = []
    var unread = 0
    var senders: Set<Int32> = []
    signposts.read { row in
        guard let name = row["name"]?.display, ["LinkCreate", "LinkUpdate", "LinkDestroy"].contains(name),
              let message = row["message"]?.display, let thread = row["thread"]?.display else { return }
        guard let opening = message.range(of: "[ 0x"),
              let closing = message.range(of: " ]", range: opening.upperBound..<message.endIndex) else {
            unread += 1
            return
        }
        let process = processID(in: thread)
        if let process { senders.insert(process) }
        // An address is one process's, and two simulators' can be the same.
        let address = "\(process ?? 0) \(message[opening.upperBound..<closing.lowerBound])"
        let rest = message[closing.upperBound...]
        switch name {
        case "LinkCreate":
            guard rest.hasPrefix(" to "),
                  let offset = rest.range(of: ") at offset ", options: .backwards),
                  let module = rest.range(of: " (in ", options: .backwards, range: rest.startIndex..<offset.lowerBound) else {
                unread += 1
                return
            }
            links[address] = Link(
                view: String(rest[..<module.lowerBound].dropFirst(" to ".count)),
                module: String(rest[module.upperBound..<offset.lowerBound])
            )
        case "LinkUpdate":
            guard message.hasPrefix("Updated: "), rest.hasPrefix(" - "), let time = Double(row["time"]?.raw ?? "") else {
                unread += 1
                return
            }
            guard let link = links[address] else { return }
            let value = String(rest.dropFirst(" - ".count))
            updates.append(RecordedUpdate(
                time: time,
                property: message[..<opening.lowerBound].dropFirst("Updated: ".count).trimmingCharacters(in: .whitespaces),
                view: link.view,
                module: link.module,
                oldValue: link.value,
                newValue: value,
                process: process
            ))
            links[address]?.value = value
        default:
            links[address] = nil
        }
    }
    return (updates, unread, senders)
}

/// The processes that are the app on the recorded simulator.
///
/// A recording of one simulator sees every simulator on the machine: SwiftUI's
/// events are collected host-wide, so a second simulator running the app —
/// another session's UI tests — puts its bodies into this report under the
/// same view names. Each event names the process that sent it, and which of
/// those are the app on the recorded simulator is the one thing the trace
/// cannot say; `Scripts/render-trace.sh` watches for them while it records,
/// and hands them over as a file.
func appProcesses(listedIn file: String) -> Set<Int32> {
    guard let text = try? String(contentsOfFile: file, encoding: .utf8) else {
        fail("could not read the app's process ids from \(file)")
    }
    return Set(text.split(whereSeparator: \.isNewline).compactMap { Int32($0) })
}

// MARK: - The machine's load

/// How busy the machine's CPU was while it recorded: the share of it that was
/// not idle, read once a second by `Scripts/render-trace.sh` into `cpu.txt`.
///
/// A busy machine moves counts, not only times. A view's `.equatable()` is
/// not consulted until AttributeGraph has built that type's comparison
/// layout, which it does on a background queue, and until then every pass
/// runs the body. On a quiet machine that is a pass or none after a type
/// first appears in a launch; on a busy one it has been seconds. One photo
/// test traced at 19% busy and again with every core spun at 100% evaluated
/// 111 bodies at its launch and then 206, and within three of the quiet
/// run in every other step.
///
/// The report leaves another simulator's bodies out, but that says nothing
/// of a build or a unit run beside the recording, which draws none and takes
/// the same cores. A full run made while another session built and tested
/// showed the elevation chart's marks running on every frame of a swipe in
/// five tests that never did so alone, and nothing in the report could say
/// how busy the machine had been then. This does.
///
/// The share of the CPU rather than the load average, which on macOS counts
/// threads waiting on the disk: it read 28 on this machine while its cores
/// were nine-tenths idle. And a test's average rather than its peak, because
/// a launch of the app is a busy second of its own on any machine.
struct MachineLoad {
    let cores: Int?
    /// In time order: the second each reading ended, in seconds since 1970
    /// as the result bundle's steps are, and the percentage not idle.
    let readings: [(time: Double, busy: Double)]

    /// "cores 16", then one "<seconds> <percent busy>" a reading.
    static func load(from file: String) -> Self {
        guard let text = try? String(contentsOfFile: file, encoding: .utf8) else {
            fail("could not read the machine's CPU from \(file)")
        }
        var cores: Int?
        var readings: [(time: Double, busy: Double)] = []
        for line in text.split(whereSeparator: \.isNewline) {
            let fields = line.split(separator: " ")
            guard fields.count == 2 else { continue }
            if fields[0] == "cores" {
                cores = Int(fields[1])
            } else if let time = Double(fields[0]), let busy = Double(fields[1]) {
                readings.append((time, busy))
            }
        }
        return Self(cores: cores, readings: readings.sorted { $0.time < $1.time })
    }

    /// The average of the readings taken from `start` until `end`, or, for a
    /// window too short to hold one, the last reading before it.
    func busy(from start: Double, to end: Double) -> Double? {
        var total = 0.0
        var count = 0
        var before: Double?
        for reading in readings {
            if reading.time < start {
                before = reading.busy
                continue
            }
            if reading.time >= end { break }
            total += reading.busy
            count += 1
        }
        return count > 0 ? total / Double(count) : before
    }

    /// "23%", or nothing where nothing was read.
    static func describe(_ busy: Double?) -> String {
        busy.map { String(format: "%.0f%%", $0) } ?? ""
    }
}

// MARK: - The result bundle

struct Step {
    let title: String
    let start: Double
}

/// One attempt at one test. A retried test is two of these.
struct TestRun {
    let identifier: String
    let result: String
    let steps: [Step]
    /// Where the attempt ended, its start plus the duration the result bundle
    /// gives it, or nil where it gives none.
    let end: Double?
    var start: Double { steps.first?.start ?? 0 }
}

func testRuns(in bundle: String) -> [TestRun] {
    struct Node: Decodable {
        let nodeType: String
        let nodeIdentifier: String?
        let result: String?
        let durationInSeconds: Double?
        let children: [Node]?
    }
    struct Tests: Decodable { let testNodes: [Node] }
    struct Activity: Decodable {
        let title: String
        let startTime: Double?
    }
    struct Attempt: Decodable { let activities: [Activity] }
    struct Activities: Decodable { let testRuns: [Attempt] }

    let decoder = JSONDecoder()
    let treeData = xcrun(["xcresulttool", "get", "test-results", "tests", "--path", bundle])
    guard let tree = try? decoder.decode(Tests.self, from: treeData) else {
        fail("could not read the test list from \(bundle)")
    }
    var cases: [Node] = []
    func collect(_ node: Node) {
        if node.nodeType == "Test Case" { cases.append(node) }
        node.children?.forEach(collect)
    }
    tree.testNodes.forEach(collect)

    var runs: [TestRun] = []
    for testCase in cases {
        guard let identifier = testCase.nodeIdentifier else { continue }
        let data = xcrun([
            "xcresulttool", "get", "test-results", "activities",
            "--test-id", identifier, "--path", bundle,
        ])
        guard let activities = try? decoder.decode(Activities.self, from: data) else { continue }
        // A retried test gives each attempt's duration on a repetition of its
        // own, in the order they ran, and its own figure is their average; a
        // test run once gives its duration itself.
        let repetitions = testCase.children?.filter { $0.nodeType == "Repetition" } ?? []
        let durations = repetitions.isEmpty ? [testCase.durationInSeconds] : repetitions.map(\.durationInSeconds)
        // A retried test keeps its name for the attempt that decided it, the
        // last, and an earlier one is named apart: a baseline compares one
        // attempt with one attempt, and a test retried in only one of two
        // runs would otherwise read as having doubled.
        for (number, attempt) in activities.testRuns.enumerated() {
            let steps = attempt.activities.compactMap { activity in
                activity.startTime.map { Step(title: activity.title, start: $0) }
            }
            guard !steps.isEmpty else { continue }
            let name = number + 1 < activities.testRuns.count ? "\(identifier) (attempt \(number + 1))" : identifier
            let duration = durations.count == activities.testRuns.count ? durations[number] : nil
            runs.append(TestRun(
                identifier: name,
                result: testCase.result ?? "unknown",
                steps: steps,
                end: duration.map { steps[0].start + $0 }
            ))
        }
    }
    return runs.sorted { $0.start < $1.start }
}

// MARK: - Names

/// A type name with its generic parameters kept to `levels` deep.
///
/// A view is named at depth zero — `GlassStack<HStack<TupleContent<…>>>` is
/// one view to a reader, whatever SwiftUI resolved its content to — and a
/// property at two, because `State<Optional<Hike>>` and `State<Bool>` are
/// different properties and the parameter is what tells them apart.
func trimmed(_ type: String, keeping levels: Int) -> String {
    var result = ""
    var depth = 0
    for character in type {
        switch character {
        case "<":
            depth += 1
            if depth <= levels {
                result.append(character)
            } else if depth == levels + 1 {
                result += "<…"
            }
        case ">":
            if depth <= levels + 1 { result.append(character) }
            depth -= 1
        default:
            if depth <= levels { result.append(character) }
        }
    }
    // Instruments cuts a long enough type name off mid-parameter, so the
    // brackets it opened may never close.
    return result + String(repeating: ">", count: min(max(depth, 0), levels + 1))
}

// MARK: - Attribution

struct Evaluation {
    let time: Double
    let process: Int32?
    let view: String
    let nanoseconds: Double
    /// Labels of the dynamic properties of this view type updated since its
    /// previous body.
    var causes: [String] = []
}

struct PropertyUpdate {
    let time: Double
    let process: Int32?
    let view: String
    let label: String
    let narrative: String
}

/// What the app's process ids turned away, and what they could not place.
struct Excluded {
    /// Bodies from another process, by process.
    var bodies: [Int32: Int] = [:]
    /// Property updates from another process, by process.
    var updates: [Int32: Int] = [:]
    /// Events that named no process, which were kept.
    var unplaced = 0

    /// Sorts one event, and says whether it belongs to the app.
    mutating func admits(_ process: Int32?, into foreign: WritableKeyPath<Self, [Int32: Int]>, from app: Set<Int32>?) -> Bool {
        guard let app else { return true }
        guard let process else {
            unplaced += 1
            return true
        }
        guard app.contains(process) else {
            self[keyPath: foreign][process, default: 0] += 1
            return false
        }
        return true
    }
}

/// Every update of an app view's dynamic property, labelled, with the first
/// value a newly built view gives each left out.
func propertyUpdates(
    _ recorded: [RecordedUpdate],
    origin: Double,
    modulePrefix: String,
    app: Set<Int32>?,
    excluded: inout Excluded
) -> [PropertyUpdate] {
    let updates: [PropertyUpdate] = recorded.compactMap { update in
        // A first value is not an update, so it is neither counted nor
        // filtered: the counts below are of the updates the report reads.
        guard update.module.hasPrefix(modulePrefix), let oldValue = update.oldValue,
              excluded.admits(update.process, into: \.updates, from: app) else { return nil }
        var label = trimmed(update.property, keeping: 2)
        if oldValue == update.newValue { label += " (prints unchanged)" }
        return PropertyUpdate(
            time: origin + update.time / 1_000_000_000,
            process: update.process,
            view: trimmed(update.view, keeping: 0),
            label: label,
            narrative: "\(update.property) in \(update.view) updated from \(oldValue) to \(update.newValue)"
        )
    }
    return updates.sorted { $0.time < $1.time }
}

/// The app's bodies, in time order, each given the property updates that
/// preceded it.
func evaluations(
    _ recorded: [RecordedBody],
    updates: [PropertyUpdate],
    origin: Double,
    modulePrefix: String,
    app: Set<Int32>?,
    excluded: inout Excluded
) -> [Evaluation] {
    var result: [Evaluation] = recorded.compactMap { body in
        guard body.module.hasPrefix(modulePrefix),
              excluded.admits(body.process, into: \.bodies, from: app) else { return nil }
        return Evaluation(
            time: origin + body.start / 1_000_000_000,
            process: body.process,
            view: trimmed(body.view, keeping: 0),
            nanoseconds: body.nanoseconds
        )
    }
    result.sort { $0.time < $1.time }

    // Both in time order: each view type's pending updates go to its next
    // body. By type rather than by instance, because the trace names no
    // instance — so for a view drawn many times over, such as a list row, the
    // first row to re-evaluate is credited with every row's update. And by
    // process: an update a launch ended on is not the next launch's, which
    // would otherwise open with a cause it never had.
    struct Drawer: Hashable {
        let process: Int32?
        let view: String
    }
    var pending: [Drawer: [String]] = [:]
    var next = 0
    for index in result.indices {
        while next < updates.count, updates[next].time <= result[index].time {
            let drawer = Drawer(process: updates[next].process, view: updates[next].view)
            pending[drawer, default: []].append(updates[next].label)
            next += 1
        }
        let drawer = Drawer(process: result[index].process, view: result[index].view)
        result[index].causes = pending.removeValue(forKey: drawer) ?? []
    }
    return result
}

/// What the recording holds of the app, whichever modules' views are being
/// reported: a report of every module counts the widget's process as well, and
/// a report of one module can honestly hold nothing of it during a test.
struct Coverage {
    /// Each launch of the app, by its process, and when its first body ran.
    private(set) var launches: [Int32: Double] = [:]
    /// Which of the test runs, by position, have a body of the app's.
    private(set) var recorded: Set<Int> = []
    private let runs: [TestRun]

    init(of recorded: [RecordedBody], origin: Double, app: Set<Int32>?, runs: [TestRun]) {
        self.runs = runs
        for body in recorded where body.module.hasPrefix(appModulePrefix) {
            if let process = body.process {
                guard app?.contains(process) ?? true else { continue }
            }
            let time = origin + body.start / 1_000_000_000
            if let process = body.process { launches[process] = min(launches[process] ?? time, time) }
            if let run = run(at: time) { self.recorded.insert(run) }
        }
    }

    /// The test run a moment belongs to, by position: the last to have begun,
    /// because a traced run is serial. None, before the first.
    func run(at time: Double) -> Int? {
        runs.lastIndex { $0.start <= time }
    }

    /// The test runs with no body of the app's. Every UI test launches it, so
    /// what they lack is the recording and not the drawing.
    var unrecorded: [String] {
        runs.indices.filter { !recorded.contains($0) }.map { runs[$0].identifier }
    }

    /// The launches none of whose processes are among `senders`, each as the
    /// test that made it and its process, in the order they were made.
    func launches(missingFrom senders: Set<Int32>) -> [String] {
        launches.filter { !senders.contains($0.key) }
            .sorted { ($0.value, $0.key) < ($1.value, $1.key) }
            .map { process, time in
                "\(run(at: time).map { runs[$0].identifier } ?? "before the first test") (pid \(process))"
            }
    }
}

// MARK: - Reporting

struct Tally {
    var count = 0
    var nanoseconds = 0.0
    var unexplained = 0
    var causes: [String: Int] = [:]

    mutating func add(_ evaluation: Evaluation) {
        count += 1
        nanoseconds += evaluation.nanoseconds
        if evaluation.causes.isEmpty { unexplained += 1 }
        for cause in Set(evaluation.causes) { causes[cause, default: 0] += 1 }
    }

    var why: String {
        var parts = causes
            .sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .prefix(4)
            .map { "\($0.key) ×\($0.value)" }
        if unexplained > 0 { parts.append("unexplained ×\(unexplained)") }
        return parts.joined(separator: ", ")
    }
}

func milliseconds(_ nanoseconds: Double) -> String {
    String(format: "%.1f", nanoseconds / 1_000_000)
}

func byCount(_ tallies: [String: Tally]) -> [(key: String, value: Tally)] {
    tallies.sorted { $0.value.count != $1.value.count ? $0.value.count > $1.value.count : $0.key < $1.key }
}

func describe(_ tallies: [String: Tally], limit: Int) -> String {
    let ordered = byCount(tallies)
    var parts = ordered.prefix(limit).map { "\($0.key) ×\($0.value.count)" }
    if ordered.count > limit {
        let rest = ordered.dropFirst(limit).reduce(0) { $0 + $1.value.count }
        parts.append("\(ordered.count - limit) more ×\(rest)")
    }
    return parts.joined(separator: ", ")
}

/// Markdown table cells cannot hold a pipe or a newline, and a step title
/// quotes whatever element it touched.
func cell(_ text: String) -> String {
    text.replacingOccurrences(of: "|", with: "\\|").replacingOccurrences(of: "\n", with: " ")
}

func shortened(_ text: String, to length: Int) -> String {
    text.count <= length ? text : String(text.prefix(length - 1)) + "…"
}

/// One view's bodies within one step of one test.
struct StepTally {
    let test: String
    let step: String
    let view: String
    let tally: Tally
    /// How busy the machine's CPU was during the test — see ``MachineLoad``.
    let load: Double?
}

/// Per test and view, what changed against an earlier `bodies.tsv`. Only
/// tests present in both are compared — a test that did not run in one of
/// them says nothing about the change, and neither does one in `unrecorded`,
/// which ran with nothing recorded and would read as every body gone.
func comparison(
    with baselinePath: String,
    current: [String: [String: Tally]],
    unrecorded: Set<String>,
    loads: [String: Double]
) -> String {
    guard let text = try? String(contentsOfFile: baselinePath, encoding: .utf8) else {
        fail("could not read the baseline \(baselinePath)")
    }
    var before: [String: [String: Int]] = [:]
    for line in text.split(separator: "\n").dropFirst() {
        let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
        guard fields.count >= 4, let count = Int(fields[3]) else { continue }
        before[fields[0], default: [:]][fields[2], default: 0] += count
    }
    var compared = 0
    var skipped: [String] = []
    var lines: [(test: String, view: String, was: Int, now: Int)] = []
    for (test, views) in current {
        guard let earlier = before[test] else { continue }
        guard !unrecorded.contains(test) else {
            skipped.append(test)
            continue
        }
        compared += 1
        for view in Set(views.keys).union(earlier.keys) {
            let was = earlier[view] ?? 0
            let now = views[view]?.count ?? 0
            if was != now { lines.append((test, view, was, now)) }
        }
    }
    var output = "## Against the baseline\n\n"
    if !skipped.isEmpty {
        output += "\(skipped.count) test(s) not compared, because this recording holds none of the app's bodies "
        output += "during them: \(skipped.sorted().joined(separator: ", ")).\n\n"
    }
    guard compared > 0 else {
        return skipped.isEmpty ? output + "No test in this run is in the baseline.\n\n" : output
    }
    guard !lines.isEmpty else { return output + "\(compared) test(s) compared; no body count changed.\n\n" }
    let wasTotal = lines.reduce(0) { $0 + $1.was }
    let nowTotal = lines.reduce(0) { $0 + $1.now }
    output += "\(compared) test(s) compared. Across the views that changed: \(wasTotal) → \(nowTotal) bodies.\n\n"
    let showsLoad = !loads.isEmpty
    if showsLoad {
        output += "*CPU* is this run's: how busy the machine's CPU was, on average, during the test. "
        output += "Trace a test that ran on a busy machine alone before reading its change as the code's.\n\n"
        output += "| Test | View | Before | After | Δ | CPU |\n|---|---|---:|---:|---:|---:|\n"
    } else {
        output += "| Test | View | Before | After | Δ |\n|---|---|---:|---:|---:|\n"
    }
    let ranked = lines.sorted { lhs, rhs in
        let left = abs(lhs.now - lhs.was)
        let right = abs(rhs.now - rhs.was)
        return left != right ? left > right : (lhs.test, lhs.view) < (rhs.test, rhs.view)
    }
    for line in ranked {
        let delta = line.now - line.was
        output += "| \(cell(line.test)) | \(cell(line.view)) | \(line.was) | \(line.now) | \(delta > 0 ? "+" : "")\(delta) |"
        output += showsLoad ? " \(MachineLoad.describe(loads[line.test])) |\n" : "\n"
    }
    return output + "\n"
}

func main() {
    let options = parseOptions()
    try? FileManager.default.createDirectory(atPath: options.output, withIntermediateDirectories: true)

    // Every export starts now — see ``Export``.
    let bodyTable = Export("kdebug", of: options.trace)
    let nameTable = Export("kdebug-strings", of: options.trace)
    let linkTable = Export("os-signpost", of: options.trace)
    let start = traceStart(of: options.trace)
    let origin = start.timeIntervalSince1970
    var bodies: (bodies: [RecordedBody], unnamed: [Int32?]) = ([], [])
    var links: (updates: [RecordedUpdate], unread: Int, senders: Set<Int32>) = ([], 0, [])
    concurrently(
        { bodies = recordedBodies(events: bodyTable, names: nameTable) },
        { links = recordedUpdates(signposts: linkTable) }
    )
    let app = options.processes.map(appProcesses(listedIn:))
    var excluded = Excluded()
    let updates = propertyUpdates(
        links.updates,
        origin: origin,
        modulePrefix: options.modulePrefix,
        app: app,
        excluded: &excluded
    )
    let all = evaluations(
        bodies.bodies,
        updates: updates,
        origin: origin,
        modulePrefix: options.modulePrefix,
        app: app,
        excluded: &excluded
    )
    let unnamed = bodies.unnamed.filter { process in
        guard let app, let process else { return true }
        return app.contains(process)
    }.count
    // Every UI test launches the app, and a launch evaluates bodies. None is
    // a recording that went wrong, and a report of zeros would read as a view
    // that stays still.
    guard !all.isEmpty else {
        fail(
            "the recording holds \(bodies.bodies.count) SwiftUI bodies and none of them is the app's"
                + (unnamed > 0 ? "; \(unnamed) more could not be named" : "")
                + ". If SwiftUI has changed its tracepoints, they are described in Scripts/lib/render-trace.instrpkg."
        )
    }
    let runs = testRuns(in: options.resultBundle)
    guard !runs.isEmpty else { fail("the result bundle names no test that ran") }
    let machineLoad = options.cpu.map(MachineLoad.load(from:))
    let coverage = Coverage(of: bodies.bodies, origin: origin, app: app, runs: runs)

    var tsv = "test\tstep\tview\tbodies\tnanoseconds\tunexplained\n"
    var overall: [String: Tally] = [:]
    var perTest: [String: [String: Tally]] = [:]
    var hotSpots: [StepTally] = []
    /// How busy the CPU was during each test, the busiest of its attempts.
    var loads: [String: Double] = [:]
    var sections = ""
    var cursor = 0

    for (position, testRun) in runs.enumerated() {
        // A traced run is serial, so a test's window ends where the next one
        // begins. Evaluations before the first belong to nothing.
        let end = position + 1 < runs.count ? runs[position + 1].start : .infinity
        while cursor < all.count, all[cursor].time < testRun.start { cursor += 1 }
        var stepTallies: [[String: Tally]] = Array(repeating: [:], count: testRun.steps.count)
        var testTally: [String: Tally] = perTest[testRun.identifier] ?? [:]
        var stepIndex = 0
        while cursor < all.count, all[cursor].time < end {
            let evaluation = all[cursor]
            while stepIndex + 1 < testRun.steps.count, testRun.steps[stepIndex + 1].start <= evaluation.time {
                stepIndex += 1
            }
            stepTallies[stepIndex][evaluation.view, default: Tally()].add(evaluation)
            testTally[evaluation.view, default: Tally()].add(evaluation)
            overall[evaluation.view, default: Tally()].add(evaluation)
            cursor += 1
        }
        perTest[testRun.identifier] = testTally
        // The CPU is read over the attempt alone, from its start for as long
        // as the result bundle says it took. The saving of the trace after
        // the last test, or anything between two, is not a test's.
        let load = machineLoad?.busy(from: testRun.start, to: min(end, testRun.end ?? end))
        if let load { loads[testRun.identifier] = max(loads[testRun.identifier] ?? load, load) }

        let runTotal = stepTallies.reduce(0) { $0 + $1.values.reduce(0) { $0 + $1.count } }
        let runTime = stepTallies.reduce(0.0) { $0 + $1.values.reduce(0.0) { $0 + $1.nanoseconds } }
        sections += "### \(testRun.identifier) — \(testRun.result), \(runTotal) bodies, \(milliseconds(runTime)) ms"
        sections += load.map { ", CPU \(MachineLoad.describe($0)) busy\n\n" } ?? "\n\n"
        sections += "| Step | Bodies | Views |\n|---|---:|---|\n"
        for (stepPosition, step) in testRun.steps.enumerated() where !stepTallies[stepPosition].isEmpty {
            let title = "\(stepPosition). \(step.title)"
            let count = stepTallies[stepPosition].values.reduce(0) { $0 + $1.count }
            sections += "| \(cell(shortened(title, to: 90))) | \(count) | \(cell(describe(stepTallies[stepPosition], limit: 8))) |\n"
            let field = title.replacingOccurrences(of: "\t", with: " ").replacingOccurrences(of: "\n", with: " ")
            for (view, tally) in stepTallies[stepPosition].sorted(by: { $0.key < $1.key }) {
                tsv += "\(testRun.identifier)\t\(field)\t\(view)\t\(tally.count)\t\(Int(tally.nanoseconds))\t\(tally.unexplained)\n"
                hotSpots.append(StepTally(test: testRun.identifier, step: title, view: view, tally: tally, load: load))
            }
        }
        sections += "\n"
    }

    var report = "# Render trace\n\n"
    report += "Recorded \(ISO8601DateFormatter().string(from: start)); \(runs.count) test run(s); "
    report += options.modulePrefix.isEmpty
        ? "\(all.count) bodies of every view, SwiftUI's and UIKit's own included.\n\n"
        : "\(all.count) bodies of views from modules prefixed `\(options.modulePrefix)`.\n\n"
    if app == nil {
        report += "No process ids were given, so a second simulator running the app during the recording "
        report += "is counted here as if it were this one.\n\n"
    } else {
        if !excluded.bodies.isEmpty || !excluded.updates.isEmpty {
            let bodies = excluded.bodies.values.reduce(0, +)
            let updates = excluded.updates.values.reduce(0, +)
            let processes = Set(excluded.bodies.keys).union(excluded.updates.keys).count
            report += "**\(bodies) bodies and \(updates) property updates from \(processes) other process(es) "
            report += "were left out**: another simulator was running these views while this one was recorded.\n\n"
        }
        if excluded.unplaced > 0 {
            report += "\(excluded.unplaced) event(s) could not be placed in a process and were kept.\n\n"
        }
    }
    // The decoding's own health: what it could not read is missing from the
    // counts below, and would otherwise be missed without a word.
    if unnamed > 0 {
        report += "\(unnamed) body evaluation(s) named a view or a module the recording does not know and were left out.\n\n"
    }
    let unrecorded = coverage.unrecorded
    if !unrecorded.isEmpty {
        report += "**The recording holds none of the app's bodies during \(unrecorded.count) of \(runs.count) test run(s)**: "
        report += "they were lost, so a zero there is not a view that stayed still: \(unrecorded.joined(separator: ", ")).\n\n"
    }
    // A view with a dynamic property sends a signpost for each as it is built,
    // so a launch that drew the app and sent none has lost them.
    let silent = coverage.launches(missingFrom: links.senders)
    if !silent.isEmpty {
        report += "**\(silent.count) of the app's \(coverage.launches.count) launches left no property signposts**: "
        report += "they were lost, and every body of those launches reads as unexplained whatever made it run: "
        report += "\(silent.joined(separator: ", ")).\n\n"
    }
    if links.unread > 0 {
        report += "\(links.unread) of SwiftUI's property signposts could not be read and were left out.\n\n"
    }
    if let quietest = loads.values.min(), let busiest = loads.values.max() {
        let cores = machineLoad?.cores.map { ", \($0) cores," } ?? ""
        report += "The machine's CPU\(cores) was \(MachineLoad.describe(quietest)) busy on average in the quietest "
        report += "test run and \(MachineLoad.describe(busiest)) in the busiest. A busy machine moves counts as well "
        report += "as times, so each test's heading says how busy it was, and so does *CPU* in the hot spots and "
        report += "against a baseline.\n\n"
    }
    report += "*Why* names the dynamic properties of a view's type updated since its previous body, "
    report += "each counted once per body it preceded — one body can have several, so a row's causes "
    report += "do not add up to its bodies. "
    report += "*Prints unchanged* is an update whose old and new values print identically. "
    report += "*Unexplained* is a body with no update: an `@Observable` it read, or a new value from its parent — "
    report += "where `Self._logChanges()` goes next.\n\n"

    if let baseline = options.baseline {
        report += comparison(with: baseline, current: perTest, unrecorded: Set(unrecorded), loads: loads)
    }

    report += "## Hot spots: one view, one step, three or more bodies\n\n"
    let hot = hotSpots.filter { $0.tally.count >= 3 }
        .sorted { $0.tally.count != $1.tally.count ? $0.tally.count > $1.tally.count : $0.test < $1.test }
    if hot.isEmpty {
        report += "None.\n\n"
    } else {
        let showsLoad = machineLoad != nil
        report += showsLoad
            ? "| Bodies | View | Test | Step | Why | CPU |\n|---:|---|---|---|---|---:|\n"
            : "| Bodies | View | Test | Step | Why |\n|---:|---|---|---|---|\n"
        for spot in hot.prefix(60) {
            report += "| \(spot.tally.count) | \(cell(spot.view)) | \(cell(spot.test)) | \(cell(shortened(spot.step, to: 70))) | \(cell(spot.tally.why)) |"
            report += showsLoad ? " \(MachineLoad.describe(spot.load)) |\n" : "\n"
        }
        if hot.count > 60 { report += "\n\(hot.count - 60) more in bodies.tsv.\n" }
        report += "\n"
    }

    report += "## Every test, by view\n\n| View | Bodies | ms | Why (top four) |\n|---|---:|---:|---|\n"
    for (view, tally) in byCount(overall) {
        report += "| \(cell(view)) | \(tally.count) | \(milliseconds(tally.nanoseconds)) | \(cell(tally.why)) |\n"
    }
    report += "\n"

    // What each updated property actually went from and to, once per label:
    // the type alone says `Binding<Bool>`, the narrative says which one.
    var examples: [String: [String: (count: Int, narrative: String)]] = [:]
    for update in updates {
        var entry = examples[update.view, default: [:]][update.label] ?? (0, update.narrative)
        entry.count += 1
        examples[update.view, default: [:]][update.label] = entry
    }
    if !examples.isEmpty {
        report += "## Property updates, by view\n\n| View | Property | Updates | Example |\n|---|---|---:|---|\n"
        let ranked = examples.sorted { lhs, rhs in
            let left = lhs.value.values.reduce(0) { $0 + $1.count }
            let right = rhs.value.values.reduce(0) { $0 + $1.count }
            return left != right ? left > right : lhs.key < rhs.key
        }
        for (view, labels) in ranked {
            let ordered = labels.sorted { $0.value.count != $1.value.count ? $0.value.count > $1.value.count : $0.key < $1.key }
            for (label, entry) in ordered {
                report += "| \(cell(view)) | \(cell(label)) | \(entry.count) | \(cell(shortened(entry.narrative, to: 200))) |\n"
            }
        }
        report += "\n"
    }

    report += "## Each test, by step\n\n" + sections

    let reportPath = (options.output as NSString).appendingPathComponent("report.md")
    let tsvPath = (options.output as NSString).appendingPathComponent("bodies.tsv")
    do {
        try report.write(toFile: reportPath, atomically: true, encoding: .utf8)
        try tsv.write(toFile: tsvPath, atomically: true, encoding: .utf8)
    } catch {
        fail("could not write the report: \(error)")
    }
    print(reportPath)
}

main()
