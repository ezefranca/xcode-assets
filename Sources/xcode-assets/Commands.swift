import ArgumentParser
import Foundation
import XcodeAssetsCore

// MARK: Output

func printJSON<T: Encodable>(_ value: T) throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    print(String(decoding: try encoder.encode(value), as: UTF8.self))
}

/// A plain table: no colour, no symbols, the same bytes for the same input.
func printTable(_ header: [String], _ rows: [[String]], empty: String) {
    guard !rows.isEmpty else { print(empty); return }
    let all = [header] + rows
    let widths = header.indices.map { column in all.map { $0[column].count }.max() ?? 0 }
    for row in all {
        let cells = row.enumerated().map { index, cell in
            index == row.count - 1 ? cell : cell.padding(toLength: widths[index], withPad: " ", startingAt: 0)
        }
        // No spaces at the end of a line when the last cells are empty.
        var line = cells.joined(separator: "  ")
        while line.hasSuffix(" ") { line.removeLast() }
        print(line)
    }
}

func plural(_ count: Int, _ word: String) -> String { "\(count) \(word)\(count == 1 ? "" : "s")" }

// MARK: What every scan takes

struct ScanArguments: ParsableArguments {
    @Argument(help: "The folder of the project. Default: the current folder.")
    var folder = "."

    @Option(name: [.customShort("s"), .long], help: ArgumentHelp("A strategy to run; repeat it, or separate with commas. `all` is every one. Default: all but large.", valueName: "name"))
    var strategy: [String] = []

    @Option(name: [.customShort("k"), .long], help: ArgumentHelp("Only assets of this kind; repeat it. `xcode-assets kinds` lists them.", valueName: "kind"))
    var kind: [String] = []

    @Option(name: .long, help: ArgumentHelp("A path to leave out, as a pattern with * and **; repeat it.", valueName: "pattern"))
    var exclude: [String] = []

    @Option(name: .long, help: ArgumentHelp("Assets to count as used, by path or name, as a pattern; repeat it.", valueName: "pattern"))
    var keep: [String] = []

    @Option(name: .long, help: ArgumentHelp("Only the findings in this repository: the path of a git submodule, or . for the folder's own; repeat it.", valueName: "path"))
    var repository: [String] = []

    @Option(name: .long, help: ArgumentHelp("A built app, framework or library to read as well: an asset its compiled code names is not unused; repeat it.", valueName: "path"))
    var app: [String] = []

    @Flag(name: .long, help: "Read and judge what git ignores as well. By default it is left out, as what a build or a tool makes.")
    var includeIgnored = false

    @Option(name: .long, help: ArgumentHelp("The size from which the large strategy flags an asset. Default: 1048576.", valueName: "bytes"))
    var largeBytes: Int?

    @Option(name: .long, help: ArgumentHelp("The configuration file. Default: .xcode-assets.json in the folder, if it is there.", valueName: "file"))
    var config: String?

    @Flag(name: .long, help: "Print JSON.")
    var json = false

    func kinds() throws -> Set<AssetKind> {
        var kinds: Set<AssetKind> = []
        for name in kind.flatMap({ $0.split(separator: ",").map(String.init) }) {
            guard let kind = AssetKind(rawValue: name) else {
                throw ValidationError("no kind '\(name)'; they are \(AssetKind.allCases.map(\.rawValue).joined(separator: ", "))")
            }
            kinds.insert(kind)
        }
        return kinds
    }

    func strategies() throws -> [Strategy]? {
        guard !strategy.isEmpty else { return nil }
        do { return try Strategy.parse(strategy) } catch let failure as Failure { throw ValidationError(failure.description) }
    }

    func analysis() throws -> Analysis {
        var options = Options()
        options.strategies = try strategies()
        options.kinds = try kinds()
        options.exclude = exclude
        options.keep = keep
        options.repositories = repository
        options.apps = app
        options.includeIgnored = includeIgnored
        if let largeBytes {
            guard largeBytes > 0 else { throw ValidationError("--large-bytes must be above 0") }
            options.largeBytes = largeBytes
        }
        options.configFile = config
        return try Analysis(folder: folder, options: options)
    }
}

