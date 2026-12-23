import ArgumentParser
import Foundation
import XcodeAssetsCore

/// One tool of the MCP server. Each tool is one command of this program, run with --json:
/// what an agent gets over MCP is, byte for byte, what the command prints.
struct MCPTool {
    enum Place {
        /// An argument given by position.
        case argument
        /// `--name value`.
        case option(String)
        /// `--name value`, once for each item of a list.
        case repeated(String)
        /// `--name`, when true.
        case flag(String)
        /// A list that goes after `--`.
        case trailing
    }

    struct Parameter {
        let name: String
        let type: String
        let description: String
        let place: Place
        var required = false
    }

    let name: String
    let description: String
    /// The command and the words that always go with it.
    let command: [String]
    let parameters: [Parameter]
    /// Whether the tool only reads.
    var readOnly = true

    var schema: [String: Any] {
        var properties: [String: Any] = [:]
        for parameter in parameters {
            var property: [String: Any] = ["description": parameter.description]
            if parameter.type == "strings" {
                property["type"] = "array"
                property["items"] = ["type": "string"]
            } else {
                property["type"] = parameter.type
            }
            properties[parameter.name] = property
        }
        return ["type": "object", "properties": properties, "required": parameters.filter(\.required).map(\.name), "additionalProperties": false]
    }

    /// The words of the command for these arguments.
    func words(_ arguments: [String: Any]) throws -> [String] {
        for name in arguments.keys where !parameters.contains(where: { $0.name == name }) {
            throw Failure("\(self.name) has no parameter \(name); it has \(parameters.map(\.name).joined(separator: ", "))")
        }
        var words = command, trailing: [String] = []
        func text(_ value: Any, _ parameter: Parameter) throws -> String {
            if let text = value as? String { return text }
            if let number = value as? NSNumber, parameter.type == "number" || parameter.type == "integer" {
                return parameter.type == "integer" ? String(number.intValue) : String(number.doubleValue)
            }
            throw Failure("\(parameter.name) must be a \(parameter.type)")
        }
        func list(_ value: Any, _ parameter: Parameter) throws -> [String] {
            guard let items = value as? [String] else { throw Failure("\(parameter.name) must be a list of strings") }
            return items
        }
        // A value that starts with a dash, such as a negative longitude, would be read as another option.
        func pair(_ option: String, _ value: String) -> [String] {
            value.hasPrefix("-") && option.hasPrefix("--") ? [option + "=" + value] : [option, value]
        }
        for parameter in parameters {
            guard let value = arguments[parameter.name], !(value is NSNull) else {
                if parameter.required { throw Failure("\(name) needs \(parameter.name)") }
                continue
            }
            switch parameter.place {
            case .argument: words.append(try text(value, parameter))
            case .option(let option): words += pair(option, try text(value, parameter))
            case .repeated(let option): for item in try list(value, parameter) { words += pair(option, item) }
            case .flag(let flag):
                guard let on = value as? Bool else { throw Failure("\(parameter.name) must be true or false") }
                if on { words.append(flag) }
            case .trailing: trailing = try list(value, parameter)
            }
        }
        words.append("--json")
        if !trailing.isEmpty { words += ["--"] + trailing }
        return words
    }

    // MARK: The tools

    private static let folder = Parameter(name: "folder", type: "string", description: "The folder of the project. Default: the server's folder.", place: .argument)
    private static let scanning: [Parameter] = [
        folder,
        Parameter(name: "strategies", type: "strings", description: "The strategies to run: unused, stray, unbundled, duplicates, collisions, missing, broken, packed, large, or all. Default: all but large.", place: .repeated("--strategy")),
        Parameter(name: "kinds", type: "strings", description: "Only assets of these kinds: image, color, icon, audio, video, font, scene, model, shader, data, script, archive.", place: .repeated("--kind")),
        Parameter(name: "exclude", type: "strings", description: "Paths to leave out, as patterns with * and **.", place: .repeated("--exclude")),
        Parameter(name: "keep", type: "strings", description: "Assets to count as used, by path or name, as patterns.", place: .repeated("--keep")),
        Parameter(name: "repositories", type: "strings", description: "Only the findings in these repositories: the path of a git submodule, or . for the folder's own.", place: .repeated("--repository")),
        Parameter(name: "apps", type: "strings", description: "Built apps, frameworks or libraries to read as well: an asset their compiled code names is not unused. Give the built .app before deleting, when there is one.", place: .repeated("--app")),
        Parameter(name: "include_ignored", type: "boolean", description: "Read and judge what git ignores as well. By default it is left out, as what a build or a tool makes.", place: .flag("--include-ignored")),
        Parameter(name: "large_bytes", type: "integer", description: "The size from which the large strategy flags an asset. Default 1048576.", place: .option("--large-bytes")),
        Parameter(name: "config", type: "string", description: "The configuration file. Default: .xcode-assets.json in the folder.", place: .option("--config")),
    ]
    private static let strict = Parameter(name: "strict", type: "boolean", description: "Also report assets that only weak evidence (a name built at run time, a loose symbol) says are used, as uncertain.", place: .flag("--strict"))

