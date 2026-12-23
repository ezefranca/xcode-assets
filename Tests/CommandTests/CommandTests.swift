import XCTest

/// Runs the built command on the example project and checks what it prints and how it exits.
final class CommandTests: XCTestCase {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    var folder: URL!
    let example = "Examples/Game"

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("xcode-assets-command-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    struct Result {
        let code: Int32
        let out: String
        let err: String
    }

    var binary: URL {
        // The test bundle sits next to the command it tests.
        Bundle(for: CommandTests.self).bundleURL.deletingLastPathComponent().appendingPathComponent("xcode-assets")
    }

    func run(_ arguments: String..., input: String? = nil) throws -> Result {
        let process = Process()
        process.executableURL = binary
        process.arguments = arguments
        process.currentDirectoryURL = root
        let out = Pipe(), err = Pipe(), stdin = Pipe()
        process.standardOutput = out
        process.standardError = err
        process.standardInput = stdin
        try process.run()
        if let input { stdin.fileHandleForWriting.write(Data(input.utf8)) }
        stdin.fileHandleForWriting.closeFile()
        let outData = out.fileHandleForReading.readDataToEndOfFile()
        let errData = err.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return Result(code: process.terminationStatus, out: String(decoding: outData, as: UTF8.self), err: String(decoding: errData, as: UTF8.self))
    }

    func json(_ text: String) throws -> Any { try JSONSerialization.jsonObject(with: Data(text.utf8)) }
    func object(_ text: String) throws -> [String: Any] { try XCTUnwrap(try json(text) as? [String: Any], "not a JSON object: \(text)") }
    func list(_ text: String) throws -> [[String: Any]] { try XCTUnwrap(try json(text) as? [[String: Any]], "not a JSON list: \(text)") }

    func copyOfExample() throws -> String {
        let copy = folder.appendingPathComponent("Game")
        try FileManager.default.copyItem(at: root.appendingPathComponent(example), to: copy)
        return copy.path
    }

    func session(_ messages: [[String: Any]]) throws -> [[String: Any]] {
        var input = ""
        for message in messages { input += String(decoding: try JSONSerialization.data(withJSONObject: message), as: UTF8.self) + "\n" }
        let result = try run("mcp", input: input)
        XCTAssertEqual(result.code, 0)
        XCTAssertEqual(result.err, "")
        return try result.out.split(separator: "\n").map { try XCTUnwrap(try json(String($0)) as? [String: Any]) }
    }

    func call(_ id: Int, _ name: String, _ arguments: [String: Any]) -> [String: Any] {
        ["jsonrpc": "2.0", "id": id, "method": "tools/call", "params": ["name": name, "arguments": arguments]]
    }

    func text(_ answer: [String: Any]) throws -> (String, Bool) {
        let result = try XCTUnwrap(answer["result"] as? [String: Any], "\(answer)")
        let content = try XCTUnwrap(result["content"] as? [[String: Any]])
        XCTAssertEqual(content.count, 1)
        return (try XCTUnwrap(content[0]["text"] as? String), try XCTUnwrap(result["isError"] as? Bool))
    }

    // MARK: Commands

    func testVersionAndHelp() throws {
        let version = try String(contentsOf: root.appendingPathComponent("VERSION"), encoding: .utf8)
        XCTAssertEqual(try run("--version").out, version)
        let help = try run("--help")
        XCTAssertEqual(help.code, 0)
        for command in ["scan", "check", "why", "list", "stats", "car", "delete", "strategies", "kinds", "doctor", "mcp", "skill"] {
            XCTAssertTrue(help.out.contains("  \(command) "), command)
        }
    }

    func testScanPrintsTheSameBytesEveryTime() throws {
        let first = try run("scan", example, "--strategy", "all", "--strict", "--json")
        XCTAssertEqual(first.code, 0)
        XCTAssertEqual(first.err, "")
        XCTAssertEqual(try run("scan", example, "--strategy", "all", "--strict", "--json").out, first.out)
        let report = try object(first.out)
        XCTAssertEqual(report["root"] as? String, example)
        XCTAssertNil(report["passed"])
        // No path of this Mac is in the output: it is the same on every Mac.
        XCTAssertFalse(first.out.contains(root.path))
        let table = try run("scan", example)
        XCTAssertEqual(table.out, try run("scan", example).out)
        XCTAssertTrue(table.out.hasPrefix("STRATEGY    SURE  KIND"))
        XCTAssertTrue(table.out.contains("\n16 findings in 33 assets (35.5 kB).\n3.7 kB can go: xcode-assets delete --strategy unused --strategy stray --dry-run\n"))
    }