func printFindings(_ report: Report) {
    printTable(["STRATEGY", "SURE", "KIND", "SIZE", "PATH", "WHY"], report.findings.map { finding in
        [finding.strategy.rawValue, finding.confidence == "certain" ? "yes" : "no", finding.kind?.rawValue ?? "-", finding.bytes > 0 ? readableBytes(finding.bytes) : "-",
         finding.path + (finding.line.map { ":\($0)" } ?? ""), finding.message]
    }, empty: "No findings in \(plural(report.summary.assets, "asset")) (\(readableBytes(report.summary.bytes))).")
    if !report.findings.isEmpty {
        print("")
        print("\(plural(report.summary.findings, "finding")) in \(plural(report.summary.assets, "asset")) (\(readableBytes(report.summary.bytes))).")
        if report.summary.deletableBytes > 0 || report.findings.contains(where: { $0.deletable && $0.confidence == "certain" }) {
            let names = Strategy.allCases.filter { strategy in report.findings.contains { $0.strategy == strategy && $0.deletable && $0.confidence == "certain" } }
            print("\(readableBytes(report.summary.deletableBytes)) can go: xcode-assets delete \(names.map { "--strategy \($0.rawValue)" }.joined(separator: " ")) --dry-run")
        }
    }
    if let shipped = report.summary.shippedBytes {
        let there = report.findings.filter { ($0.shippedBytes ?? 0) > 0 }.count
        print("In the built app: \(there) of them \(there == 1 ? "is" : "are") there as files, \(readableBytes(shipped)). The rest is packed into sheets or not shipped; the size on disk is not the size in the app.")
    }
    if let repositories = report.repositories {
        print("")
        printTable(["REPOSITORY", "ASSETS", "SIZE", "FINDINGS", "CAN GO"], repositories.map {
            $0.checkedOut ? [$0.path, String($0.assets), readableBytes($0.bytes), String($0.findings), readableBytes($0.deletableBytes)]
                : [$0.path, "-", "-", "-", "not checked out"]
        }, empty: "")
    }
    if let dependencies = report.dependencies, !dependencies.isEmpty {
        let managers = Array(Set(dependencies.map(\.manager))).sorted().joined(separator: ", ")
        print("")
        print("Not judged: \(plural(dependencies.reduce(0) { $0 + $1.assets }, "asset")) (\(readableBytes(dependencies.reduce(0) { $0 + $1.bytes }))) of \(dependencies.count) \(dependencies.count == 1 ? "dependency" : "dependencies") (\(managers)).")
    }
    for note in report.notes { print("note: \(note)") }
}

// MARK: Find

struct Scan: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "scan",
        abstract: "Run the strategies on a project and report what they find. Nothing is changed.",
        discussion: """
            Each finding has an id, a strategy, whether it is certain, and the reason. `why` shows the evidence for one asset.
            --strict also reports the assets that only a guess speaks for (a name built at run time, a loose symbol), as uncertain.
            """
    )

    @OptionGroup var arguments: ScanArguments

    @Flag(name: .long, help: "Also report assets that only weak evidence says are used, as uncertain.")
    var strict = false

    func run() throws {
        let report = try arguments.analysis().report(strategies: try arguments.strategies(), strict: strict, kinds: try arguments.kinds())
        if arguments.json { try printJSON(report) } else { printFindings(report) }
    }
}

struct Check: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "check",
        abstract: "A gate: a scan that exits 3 when a strategy finds more than it may.",
        discussion: "Every strategy that runs may find nothing, unless --max gives it room: --max unused=5 --max duplicates=2."
    )

    @OptionGroup var arguments: ScanArguments

    @Flag(name: .long, help: "Also count assets that only weak evidence says are used.")
    var strict = false

    @Option(name: .long, help: ArgumentHelp("How many findings a strategy may have; repeat it.", valueName: "strategy=count"))
    var max: [String] = []

    func run() throws {
        var limits: [String: Int] = [:]
        for item in max {
            let parts = item.split(separator: "=", maxSplits: 1).map(String.init)
            guard parts.count == 2, let strategy = Strategy(rawValue: parts[0]), let count = Int(parts[1]), count >= 0 else {
                throw ValidationError("--max takes strategy=count, such as unused=0; got '\(item)'")
            }
            limits[strategy.rawValue] = count
        }
        var report = try arguments.analysis().report(strategies: try arguments.strategies(), strict: strict, kinds: try arguments.kinds())
        for strategy in report.strategies where limits[strategy.rawValue] == nil { limits[strategy.rawValue] = 0 }
        for name in limits.keys where !report.strategies.contains(where: { $0.rawValue == name }) { limits[name] = nil }
        let over = report.strategies.filter { (report.summary.strategies[$0.rawValue]?.findings ?? 0) > (limits[$0.rawValue] ?? 0) }
        report.passed = over.isEmpty
        report.limits = limits
        if arguments.json {
            try printJSON(report)
        } else {
            printFindings(report)
            if report.findings.isEmpty == false || !over.isEmpty { print("") }
            for strategy in over {
                print("over: \(strategy.rawValue) has \(report.summary.strategies[strategy.rawValue]?.findings ?? 0), the limit is \(limits[strategy.rawValue] ?? 0)")
            }
            print(over.isEmpty ? "passed" : "not passed")
        }
        if !over.isEmpty { throw ProblemsFound() }
    }
}