    static let all: [MCPTool] = [
        MCPTool(name: "scan", description: """
            Run the strategies on a project and return what they find: unused assets, stray and broken catalog files, assets no target ships, duplicates, \
            name collisions, calls that load a missing asset, unused names packed in sprite sheets and .car files. Nothing is changed. \
            Each finding has an id, a confidence (certain or uncertain), a message and the evidence. The same folder gives the same answer.
            """, command: ["scan"], parameters: scanning + [strict]),
        MCPTool(name: "check", description: "A gate: a scan whose passed is false when a strategy finds more than it may. Every strategy may find nothing unless max gives it room.",
                command: ["check"], parameters: scanning + [strict,
            Parameter(name: "max", type: "strings", description: "How many findings a strategy may have, each strategy=count, such as unused=5.", place: .repeated("--max")),
        ]),
        MCPTool(name: "why", description: "Why one asset counts as used, likely-used or unused: every reference to it with file, line, kind and strength. Call it before deleting an uncertain finding, and to see what keeps an asset alive.",
                command: ["why"], parameters: [
            Parameter(name: "asset", type: "string", description: "The asset: its path, its name (hero) or its file name (hero.png).", place: .argument, required: true),
        ] + scanning),
        MCPTool(name: "list_assets", description: "Every asset of the project with kind, size, status (used, likely-used, unused), the count of references and the targets that ship it.",
                command: ["list"], parameters: scanning + [
            Parameter(name: "status", type: "string", description: "Only assets with this status: used, likely-used or unused.", place: .option("--status")),
            Parameter(name: "sort", type: "string", description: "path (default) or size, largest first.", place: .option("--sort")),
            Parameter(name: "top", type: "integer", description: "The most assets to return. 0: all.", place: .option("--top")),
        ]),
        MCPTool(name: "stats", description: "How many assets of each kind, how many bytes, and how much of that is unused.", command: ["stats"], parameters: scanning),
        MCPTool(name: "delete", description: """
            Delete findings of the unused and stray strategies and take the files out of the Xcode project. Give strategies, ids, or a plan. \
            It scans again and deletes only what is a finding now. Call it with dry_run first and show the person what would go. \
            Uncertain findings are left alone unless include_uncertain is true. Findings inside a git submodule are another repository's files: \
            they are left alone unless submodules is true or repositories names the submodule, and the person should agree to it first.
            """, command: ["delete"], parameters: scanning + [
            Parameter(name: "ids", type: "strings", description: "The ids of the findings to delete, as scan gave them.", place: .repeated("--id")),
            Parameter(name: "plan", type: "string", description: "Path of a file with what scan returned, or a JSON list of ids.", place: .option("--plan")),
            Parameter(name: "include_uncertain", type: "boolean", description: "Also delete what is only probably unused.", place: .flag("--include-uncertain")),
            Parameter(name: "dry_run", type: "boolean", description: "Return what would be deleted and touch nothing.", place: .flag("--dry-run")),
            Parameter(name: "move_to", type: "string", description: "Move the files to this folder, keeping their paths, in place of deleting them.", place: .option("--move-to")),
            Parameter(name: "submodules", type: "boolean", description: "Also delete inside git submodules; the deletion is then to be committed in each.", place: .flag("--submodules")),
            Parameter(name: "allow_missing_submodules", type: "boolean", description: "Delete though a submodule is not checked out and the references from it were not seen.", place: .flag("--allow-missing-submodules")),
            Parameter(name: "keep_project_references", type: "boolean", description: "Leave the Xcode projects as they are.", place: .flag("--keep-project-references")),
        ], readOnly: false),
        MCPTool(name: "car", description: "What a compiled asset catalog (.car) holds, by name: type, renditions and bytes. For the Assets.car of a built app, or a .car kept in a project.",
                command: ["car"], parameters: [Parameter(name: "file", type: "string", description: "Path of the .car file.", place: .argument, required: true)]),
        MCPTool(name: "list_strategies", description: "The strategies: what each finds, whether delete can act on it, whether it runs by default.", command: ["strategies"], parameters: []),
        MCPTool(name: "list_kinds", description: "The kinds of asset, with the file extensions and catalog types of each.", command: ["kinds"], parameters: []),
        MCPTool(name: "doctor", description: "Check that a folder can be scanned: projects readable, configuration valid, assetutil present. Run it first when something fails.",
                command: ["doctor"], parameters: [folder]),
    ]
}