    func testScanTakesStrategiesAndKinds() throws {
        let unused = try object(try run("scan", example, "-s", "unused,stray", "--json").out)
        XCTAssertEqual(unused["strategies"] as? [String], ["unused", "stray"])
        XCTAssertEqual((unused["findings"] as? [[String: Any]])?.count, 7)
        let audio = try object(try run("scan", example, "--kind", "audio", "--json").out)
        XCTAssertEqual((audio["findings"] as? [[String: Any]])?.compactMap { $0["id"] as? String },
                       ["unused:Game/Resources/sounds/unused_jingle.mp3", "unbundled:Game/Resources/sounds/unused_jingle.mp3", "missing:Game/Engine/Audio.cpp:7:sounds/Cheer.wav"])
        let kept = try object(try run("scan", example, "-s", "unused", "--keep", "old_*", "--exclude", "Design", "--json").out)
        XCTAssertEqual((kept["findings"] as? [[String: Any]])?.compactMap { $0["path"] as? String },
                       ["Game/Assets.xcassets/OldBanner.imageset", "Game/Resources/shaders/old.fsh", "Game/Resources/sounds/unused_jingle.mp3"])
        let large = try run("scan", example, "-s", "large", "--large-bytes", "10000")
        XCTAssertTrue(large.out.contains("Game/Resources/Skins.car"))
    }

    func testExitCodes() throws {
        XCTAssertEqual(try run("scan", "no/such/folder").code, 1)
        XCTAssertEqual(try run("scan", "no/such/folder").err, "error: no such folder: no/such/folder\n")
        XCTAssertEqual(try run("scan", example, "--strategy", "everything").code, 2)
        XCTAssertEqual(try run("scan", example, "--kind", "smell").code, 2)
        XCTAssertEqual(try run("why", "nothing-of-that-name", example).code, 1)
        XCTAssertEqual(try run("delete", example).code, 2)
        XCTAssertEqual(try run("delete", example, "--strategy", "missing").code, 1)
        XCTAssertEqual(try run("car", "no.car").code, 1)
        XCTAssertEqual(try run("nothing").code, 2)
    }

    func testCheckIsAGate() throws {
        let failing = try run("check", example, "--json")
        XCTAssertEqual(failing.code, 3)
        XCTAssertEqual(try object(failing.out)["passed"] as? Bool, false)
        let room = try run("check", example, "-s", "unused,stray", "--max", "unused=6", "--max", "stray=1", "--json")
        XCTAssertEqual(room.code, 0)
        let report = try object(room.out)
        XCTAssertEqual(report["passed"] as? Bool, true)
        XCTAssertEqual(report["limits"] as? [String: Int], ["unused": 6, "stray": 1])
        let tight = try run("check", example, "-s", "unused", "--max", "unused=5")
        XCTAssertEqual(tight.code, 3)
        XCTAssertTrue(tight.out.hasSuffix("over: unused has 6, the limit is 5\nnot passed\n"))
        XCTAssertEqual(try run("check", example, "--max", "unused").code, 2)
        let clean = try run("check", example, "-s", "large")
        XCTAssertEqual(clean.code, 0)
        XCTAssertEqual(clean.out, "No findings in 33 assets (35.5 kB).\npassed\n")
    }

    func testWhyListAndStats() throws {
        let why = try run("why", "cue", example)
        XCTAssertEqual(why.out, """
            Game/Resources/cue.png: used, image, 153 B, 1 reference
            targets: Game
            STRENGTH  KIND  WHERE                   TEXT
            strong    name  Game/App/TableView.m:7  cue

            """)
        XCTAssertEqual(try list(try run("why", "Game/Resources/cue@2x.png", example, "--json").out).count, 1)
        let retro = try run("why", "table_retro.png", example)
        XCTAssertTrue(retro.out.contains("Game/Resources/old_levels.json:5 (unused itself)"))
        // Logo is two assets: an image set and a loose file.
        XCTAssertEqual(try list(try run("why", "Logo", example, "--json").out).count, 2)

        let unused = try list(try run("list", example, "--status", "unused", "--sort", "size", "--top", "2", "--json").out)
        XCTAssertEqual(unused.compactMap { ($0["asset"] as? [String: Any])?["path"] as? String },
                       ["Game/Resources/sounds/unused_jingle.mp3", "Game/Assets.xcassets/OldBanner.imageset"])
        XCTAssertEqual(try run("list", example, "--status", "gone").code, 2)

        let stats = try list(try run("stats", example, "--json").out)
        XCTAssertEqual(stats.compactMap { $0["kind"] as? String }, ["image", "color", "icon", "audio", "shader", "data", "archive"])
        XCTAssertEqual(stats.first?["unused"] as? Int, 3)
        XCTAssertTrue(try run("stats", example).out.hasSuffix("total    33      35.5 kB  6       3.6 kB       5\n"))
    }