struct Why: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "why",
        abstract: "Say why an asset counts as used or unused: every reference to it, with file and line.",
        discussion: "Name the asset by its path, its name or its file name. Weak evidence is a guess, such as a name built at run time."
    )

    @Argument(help: "The asset: a path, a name such as hero, or a file name such as hero.png.")
    var asset: String

    @OptionGroup var arguments: ScanArguments

    func run() throws {
        let states = try arguments.analysis().assets(matching: asset)
        guard !states.isEmpty else { throw Failure("no asset '\(asset)' in \(arguments.folder); `xcode-assets list` names them") }
        if arguments.json { return try printJSON(states) }
        for (number, state) in states.enumerated() {
            if number > 0 { print("") }
            print("\(state.asset.path): \(state.status.rawValue), \(state.asset.kind.rawValue), \(readableBytes(state.asset.bytes)), \(plural(state.references, "reference"))")
            if !state.asset.targets.isEmpty { print("targets: \(state.asset.targets.joined(separator: ", "))") }
            printTable(["STRENGTH", "KIND", "WHERE", "TEXT"], state.evidence.map {
                [$0.strength, $0.kind, $0.file + ($0.line.map { ":\($0)" } ?? "") + ($0.fromUnused == true ? " (unused itself)" : ""), $0.text]
            }, empty: "Nothing refers to it.")
            if state.references > state.evidence.count { print("and \(state.references - state.evidence.count) more") }
        }
    }
}

// MARK: Look

struct List: ParsableCommand {
    static let configuration = CommandConfiguration(commandName: "list", abstract: "Every asset of the project: kind, size, whether it is used, the targets that ship it.")

    @OptionGroup var arguments: ScanArguments

    @Option(name: .long, help: "Only assets with this status: used, likely-used or unused.")
    var status: String?

    @Option(name: .long, help: "The order: path or size (largest first).")
    var sort = "path"

    @Option(name: .long, help: "The most assets to print. 0: all.")
    var top = 0

    func run() throws {
        guard ["path", "size"].contains(sort) else { throw ValidationError("--sort takes path or size") }
        var wanted: Status?
        if let status {
            guard let parsed = Status(rawValue: status) else { throw ValidationError("--status takes used, likely-used or unused") }
            wanted = parsed
        }
        let kinds = try arguments.kinds()
        var states = try arguments.analysis().assets.filter { (wanted == nil || $0.status == wanted) && (kinds.isEmpty || kinds.contains($0.asset.kind)) }
        if sort == "size" { states.sort { ($1.asset.bytes, $0.asset.path) < ($0.asset.bytes, $1.asset.path) } }
        if top > 0 { states = Array(states.prefix(top)) }
        if arguments.json { return try printJSON(states) }
        printTable(["STATUS", "KIND", "SIZE", "REFS", "TARGETS", "PATH"], states.map {
            [$0.status.rawValue, $0.asset.kind.rawValue, readableBytes($0.asset.bytes), String($0.references),
             $0.asset.targets.isEmpty ? "-" : $0.asset.targets.joined(separator: ","), $0.asset.path]
        }, empty: "No assets.")
    }
}

struct Stats: ParsableCommand {
    static let configuration = CommandConfiguration(commandName: "stats", abstract: "How many assets of each kind there are, how much they weigh, and how much of that is unused.")

    @OptionGroup var arguments: ScanArguments

    func run() throws {
        let kinds = try arguments.kinds()
        let counts = try arguments.analysis().counts.filter { kinds.isEmpty || kinds.contains($0.kind) }
        if arguments.json { return try printJSON(counts) }
        var rows = counts.map { [$0.kind.rawValue, String($0.assets), readableBytes($0.bytes), String($0.unused), readableBytes($0.unusedBytes), String($0.likelyUsed)] }
        if counts.count > 1 {
            rows.append(["total", String(counts.reduce(0) { $0 + $1.assets }), readableBytes(counts.reduce(0) { $0 + $1.bytes }), String(counts.reduce(0) { $0 + $1.unused }),
                         readableBytes(counts.reduce(0) { $0 + $1.unusedBytes }), String(counts.reduce(0) { $0 + $1.likelyUsed })])
        }
        printTable(["KIND", "ASSETS", "SIZE", "UNUSED", "UNUSED SIZE", "LIKELY USED"], rows, empty: "No assets.")
    }
}

