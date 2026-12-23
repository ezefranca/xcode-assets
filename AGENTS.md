# Working on xcode-assets

A Swift package: `XcodeAssetsCore` does the work, `xcode-assets` is the command and the MCP server. macOS only.

```sh
swift build
swift test          # the core against the example and small folders made on the spot; the built command and every MCP tool
make demo           # draws assets/demo.gif again from the command's real output
```

## Where things are

| Path | What |
|---|---|
| `Sources/XcodeAssetsCore/Kinds.swift` | Every asset kind, extension, catalog type, skipped folder and convention. A new file type starts here |
| `Sources/XcodeAssetsCore/Tree.swift` | The walk of the folder, and the reading of asset catalogs |
| `Sources/XcodeAssetsCore/Project.swift` | What a `.xcodeproj` says: members, targets, build settings; and taking references out of it |
| `Sources/XcodeAssetsCore/CodeReaders.swift` | The readers of Swift and of the C family (Objective-C, Objective-C++, C, C++) |
| `Sources/XcodeAssetsCore/Readers.swift` | The readers of interface files, markup, data files and plain text; sprite sheets |
| `Sources/XcodeAssetsCore/Analysis.swift` | The assets, the matching of mentions to assets, and what is reached |
| `Sources/XcodeAssetsCore/Strategies.swift` | One function for each strategy |
| `Sources/XcodeAssetsCore/Delete.swift` | Deleting |
| `Sources/xcode-assets/MCP.swift` | The MCP tools. Each is one command run with `--json` |
| `Examples/Game` | A project with one of every problem. `ExampleTests.expected` lists them |
| `skills/xcode-assets/SKILL.md`, `agents/`, `.claude-plugin/` | What agents get |

## Rules of this repository

- **The same folder gives the same bytes.** Sort everything that comes from a dictionary, a set or the file system before it is printed or matched. No dates, no absolute paths, no random ids in any output. `testTheSameFolderGivesTheSameBytes` and `testScanPrintsTheSameBytesEveryTime` hold this.
- **When unsure, an asset is used.** A reader that cannot tell must lean towards a reference. A wrong "unused" deletes somebody's file; a wrong "used" costs a few bytes. Guesses are weak evidence, never strong.
- **Only `unused` and `stray` delete.** A new strategy flags unless deleting its findings needs no decision.
- **Nothing outside the scanned folder is read or changed.** Links are not followed. The exceptions are what the person names: `--config`, and `--app`, which is only read.
- **What a build makes is not evidence.** What git ignores is left out: a cache or a manifest names every asset, and would make every asset look used.
- **What others own is not judged.** What a dependency manager fetched is read and never a finding; a finding in a git submodule carries its `repository`, and `delete` leaves it unless told.
- **A new command gets an MCP tool**, a row in `testEachToolAnswersWithWhatItsCommandPrints`, and a line in the skill and the README.
- **A new strategy** gets a planted problem in `Examples/Game`, its id in `ExampleTests.expected`, and a row in the skill and the README (a test fails if they do not name it).
- The version is in `VERSION`, `XcodeAssetsVersion.number`, the formula's tag, `.claude-plugin/plugin.json` and the top of `CHANGELOG.md`; a test fails if they disagree.
- Run `swift test` before saying a change works.