    func testDelete() throws {
        let copy = try copyOfExample()
        let dry = try object(try run("delete", copy, "-s", "unused", "--dry-run", "--json").out)
        XCTAssertEqual(dry["dryRun"] as? Bool, true)
        XCTAssertEqual((dry["removed"] as? [[String: Any]])?.count, 6)
        XCTAssertTrue(FileManager.default.fileExists(atPath: copy + "/Design/mockup.png"))

        let plan = folder.appendingPathComponent("plan.json").path
        try Data(try run("scan", copy, "-s", "unused,stray", "--json").out.utf8).write(to: URL(fileURLWithPath: plan))
        let done = try run("delete", copy, "--plan", plan)
        XCTAssertEqual(done.code, 0)
        XCTAssertTrue(done.out.hasSuffix("Freed 3.7 kB in 7 findings.\nGame.xcodeproj: 7 references removed\n"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: copy + "/Design/mockup.png"))
        XCTAssertEqual(try run("check", copy, "-s", "unused,stray,unbundled").code, 0)
        // The same plan again: nothing of it is a finding any more.
        let again = try object(try run("delete", copy, "--plan", plan, "--json").out)
        XCTAssertEqual((again["removed"] as? [[String: Any]])?.count, 0)
        XCTAssertEqual((again["skipped"] as? [[String: Any]])?.count, 7)
    }

    func testListsOfTheToolItself() throws {
        let strategies = try list(try run("strategies", "--json").out)
        XCTAssertEqual(strategies.compactMap { $0["name"] as? String }, ["unused", "stray", "unbundled", "duplicates", "collisions", "missing", "broken", "packed", "large"])
        XCTAssertEqual(strategies.filter { $0["canDelete"] as? Bool == true }.compactMap { $0["name"] as? String }, ["unused", "stray"])
        let kinds = try list(try run("kinds", "--json").out)
        XCTAssertEqual(kinds.count, 12)
        XCTAssertTrue((kinds.first { $0["kind"] as? String == "audio" }?["extensions"] as? [String] ?? []).contains("caf"))
        let doctor = try run("doctor", example)
        XCTAssertEqual(doctor.code, 0, doctor.out)
        XCTAssertTrue(doctor.out.contains("projects       yes  Game.xcodeproj"))
        let car = try run("car", example + "/Game/Resources/Skins.car")
        XCTAssertEqual(car.out, "NAME    TYPE   RENDITIONS  SIZE\ngold    Image  1           330 B\nsilver  Image  1           330 B\n")
        let skill = try run("skill")
        XCTAssertEqual(skill.out, try String(contentsOf: root.appendingPathComponent("skills/xcode-assets/SKILL.md"), encoding: .utf8))
    }

    func testDoctorSaysWhatIsWrong() throws {
        let copy = try copyOfExample()
        try Data("not a project".utf8).write(to: URL(fileURLWithPath: copy + "/Game.xcodeproj/project.pbxproj"))
        let broken = try run("doctor", copy, "--json")
        XCTAssertEqual(broken.code, 3)
        XCTAssertEqual(try list(broken.out).first { $0["check"] as? String == "projects" }?["ok"] as? Bool, false)
        try Data("{\"nope\": 1}".utf8).write(to: URL(fileURLWithPath: copy + "/.xcode-assets.json"))
        let config = try run("doctor", copy)
        XCTAssertEqual(config.code, 3)
        XCTAssertTrue(config.out.contains("configuration  no  .xcode-assets.json: unknown key nope"))
    }

    // MARK: MCP