struct CarCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "car",
        abstract: "What a compiled asset catalog (.car) holds, by name: the Assets.car of a built app, or one kept in the project.",
        discussion: "It is read with Apple's assetutil. Use it to see what an app ships, name by name."
    )

    @Argument(help: "The .car file.")
    var file: String

    @Flag(name: .long, help: "Print JSON.")
    var json = false

    func run() throws {
        let entries = try Car.entries(of: file)
        if json { return try printJSON(entries) }
        printTable(["NAME", "TYPE", "RENDITIONS", "SIZE"], entries.map { [$0.name, $0.type, String($0.renditions), readableBytes($0.bytes)] }, empty: "It holds no named asset.")
    }
}

// MARK: Act

struct Delete: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "delete",
        abstract: "Delete what a scan found, and take the files out of the Xcode project. Say what: a strategy, ids, or a plan.",
        discussion: """
            It scans again first and deletes only what is a finding now. Only the unused and stray strategies can delete; the others flag.
            --dry-run prints what would go and touches nothing. --plan takes the JSON that `scan --json` printed, so a person can review it first.
            Uncertain findings are left alone unless --include-uncertain says otherwise.
            Findings inside a git submodule are left alone unless --submodules, or --repository with its path, says otherwise.
            """
    )

    @OptionGroup var arguments: ScanArguments

    @Option(name: .long, help: ArgumentHelp("The id of a finding to delete; repeat it.", valueName: "id"))
    var id: [String] = []

    @Option(name: .long, help: ArgumentHelp("Delete the findings of this file: what `scan --json` printed, or a JSON list of ids.", valueName: "file"))
    var plan: String?

    @Flag(name: .long, help: "Also delete what is only probably unused.")
    var includeUncertain = false

    @Flag(name: .long, help: "Print what would be deleted and touch nothing.")
    var dryRun = false

    @Option(name: .long, help: ArgumentHelp("Move the files to this folder, keeping their paths, in place of deleting them.", valueName: "folder"))
    var moveTo: String?

    @Flag(name: .long, help: "Leave the Xcode projects as they are.")
    var keepProjectReferences = false

    @Flag(name: .long, help: "Also delete inside git submodules. Each is a repository of its own: the deletion is to be committed there.")
    var submodules = false

    @Flag(name: .long, help: "Delete though a submodule is not checked out and the references from it were not seen.")
    var allowMissingSubmodules = false

    func run() throws {
        var request = DeleteRequest()
        request.submodules = submodules
        request.allowMissingSubmodules = allowMissingSubmodules
        request.strategies = try arguments.strategies() ?? []
        request.ids = id
        if let plan { request.ids += try Analysis.planIDs(file: plan) }
        request.includeUncertain = includeUncertain
        request.dryRun = dryRun
        request.moveTo = moveTo
        request.keepProjectReferences = keepProjectReferences
        if request.strategies.isEmpty, request.ids.isEmpty, plan == nil {
            throw ValidationError("say what to delete: --strategy unused, --id <id>, or --plan <file>")
        }
        let report = try arguments.analysis().delete(request, kinds: try arguments.kinds())
        if arguments.json { return try printJSON(report) }
        let verb = dryRun ? "would delete" : (moveTo == nil ? "deleted" : "moved")
        var rows = report.removed.map { [verb, readableBytes($0.bytes), $0.id, ""] }
        rows += report.skipped.map { ["skipped", "-", $0.id, $0.reason] }
        printTable(["ACTION", "SIZE", "ID", "WHY"], rows, empty: "Nothing to delete.")
        if !rows.isEmpty { print("") }
        print("\(dryRun ? "Would free" : "Freed") \(readableBytes(report.bytes)) in \(plural(report.removed.count, "finding")).")
        for edit in report.projects {
            print("\(edit.project): \(plural(edit.removedObjects, "reference")) \(dryRun ? "would be removed" : "removed")")
        }
        for note in report.notes { print("note: \(note)") }
    }
}

// MARK: This tool

struct Strategies: ParsableCommand {
    static let configuration = CommandConfiguration(commandName: "strategies", abstract: "The strategies: what each finds, whether delete can act on it, whether it runs by default.")

    @Flag(name: .long, help: "Print JSON.")
    var json = false

    struct Row: Encodable {
        let name: String
        let summary: String
        let canDelete: Bool
        let isDefault: Bool
    }

    func run() throws {
        let rows = Strategy.allCases.map { Row(name: $0.rawValue, summary: $0.summary, canDelete: $0.canDelete, isDefault: $0.isDefault) }
        if json { return try printJSON(rows) }
        printTable(["STRATEGY", "DELETES", "DEFAULT", "FINDS"], rows.map { [$0.name, $0.canDelete ? "yes" : "no", $0.isDefault ? "yes" : "no", $0.summary] }, empty: "")
    }
}