/// The MCP server: JSON-RPC 2.0 over standard input and output, one message a line.
struct MCPServer {
    static let versions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]

    let program: String
    /// Seconds a tool call may take.
    let timeout: Double

    func serve() {
        while let line = readLine(strippingNewline: true) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }
            guard let message = (try? JSONSerialization.jsonObject(with: Data(trimmed.utf8))) as? [String: Any] else {
                send(["jsonrpc": "2.0", "id": NSNull(), "error": ["code": -32700, "message": "not a JSON object"]])
                continue
            }
            // A message without an id is a notification: nothing is sent back.
            guard let id = message["id"], !(id is NSNull) else { continue }
            guard let method = message["method"] as? String else { continue }  // an answer to nothing we asked
            do {
                send(["jsonrpc": "2.0", "id": id, "result": try answer(method, message["params"] as? [String: Any] ?? [:])])
            } catch let error as RPCError {
                send(["jsonrpc": "2.0", "id": id, "error": ["code": error.code, "message": error.message]])
            } catch {
                send(["jsonrpc": "2.0", "id": id, "error": ["code": -32603, "message": "\(error)"]])
            }
        }
    }

    struct RPCError: Error {
        let code: Int
        let message: String
    }

    func answer(_ method: String, _ parameters: [String: Any]) throws -> [String: Any] {
        switch method {
        case "initialize":
            let asked = parameters["protocolVersion"] as? String ?? ""
            return [
                "protocolVersion": MCPServer.versions.contains(asked) ? asked : MCPServer.versions[0],
                "capabilities": ["tools": ["listChanged": false]],
                "serverInfo": ["name": "xcode-assets", "title": "Xcode Assets", "version": XcodeAssetsVersion.number],
                "instructions": "Finds asset problems in an Xcode project and answers with JSON; the same folder gives the same answer. Start with scan. Use why before acting on an uncertain finding. delete changes files: call it with dry_run first, and only for what the person agreed to. check is a gate: read its passed field. doctor says why a scan cannot run.",
            ]
        case "ping":
            return [:]
        case "tools/list":
            return ["tools": MCPTool.all.map { tool -> [String: Any] in
                ["name": tool.name, "description": tool.description, "inputSchema": tool.schema,
                 "annotations": ["readOnlyHint": tool.readOnly, "openWorldHint": false]]
            }]
        case "tools/call":
            guard let name = parameters["name"] as? String, let tool = MCPTool.all.first(where: { $0.name == name }) else {
                throw RPCError(code: -32602, message: "unknown tool: \(parameters["name"] ?? "none"); tools/list names them")
            }
            return call(tool, parameters["arguments"] as? [String: Any] ?? [:])
        default:
            throw RPCError(code: -32601, message: "method not found: \(method)")
        }
    }

    func call(_ tool: MCPTool, _ arguments: [String: Any]) -> [String: Any] {
        func result(_ text: String, isError: Bool) -> [String: Any] {
            ["content": [["type": "text", "text": text]], "isError": isError]
        }
        do {
            let words = try tool.words(arguments)
            let output = try runProgram(program, words, limit: timeout)
            let result0 = (code: output.code, out: String(decoding: output.out, as: UTF8.self), err: output.err)
            // 0: done. 3: done, and the answer says a gate did not pass. Anything else: could not.
            if result0.code == 0 || result0.code == 3 { return result(result0.out.trimmingCharacters(in: .newlines), isError: false) }
            return result(result0.err.trimmingCharacters(in: .whitespacesAndNewlines), isError: true)
        } catch {
            return result("error: \((error as? Failure)?.description ?? "\(error)")", isError: true)
        }
    }

    func send(_ message: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: message, options: [.sortedKeys, .withoutEscapingSlashes]) else { return }
        FileHandle.standardOutput.write(data + Data("\n".utf8))
    }
}

struct MCP: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "mcp",
        abstract: "Serve this tool to an agent over the Model Context Protocol, on standard input and output.",
        discussion: """
            Each tool is one command of this program, run with --json, so an agent gets what the command prints.
              claude mcp add xcode-assets -- xcode-assets mcp
            --tools prints the tools and what they take, and serves nothing.
            """
    )

    @Flag(name: .long, help: "Print the tools as JSON and stop.")
    var tools = false

    @Option(name: .long, help: "Seconds one tool call may take before it is stopped.")
    var timeout: Double = 600

    func run() throws {
        guard let program = Bundle.main.executableURL?.resolvingSymlinksInPath().path else {
            throw Failure("cannot tell where this command is installed")
        }
        let server = MCPServer(program: program, timeout: timeout)
        if tools {
            let list = try server.answer("tools/list", [:])
            let data = try JSONSerialization.data(withJSONObject: list["tools"] ?? [], options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            print(String(decoding: data, as: UTF8.self))
            return
        }
        setvbuf(stdout, nil, _IOLBF, 0)
        server.serve()
    }
}