    func testServerSpeaksTheProtocol() throws {
        let answers = try session([
            ["jsonrpc": "2.0", "id": 1, "method": "initialize", "params": ["protocolVersion": "2025-06-18"]],
            ["jsonrpc": "2.0", "method": "notifications/initialized"],
            ["jsonrpc": "2.0", "id": 2, "method": "ping"],
            ["jsonrpc": "2.0", "id": 3, "method": "tools/list"],
            ["jsonrpc": "2.0", "id": 4, "method": "nothing/here"],
            call(5, "nothing", [:]),
        ])
        XCTAssertEqual(answers.count, 5)
        let first = try XCTUnwrap(answers[0]["result"] as? [String: Any])
        XCTAssertEqual(first["protocolVersion"] as? String, "2025-06-18")
        XCTAssertEqual((first["serverInfo"] as? [String: Any])?["name"] as? String, "xcode-assets")
        let tools = try XCTUnwrap((answers[2]["result"] as? [String: Any])?["tools"] as? [[String: Any]])
        XCTAssertEqual(tools.compactMap { $0["name"] as? String }, ["scan", "check", "why", "list_assets", "stats", "delete", "car", "list_strategies", "list_kinds", "doctor"])
        // Only delete changes anything.
        XCTAssertEqual(tools.filter { ($0["annotations"] as? [String: Any])?["readOnlyHint"] as? Bool == false }.compactMap { $0["name"] as? String }, ["delete"])
        XCTAssertEqual((answers[3]["error"] as? [String: Any])?["code"] as? Int, -32601)
        XCTAssertEqual((answers[4]["error"] as? [String: Any])?["code"] as? Int, -32602)
        XCTAssertEqual(try run("mcp", "--tools").code, 0)
    }

    func testEachToolAnswersWithWhatItsCommandPrints() throws {
        let car = example + "/Game/Resources/Skins.car"
        let pairs: [(String, [String: Any], [String])] = [
            ("scan", ["folder": example], ["scan", example]),
            ("scan", ["folder": example, "strategies": ["unused", "large"], "kinds": ["image"], "strict": true, "large_bytes": 100, "exclude": ["Design"], "keep": ["old_*"]],
             ["scan", example, "--strategy", "unused", "--strategy", "large", "--kind", "image", "--strict", "--large-bytes", "100", "--exclude", "Design", "--keep", "old_*"]),
            ("check", ["folder": example, "strategies": ["unused"], "max": ["unused=6"]], ["check", example, "-s", "unused", "--max", "unused=6"]),
            ("check", ["folder": example], ["check", example]),
            ("why", ["asset": "Logo", "folder": example], ["why", "Logo", example]),
            ("list_assets", ["folder": example, "status": "unused", "sort": "size", "top": 3], ["list", example, "--status", "unused", "--sort", "size", "--top", "3"]),
            ("stats", ["folder": example], ["stats", example]),
            ("delete", ["folder": example, "strategies": ["unused"], "dry_run": true], ["delete", example, "-s", "unused", "--dry-run"]),
            ("car", ["file": car], ["car", car]),
            ("list_strategies", [:], ["strategies"]),
            ("list_kinds", [:], ["kinds"]),
            ("doctor", ["folder": example], ["doctor", example]),
        ]
        let answers = try session(pairs.enumerated().map { call($0.offset + 1, $0.element.0, $0.element.1) })
        XCTAssertEqual(answers.count, pairs.count)
        for (answer, pair) in zip(answers, pairs) {
            let (said, isError) = try text(answer)
            XCTAssertFalse(isError, "\(pair.0): \(said)")
            let process = Process()
            process.executableURL = binary
            process.arguments = pair.2 + ["--json"]
            process.currentDirectoryURL = root
            let out = Pipe()
            process.standardOutput = out
            try process.run()
            let printed = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            process.waitUntilExit()
            XCTAssertEqual(said + "\n", printed, pair.0)
        }
    }

    func testToolErrors() throws {
        let answers = try session([
            call(1, "scan", ["folder": "no/such/folder"]),
            call(2, "scan", ["folder": example, "colour": true]),
            call(3, "why", ["folder": example]),
            call(4, "delete", ["folder": example]),
            call(5, "check", ["folder": example]),
        ])
        XCTAssertEqual(try text(answers[0]).0, "error: no such folder: no/such/folder")
        XCTAssertTrue(try text(answers[0]).1)
        XCTAssertTrue(try text(answers[1]).0.contains("scan has no parameter colour"))
        XCTAssertTrue(try text(answers[2]).0.contains("why needs asset"))
        XCTAssertTrue(try text(answers[3]).1)
        // A gate that does not pass is an answer, not an error.
        XCTAssertFalse(try text(answers[4]).1)
        XCTAssertEqual(try object(try text(answers[4]).0)["passed"] as? Bool, false)
    }
}