struct KindsCommand: ParsableCommand {
    static let configuration = CommandConfiguration(commandName: "kinds", abstract: "The kinds of asset, and the file extensions and catalog types of each.")

    @Flag(name: .long, help: "Print JSON.")
    var json = false

    struct Row: Encodable {
        let kind: String
        let summary: String
        let extensions: [String]
        let catalogTypes: [String]
    }

    func run() throws {
        let rows = AssetKind.allCases.map { kind in
            Row(kind: kind.rawValue, summary: kind.summary, extensions: AssetKind.extensions(of: kind), catalogTypes: AssetKind.catalogTypes(of: kind))
        }
        if json { return try printJSON(rows) }
        printTable(["KIND", "WHAT", "TYPES"], rows.map { [$0.kind, $0.summary, ($0.catalogTypes + $0.extensions).joined(separator: " ")] }, empty: "")
    }
}

struct Doctor: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "doctor",
        abstract: "Check that a folder can be scanned: its projects can be read, its configuration is valid, assetutil is there. Exits 3 when not."
    )

    @Argument(help: "The folder of the project. Default: the current folder.")
    var folder = "."

    @Flag(name: .long, help: "Print JSON.")
    var json = false

    struct Line: Encodable {
        let check: String
        let ok: Bool
        let detail: String
    }

    func run() throws {
        var lines: [Line] = []
        var analysis: Analysis?
        do {
            analysis = try Analysis(folder: folder)
            lines.append(Line(check: "folder", ok: true, detail: "\(plural(analysis!.assets.count, "asset")) found"))
            lines.append(Line(check: "configuration", ok: true, detail: FileManager.default.fileExists(atPath: folder + "/" + Configuration.fileName)
                ? "\(Configuration.fileName) is valid" : "no \(Configuration.fileName); the defaults are used"))
        } catch let failure as Failure {
            lines.append(Line(check: failure.description.contains(Configuration.fileName) ? "configuration" : "folder", ok: false, detail: failure.description))
        }
        if let analysis {
            let unread = analysis.notes.filter { $0.contains("could not be read") }
            lines.append(Line(check: "projects", ok: unread.isEmpty, detail: unread.isEmpty
                ? (analysis.projectPaths.isEmpty ? "no Xcode project: every file counts as shipped, and unbundled finds nothing" : analysis.projectPaths.joined(separator: ", "))
                : unread.joined(separator: "; ")))
            if !analysis.submodules.isEmpty {
                let missing = analysis.missingSubmodules
                lines.append(Line(check: "submodules", ok: missing.isEmpty, detail: missing.isEmpty
                    ? analysis.submodules.joined(separator: ", ")
                    : "not checked out: \(missing.joined(separator: ", ")); what only they refer to looks unused"))
            }
            let cars = analysis.assets.filter { $0.asset.type == "car" }.count
            lines.append(Line(check: "assetutil", ok: Car.isAvailable || cars == 0, detail: Car.isAvailable
                ? Car.assetutil : "not at \(Car.assetutil); it is needed only to read .car files" + (cars > 0 ? ", and this folder has \(cars)" : "")))
        }
        if json { try printJSON(lines) } else {
            printTable(["CHECK", "OK", "DETAIL"], lines.map { [$0.check, $0.ok ? "yes" : "no", $0.detail] }, empty: "")
        }
        if lines.contains(where: { !$0.ok }) { throw ProblemsFound() }
    }
}

// MARK: Agents

struct Skill: ParsableCommand {
    static let configuration = CommandConfiguration(commandName: "skill", abstract: "Print the skill that tells an agent how to use this tool.")

    func run() throws {
        guard let binary = Bundle.main.executableURL?.resolvingSymlinksInPath() else {
            throw Failure("cannot tell where this command is installed")
        }
        let folder = binary.deletingLastPathComponent()
        let places = [
            "../share/xcode-assets/skills/xcode-assets/SKILL.md",  // Homebrew, make install
            "../../skills/xcode-assets/SKILL.md",                  // .build/release
            "../../../skills/xcode-assets/SKILL.md",               // .build/<arch>/release
        ]
        for place in places {
            let url = folder.appendingPathComponent(place).standardizedFileURL
            if let text = try? String(contentsOf: url, encoding: .utf8) {
                print(text, terminator: text.hasSuffix("\n") ? "" : "\n")
                return
            }
        }
        throw Failure("SKILL.md is not installed next to this command; it is in the repository under skills/xcode-assets")
    }
}
