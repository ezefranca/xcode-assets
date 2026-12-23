import XCTest
@testable import XcodeAssetsCore

/// The example project has one of every problem. These tests hold the scan to exactly those.
final class ExampleTests: FolderTestCase {
    var example: String { repository.appendingPathComponent("Examples/Game").path }

    static let expected = [
        "unused:Design/mockup.png",
        "unused:Game/Assets.xcassets/OldBanner.imageset",
        "unused:Game/Resources/old_levels.json",
        "unused:Game/Resources/shaders/old.fsh",
        "unused:Game/Resources/sounds/unused_jingle.mp3",
        "unused:Game/Resources/table_retro.png",
        "stray:Game/Assets.xcassets/Chalk.imageset/chalk_old.png",
        "unbundled:Game/Resources/sounds/unused_jingle.mp3",
        "duplicates:Game/Assets.xcassets/Chalk.imageset/chalk.png",
        "collisions:image:Logo",
        "missing:Game/App/MenuView.swift:12:Trophy",
        "missing:Game/App/MenuView.swift:21:intro",
        "missing:Game/Engine/Audio.cpp:7:sounds/Cheer.wav",
        "broken:Game/Assets.xcassets/Spin.imageset",
        "packed:Game/Resources/Skins.car",
        "packed:Game/Resources/sheet.plist",
    ]

    func testTheExampleHasExactlyItsPlantedProblems() throws {
        try XCTSkipUnless(Car.isAvailable, "assetutil is not on this Mac")
        let report = try Analysis(folder: example).report()
        XCTAssertEqual(report.findings.map(\.id), ExampleTests.expected)
        XCTAssertEqual(report.projects, ["Game.xcodeproj"])
        XCTAssertEqual(report.notes, [])
        XCTAssertEqual(report.summary.assets, 33)
        XCTAssertEqual(report.summary.strategies["unused"]?.findings, 6)
        // What delete would free: the six unused assets and the stray file, each counted once.
        XCTAssertEqual(report.summary.deletableBytes, report.findings.filter(\.deletable).reduce(0) { $0 + $1.bytes })
        XCTAssertEqual(report.findings.first { $0.id == "packed:Game/Resources/Skins.car" }?.related, ["silver"])
        XCTAssertEqual(report.findings.first { $0.id == "packed:Game/Resources/sheet.plist" }?.related, ["eight_ghost.png"])
    }

    func testTheSameFolderGivesTheSameBytes() throws {
        func bytes() throws -> Data {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let analysis = try Analysis(folder: example)
            return try encoder.encode(analysis.report(strategies: Strategy.allCases, strict: true)) + encoder.encode(analysis.assets)
        }
        let first = try bytes()
        for _ in 0..<3 { XCTAssertEqual(try bytes(), first) }
    }

    func testStrictAddsOnlyWhatAGuessSpeaksFor() throws {
        let analysis = try Analysis(folder: example)
        let uncertain = analysis.findings(strategies: [.unused], strict: true).filter { $0.confidence == "uncertain" }
        XCTAssertEqual(uncertain.map(\.path), ["Game/Assets.xcassets/Balls/ball_1.imageset", "Game/Assets.xcassets/Balls/ball_2.imageset",
                                               "Game/Resources/Sparks.atlas/spark_1.png", "Game/Resources/Sparks.atlas/spark_2.png", "Game/Resources/sounds/cheer.wav"])
        XCTAssertEqual(uncertain.first?.evidence.first, Evidence(file: "Game/App/MenuView.swift", line: 10, kind: "numbered", strength: "weak", text: "ball_*", fromUnused: nil))
        XCTAssertEqual(uncertain.last?.evidence.first?.kind, "case")
    }

