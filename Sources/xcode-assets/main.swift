import ArgumentParser
import Foundation
import XcodeAssetsCore

struct XcodeAssets: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "xcode-assets",
        abstract: "Find the assets of an Xcode project that nothing uses, and eight other asset problems; report them or delete them.",
        discussion: """
            It reads every asset (pictures, colours, sounds, films, fonts, scenes, models, shaders, data, scripts, compiled catalogs) and every \
            file that can refer to one (Swift, Objective-C, Objective-C++, C, C++, interface files, property lists, build settings, data files), \
            and follows the references from the code outwards.
            The same folder gives the same output, byte for byte. Nothing is deleted unless `delete` is told what.
            Every command takes --json. `mcp` serves the same commands to an agent.
            Exit codes: 0 done, 1 could not, 2 wrong arguments, 3 problems found (check, doctor).
            """,
        version: XcodeAssetsVersion.number,
        groupedSubcommands: [
            CommandGroup(name: "Find", subcommands: [Scan.self, Check.self, Why.self]),
            CommandGroup(name: "Look", subcommands: [List.self, Stats.self, CarCommand.self]),
            CommandGroup(name: "Act", subcommands: [Delete.self]),
            CommandGroup(name: "This tool", subcommands: [Strategies.self, KindsCommand.self, Doctor.self]),
            CommandGroup(name: "Agents", subcommands: [MCP.self, Skill.self]),
        ]
    )
}

func fail(_ message: String, code: Int32) -> Never {
    if !message.isEmpty { FileHandle.standardError.write(Data((message + "\n").utf8)) }
    exit(code)
}

do {
    var command = try XcodeAssets.parseAsRoot()
    try command.run()
} catch is ProblemsFound {
    exit(3)
} catch let failure as Failure {
    fail("error: \(failure.description)", code: 1)
} catch {
    let code = XcodeAssets.exitCode(for: error)
    let message = XcodeAssets.fullMessage(for: error)
    if code == .success {
        print(message)
        exit(0)
    }
    fail(message, code: code == .validationFailure ? 2 : code.rawValue)
}