    func testEveryLanguageOfTheExampleKeepsItsAssetsAlive() throws {
        let analysis = try Analysis(folder: example)
        func evidence(_ path: String) throws -> Evidence {
            try XCTUnwrap(try XCTUnwrap(analysis.assets.first { $0.asset.path == path }, path).evidence.first, path)
        }
        XCTAssertEqual(try evidence("Game/Assets.xcassets/Logo.imageset").file, "Game/App/MenuView.swift")                // Swift
        XCTAssertEqual(try evidence("Game/Assets.xcassets/Felt.colorset").kind, "symbol")                                // a generated Swift symbol
        XCTAssertEqual(try evidence("Game/Resources/cue.png").file, "Game/App/TableView.m")                              // Objective-C
        XCTAssertEqual(try evidence("Game/Assets.xcassets/Cushion.imageset").text, "cushion")                            // ACImageNameCushion
        XCTAssertEqual(try evidence("Game/Resources/shaders/felt.fsh").file, "Game/Engine/Renderer.mm")                  // Objective-C++
        XCTAssertEqual(try evidence("Game/Resources/sounds/pot.caf").file, "Game/Engine/Audio.cpp")                      // C++
        XCTAssertEqual(try evidence("Game/Resources/sounds/break.wav"), Evidence(file: "Game/Engine/Audio.hpp", line: 4, kind: "path", strength: "strong", text: "sounds/break.wav", fromUnused: nil))
        XCTAssertEqual(try evidence("Game/Assets.xcassets/Rack.imageset").file, "Game/Base.lproj/Main.storyboard")       // an interface file
        XCTAssertEqual(try evidence("Game/Assets.xcassets/Launch.imageset"), Evidence(file: "Game/Info.plist", line: 14, kind: "name", strength: "strong", text: "Launch", fromUnused: nil))
        XCTAssertEqual(try evidence("Game/Assets.xcassets/AppIcon.appiconset").text, "ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon")
        XCTAssertEqual(try evidence("Game/Assets.xcassets/AppIcon.appiconset").file, "Game.xcodeproj/project.pbxproj")
        XCTAssertEqual(try evidence("Game/Resources/table_classic.png").file, "Game/Resources/levels.json")              // a used data file
        XCTAssertEqual(try evidence("Game/Resources/remote_banner.png").kind, "keep")
        XCTAssertEqual(try evidence("Game/Info.plist").text, "INFOPLIST_FILE = Game/Info.plist")
    }

    func testProjectMembership() throws {
        let project = try XCTUnwrap(XcodeProject(root: URL(fileURLWithPath: example), path: "Game.xcodeproj"))
        XCTAssertEqual(project.targetNames, ["Game"])
        XCTAssertTrue(project.membership(of: "Game/Resources/cue.png") == (true, ["Game"]))
        XCTAssertTrue(project.membership(of: "Game/Resources/sounds/unused_jingle.mp3") == (true, []))
        XCTAssertTrue(project.membership(of: "Game/Assets.xcassets/Logo.imageset") == (true, ["Game"]))
        XCTAssertTrue(project.membership(of: "Game/Base.lproj/Main.storyboard") == (true, ["Game"]))
        XCTAssertTrue(project.membership(of: "Design/mockup.png") == (false, []))
        XCTAssertTrue(project.settings.contains { $0.key == "ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME" && $0.value == "AccentColor" })
    }

    func testCompiledCatalog() throws {
        try XCTSkipUnless(Car.isAvailable, "assetutil is not on this Mac")
        let entries = try Car.entries(of: example + "/Game/Resources/Skins.car")
        XCTAssertEqual(entries.map(\.name), ["gold", "silver"])
        XCTAssertEqual(entries.map(\.type), ["Image", "Image"])
        XCTAssertThrowsError(try Car.entries(of: example + "/nothing.car"))
        XCTAssertThrowsError(try Car.entries(of: example + "/Game/Resources/sheet.png"))
    }

    // MARK: Deleting

    func plist(_ url: URL) throws -> [String: Any] {
        try XCTUnwrap(try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil) as? [String: Any])
    }

    func testDryRunTouchesNothing() throws {
        let copy = try copyOfExample()
        let before = try FileManager.default.subpathsOfDirectory(atPath: copy.path).sorted()
        let project = try Data(contentsOf: copy.appendingPathComponent("Game.xcodeproj/project.pbxproj"))
        var request = DeleteRequest()
        request.strategies = [.unused, .stray]
        request.dryRun = true
        let report = try Analysis(folder: copy.path).delete(request)
        XCTAssertEqual(report.removed.map(\.id), Array(ExampleTests.expected[6...6] + ExampleTests.expected[0..<6]))
        XCTAssertEqual(report.projects, [ProjectEdit(project: "Game.xcodeproj", removedObjects: 7)])
        XCTAssertEqual(try FileManager.default.subpathsOfDirectory(atPath: copy.path).sorted(), before)
        XCTAssertEqual(try Data(contentsOf: copy.appendingPathComponent("Game.xcodeproj/project.pbxproj")), project)
    }

    func testDeleteRemovesTheFilesAndTheirReferences() throws {
        let copy = try copyOfExample()
        var request = DeleteRequest()
        request.strategies = [.unused, .stray]
        request.ids = ["unused:Game/Resources/sounds/cheer.wav", "duplicates:Game/Assets.xcassets/Chalk.imageset/chalk.png", "nothing"]
        let report = try Analysis(folder: copy.path).delete(request)
        XCTAssertEqual(report.removed.count, 7)
        XCTAssertEqual(report.skipped.map(\.id), ["unused:Game/Resources/sounds/cheer.wav", "nothing", "duplicates:Game/Assets.xcassets/Chalk.imageset/chalk.png"])
        XCTAssertTrue(report.skipped[2].reason.contains("only flags"))
        for path in ["Design/mockup.png", "Game/Assets.xcassets/OldBanner.imageset", "Game/Resources/table_retro.png", "Game/Assets.xcassets/Chalk.imageset/chalk_old.png"] {
            XCTAssertFalse(FileManager.default.fileExists(atPath: copy.appendingPathComponent(path).path), path)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: copy.appendingPathComponent("Game/Resources/sounds/cheer.wav").path))

        // The project is still one Xcode can read, and it names none of the deleted files.
        let url = copy.appendingPathComponent("Game.xcodeproj/project.pbxproj")
        let text = try String(contentsOf: url, encoding: .utf8)
        for name in ["table_retro.png", "old_levels.json", "old.fsh", "unused_jingle.mp3"] { XCTAssertFalse(text.contains(name), name) }
        XCTAssertTrue(text.contains("table_classic.png"))
        XCTAssertTrue(text.hasSuffix("}\n"))
        let objects = try XCTUnwrap(try plist(url)["objects"] as? [String: [String: Any]])
        for (id, object) in objects {
            for key in ["children", "files"] { for child in object[key] as? [String] ?? [] { XCTAssertNotNil(objects[child], "\(id) names \(child), which is gone") } }
            if let reference = object["fileRef"] as? String { XCTAssertNotNil(objects[reference], "\(id) builds a file that is gone") }
        }

        // What is left has no unused asset, and deleting again finds nothing to do.
        let after = try Analysis(folder: copy.path)
        XCTAssertEqual(after.findings(strategies: [.unused, .stray, .unbundled]).map(\.id), [])
        XCTAssertEqual(try after.delete(request).removed, [])
    }

    func testUncertainFindingsNeedToBeAskedFor() throws {
        let copy = try copyOfExample()
        var request = DeleteRequest()
        request.ids = ["unused:Game/Resources/sounds/cheer.wav"]
        request.includeUncertain = true
        request.keepProjectReferences = true
        let report = try Analysis(folder: copy.path).delete(request)
        XCTAssertEqual(report.removed.map(\.files), [["Game/Resources/sounds/cheer.wav"]])
        XCTAssertEqual(report.projects, [])
        XCTAssertTrue(try String(contentsOf: copy.appendingPathComponent("Game.xcodeproj/project.pbxproj"), encoding: .utf8).contains("cheer.wav"))
    }

    func testPlanAndMoveTo() throws {
        let copy = try copyOfExample()
        let encoder = JSONEncoder()
        let plan = folder.appendingPathComponent("plan.json")
        try encoder.encode(try Analysis(folder: copy.path).report(strategies: [.unused, .missing])).write(to: plan)
        // Between the plan and the delete, one of its assets came into use.
        try Data(#"let old = "OldBanner""#.utf8).write(to: copy.appendingPathComponent("Game/App/New.swift"))
        var request = DeleteRequest()
        request.ids = try Analysis.planIDs(file: plan.path)
        request.moveTo = folder.appendingPathComponent("removed").path
        let report = try Analysis(folder: copy.path).delete(request)
        XCTAssertEqual(report.removed.count, 5)
        XCTAssertTrue(report.skipped.contains { $0.id == "unused:Game/Assets.xcassets/OldBanner.imageset" && $0.reason.hasPrefix("not a finding of this scan") })
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("removed/Game/Resources/table_retro.png").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: copy.appendingPathComponent("Game/Assets.xcassets/OldBanner.imageset/banner.png").path))

        request.moveTo = copy.appendingPathComponent("Removed").path
        XCTAssertThrowsError(try Analysis(folder: copy.path).delete(request))
        XCTAssertThrowsError(try Analysis.planIDs(file: copy.appendingPathComponent("Game/Info.plist").path))
        var nothing = DeleteRequest()
        XCTAssertThrowsError(try Analysis(folder: copy.path).delete(nothing))
        nothing.strategies = [.missing]
        XCTAssertThrowsError(try Analysis(folder: copy.path).delete(nothing))
    }

    // MARK: The repository

    func testVersionIsTheSameEverywhere() throws {
        func read(_ path: String) throws -> String { try String(contentsOf: repository.appendingPathComponent(path), encoding: .utf8) }
        let version = try read("VERSION").trimmingCharacters(in: .whitespacesAndNewlines)
        XCTAssertEqual(XcodeAssetsVersion.number, version)
        XCTAssertTrue(try read("Formula/xcode-assets.rb").contains("tag: \"\(version)\""))
        XCTAssertTrue(try read("CHANGELOG.md").contains("## \(version) "))
        XCTAssertTrue(try read(".claude-plugin/plugin.json").contains("\"version\": \"\(version)\""))
    }

    func testTheSkillAndTheReadmeNameEveryStrategyAndCommand() throws {
        for path in ["skills/xcode-assets/SKILL.md", "README.md"] {
            let text = try String(contentsOf: repository.appendingPathComponent(path), encoding: .utf8)
            for strategy in Strategy.allCases { XCTAssertTrue(text.contains("`\(strategy.rawValue)`"), "\(path) does not name \(strategy.rawValue)") }
        }
    }
}
