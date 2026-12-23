<p align="center">
  <img src="assets/logo.svg" width="96" height="96" alt="xcode-assets logo">
</p>

<h1 align="center">xcode-assets</h1>

<p align="center">
  Lets agents and pipelines find the assets of an Xcode project that nothing uses, and eight other asset problems, then report them or delete them.<br>
  One Swift binary that is a command-line tool and an MCP server.
</p>

<p align="center">
  <a href="https://github.com/ezefranca/xcode-assets/actions/workflows/ci.yml"><img src="https://github.com/ezefranca/xcode-assets/actions/workflows/ci.yml/badge.svg?branch=main" alt="CI status"></a>
  <a href="https://github.com/ezefranca/xcode-assets/tags"><img src="https://img.shields.io/github/v/tag/ezefranca/xcode-assets?label=version" alt="Latest version"></a>
  <img src="https://img.shields.io/badge/macOS-13%2B-blue" alt="macOS 13 or later">
  <img src="https://img.shields.io/badge/Swift-5.10%2B-orange" alt="Swift 5.10 or later">
  <img src="https://img.shields.io/badge/MCP-server-purple" alt="MCP server">
  <img src="https://img.shields.io/badge/install-Homebrew-yellow" alt="Installs with Homebrew">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-green" alt="MIT license"></a>
</p>

---

<p align="center">
  <img src="assets/demo.gif" width="1116" alt="xcode-assets scanning a game project, explaining why a picture is unused, deleting the unused assets and their project references, then passing its own gate">
</p>

<p align="center"><sub>The project in the picture is <a href="Examples/Game">Examples/Game</a>: Swift, Objective-C, Objective-C++ and C++, with one of every problem planted in it.</sub></p>

## What it is, and what it is not

An app, and a game more than any, carries thousands of files that are not code: textures, sprite sheets, sounds, fonts, levels, shaders, models. Code is checked by a compiler. Assets are checked by nobody, so they pile up: pictures of screens that were removed, a sound replaced two years ago, a level file nothing loads that still keeps forty textures in the app.

`xcode-assets` reads every asset and every file that can refer to one, follows the references from the code outwards, and says what it found:

- **Every kind of asset**: pictures and compressed textures, colours, icons, sounds and sound banks, films, fonts, 3D scenes, skeletons, particles, tile maps, machine learning models, shaders, data files, scripts, and compiled catalogs (`.car`). Loose files, asset catalogs, sprite atlases and sprite sheets.
- **Every language of an Apple project**: Swift, Objective-C, Objective-C++, C and C++, plus storyboards, xibs, property lists, build settings, and the data files that name other files.
- **Nine strategies**, each a different problem: unused, stray, unbundled, duplicates, collisions, missing, broken, packed, large.
- **Report or delete**: every strategy flags; the two whose fix needs no decision can also delete, and take the files out of the Xcode project.

> [!IMPORTANT]
> **It reads files; it does not run the app.** An asset whose name comes from a server looks unused, and a text that happens to equal an asset's name looks like a use. So it shows its evidence for everything, separates what it knows from what it guesses, and deletes only what it is told to. [Limits](#limits) has the rest.

- **Deterministic.** The same folder gives the same output, byte for byte: sorted, no dates, no absolute paths. A finding has the same id on every run and on every Mac.
- **Made for agents.** Every command takes `--json`; exit codes say what happened; the MCP tools answer with exactly what the commands print. A skill, an agent and a plugin come with it.
- **It follows references, it does not grep.** A texture named only by a level file that nothing loads is unused, and so is the level file. Comments are not references.
- **It says how sure it is.** Evidence is strong (the asset is named) or weak (a name built at run time could come out as this one). Deleting acts on what is certain.
- **No runtime to install.** One native binary; no Ruby, no Node, no Python.

## Install

**Homebrew** (this repository is its own tap):

```sh
brew tap ezefranca/xcode-assets https://github.com/ezefranca/xcode-assets
brew trust ezefranca/xcode-assets   # Homebrew asks this once for a tap that is not its own
brew install xcode-assets
```

**From source:**

```sh
make install                      # to /usr/local/bin
make install PREFIX=$HOME/.local  # somewhere else
```

Reading `.car` files needs `assetutil`, which comes with Xcode's command line tools. Nothing else needs Xcode.

## A first session

```console
$ xcode-assets scan --strategy unused,missing
STRATEGY  SURE  KIND    SIZE    PATH                                     WHY
unused    yes   image   114 B   Design/mockup.png                        nothing refers to it
unused    yes   image   245 B   Game/Assets.xcassets/OldBanner.imageset  nothing refers to it
unused    yes   data    93 B    Game/Resources/old_levels.json           nothing refers to it
unused    yes   shader  46 B    Game/Resources/shaders/old.fsh           nothing refers to it
unused    yes   audio   3.0 kB  Game/Resources/sounds/unused_jingle.mp3  nothing refers to it
unused    yes   image   98 B    Game/Resources/table_retro.png           only unused assets refer to it: Game/Resources/old_levels.json
missing   yes   image   -       Game/App/MenuView.swift:12               the code asks for the image 'Trophy', and nothing in the scanned folder has that name
missing   yes   video   -       Game/App/MenuView.swift:21               the code asks for the resource 'intro.mp4', and nothing in the scanned folder has that name
missing   yes   audio   -       Game/Engine/Audio.cpp:7                  the code asks for the file 'Cheer.wav', and nothing in the scanned folder has that name; 'cheer.wav' differs only in capitals, which works in the simulator and fails on a device

9 findings in 33 assets (35.5 kB).
3.6 kB can go: xcode-assets delete --strategy unused --dry-run

$ xcode-assets why table_retro.png
Game/Resources/table_retro.png: unused, image, 98 B, 1 reference
targets: Game
STRENGTH  KIND      WHERE                                             TEXT
strong    filename  Game/Resources/old_levels.json:5 (unused itself)  table_retro.png

$ xcode-assets delete --strategy unused
ACTION   SIZE    ID                                              WHY
deleted  114 B   unused:Design/mockup.png
deleted  245 B   unused:Game/Assets.xcassets/OldBanner.imageset
deleted  93 B    unused:Game/Resources/old_levels.json
deleted  46 B    unused:Game/Resources/shaders/old.fsh
deleted  3.0 kB  unused:Game/Resources/sounds/unused_jingle.mp3
deleted  98 B    unused:Game/Resources/table_retro.png

Freed 3.6 kB in 6 findings.
Game.xcodeproj: 7 references removed
```

## Commands

| Command | What it does |
|---|---|
| `scan [folder]` | Runs the strategies and reports what they find. Changes nothing |
| `check [folder]` | A gate: a scan that exits 3 when a strategy finds more than it may |
| `why <asset> [folder]` | Every reference to one asset, with file, line and strength |
| `list [folder]` | Every asset: kind, size, status, references, the targets that ship it |
| `stats [folder]` | Assets and bytes of each kind, and how much of that is unused |
| `car <file.car>` | What a compiled asset catalog holds, by name |
| `delete [folder]` | Deletes `unused` and `stray` findings and their project references |
| `strategies`, `kinds` | The strategies; the kinds of asset with their extensions |
| `doctor [folder]` | Checks that a folder can be scanned. Exits 3 when it cannot |
| `mcp` | Serves all of the above to an agent over the Model Context Protocol |
| `skill` | Prints the skill that tells an agent how to use this tool |

The folder is the current one unless given. Every command takes `--json`; the scanning ones take `--strategy`, `--kind`, `--exclude`, `--keep`, `--large-bytes` and `--config`. `xcode-assets <command> --help` lists the rest.

### The strategies

| Strategy | Finds | `delete` |
|---|---|---|
| `unused` | Assets that nothing reaches: no code, interface file, property list, build setting or used asset refers to them | deletes |
| `stray` | Files inside an asset catalog set that its `Contents.json` does not name, so Xcode leaves them out | deletes |
| `unbundled` | Assets no target ships, though the project lists them or builds other files of their folder | flags |
| `duplicates` | Files with the same bytes under different names | flags |
| `collisions` | Different assets that answer to the same name in the same target; only one is loaded | flags |
| `missing` | Calls that load an asset by a name nothing in the folder has | flags |
| `broken` | Asset catalog sets that name a file that is not there, or have no readable `Contents.json` | flags |
| `packed` | Frames of a sprite sheet and names of a compiled catalog (`.car`) that nothing refers to | flags |
| `large` | Assets over a size limit (`--large-bytes`, 1 MB). Runs only when named | flags |

A scan runs all but `large`. `--strategy unused,missing` or `-s unused -s missing` picks; `--strategy all` is every one.

A strategy that only flags needs a decision the tool will not make for you: which of two duplicates stays and which references change, whether a missing picture should be added or the call removed.

### What counts as an asset

| Kind | What |
|---|---|
| `image` | `png jpg heic webp pdf svg gif` …, compressed textures (`pvr ktx astc pkm basis dds`, also wrapped as `.pvr.ccz`), image sets, symbol sets, texture sets, sprite atlases |
| `color` | Colour sets |
| `icon` | App icon sets, `.icon` files, brand assets, icon sets |
| `audio` | `mp3 wav caf m4a aac ogg flac mid` …, sound banks (`bank fsb bnk wem`), tracker music, haptic patterns (`ahap`) |
| `video` | `mp4 mov m4v` … |
| `font` | `ttf otf ttc woff`, bitmap fonts (`fnt`). A font is also found by the names inside the file |
| `scene` | `scn dae obj usdz gltf glb fbx sks reality`, tile maps (`tmx`), skeletons and animations (`skel riv lottie`), Cocos scene files |
| `model` | `mlmodel mlpackage mlmodelc tflite onnx`. A Core ML model is found by its generated class |
| `shader` | `fsh vsh glsl frag vert metallib spv` … |
| `data` | `json plist xml csv yaml txt`, databases, packs, certificates, data sets |
| `script` | `html css js lua` … |
| `archive` | Compiled asset catalogs (`car`) |

`xcode-assets kinds` prints every extension. `hero.png`, `hero@2x.png` and `hero@3x~ipad.png` are one asset. Data files and scripts count as assets only where a project or a Swift package ships them; a `package.json` at the top of a repository is not an asset.

### Where references are read

| Files | What is read |
|---|---|
| Swift | String literals outside comments, raw and multi-line ones too; interpolations as gaps (`"ball_\(n)"`); generated symbols (`Image(.hero)`, `UIImage(resource: .hero)`, `ImageResource.hero`); the class of a Core ML model |
| Objective-C, Objective-C++, C, C++ | `"…"`, `@"…"`, `L"…"`, `u8"…"`, `R"(…)"`; literals side by side joined as the compiler joins them; format strings (`@"frame%02d.png"`); `ACImageName…` and `ACColorName…`; `#import` and `#include` are not references |
| Storyboards, xibs | Every attribute; images that name a system catalog are left out |
| Property lists, JSON, `.xcstrings` | Every key and text, also in binary property lists |
| `.xcodeproj` | Build settings: the app icon, the accent colour, the Info.plist |
| SpriteKit and SceneKit files (`sks`, `scn`) | The texts of the archive |
| Sprite sheets | TexturePacker property lists and JSON, Spine and libGDX `.atlas` |
| XML, HTML, CSS, scripts, Markdown, YAML, `.strings`, `.xcconfig`, shaders, `mtl`, `tmx`, `fnt` … | Words and quoted texts that could be a name or a path |

A reference from an asset counts only when that asset is reached itself. That is the difference from searching for names: `old_levels.json` above names `table_retro.png`, and both are unused.

### Strong and weak evidence

| Evidence | Kinds | Means |
|---|---|---|
| strong | `name`, `filename`, `path`, `symbol`, `class`, `setting`, `convention`, `keep` | The asset is named: by a literal, a generated symbol where only an asset can stand, a build setting, a file the system loads by its name, or your configuration |
| weak | `pattern`, `numbered`, `enum`, `case`, `atlas`, `symbol` | A guess: a name that no file has while files with that name and an ending do (`prize.png` for `prize_01.png`); a name built at run time whose fixed parts fit (`"ball_\(n)"`, `"icon_" + name`), the case of a Swift enum whose raw value is its name, a name that differs only in capitals, a texture whose atlas is loaded, a member such as `.title` or `Asset.heroBanner` that may be the asset or something else |

An asset with strong evidence is `used`. With only weak evidence it is `likely-used`, and a scan leaves it alone. `--strict` reports those too, marked as not sure, for a person or an agent to judge:

```console
$ xcode-assets scan --strategy unused --strict --kind audio
STRATEGY  SURE  KIND   SIZE    PATH                                     WHY
unused    no    audio  2.5 kB  Game/Resources/sounds/cheer.wav          nothing names it; only a guess says it may be used (case 'sounds/Cheer.wav' in Game/Engine/Audio.cpp:7)
unused    yes   audio  3.0 kB  Game/Resources/sounds/unused_jingle.mp3  nothing refers to it

2 findings in 33 assets (35.5 kB).
3.0 kB can go: xcode-assets delete --strategy unused --dry-run
```

### Deleting

```sh
xcode-assets delete --strategy unused --strategy stray --dry-run   # what would go; nothing is touched
xcode-assets delete --strategy unused --strategy stray             # do it
xcode-assets delete --id 'unused:Game/Resources/shaders/old.fsh'   # one finding
xcode-assets delete --strategy unused --kind image                 # only pictures
xcode-assets delete --strategy unused --move-to ../removed-assets  # move away, keeping the paths
```

Reviewed first, by a person:

```sh
xcode-assets scan --strategy unused --json > plan.json   # read it, take lines out
xcode-assets delete --plan plan.json
```

- **Something has to be named**: a strategy, ids or a plan. There is no "delete everything".
- **It scans again first.** An id of an older scan that is not a finding now is skipped, with the reason. Nothing is deleted on the word of a file.
- **Only certain findings**, unless `--include-uncertain`.
- **The Xcode project follows.** The file references and build files of the deleted files are taken out of every `.xcodeproj` in the folder, object by object; the rest of the file keeps its bytes. `--keep-project-references` leaves the projects alone.
- **A git submodule is another repository.** Its findings are skipped unless `--submodules`, or `--repository <path>`, says to delete there; the report then says where to commit first. While a submodule is not checked out, a real delete is refused: the code that names an asset may be in it (`--allow-missing-submodules` overrides).
- Nothing goes to the Trash. In a git repository `git checkout` brings a file back; elsewhere use `--move-to`.

### Submodules, pods and packages

A project is seldom one repository. What the folder holds is told apart by who owns it:

| What | How it is known | What happens |
|---|---|---|
| Git submodules, nested ones too | `.gitmodules` (git is not run) | Scanned like the rest. Each finding says its `repository`; the report counts assets and findings for each; `--repository <path>` keeps one (`.` is the folder's own). One that is not checked out is a note, a `no` in `doctor`, and a refused delete |
| CocoaPods | `Pods/` | Read: its code can name your assets, and your code its. Never a finding, never deleted: `pod install` brings it back. A `Podfile.lock` without `Pods/` is a note |
| Swift packages | `Package.swift`; `.build/checkouts`, `SourcePackages/checkouts` | A local package is yours and is judged; every file in it counts as shipped. Checkouts are read and not judged |
| Carthage | `Carthage/Checkouts` | Read and not judged |
| Pods and packages kept in the folder | a `.podspec`, a `Package.swift` | Yours, judged; what ships is said by the manifest, so `unbundled` says nothing |
| What git ignores | `.gitignore` files, each for its own folder and below | Left out: it is what a build or a tool makes (a resource cache, generated accessors, packed sheets). Such files name every asset and would make everything look used. `--include-ignored` reads them |
| Pods and packages outside the folder | `:path => '../Shared'` in a Podfile, `.package(path:)`, a local package of the project | A note: their code was not read. Scan a folder that holds both |

### Checking against a build

```sh
xcode-assets scan --strategy unused --app build/Release-iphoneos/Game.app
```

`--app` reads the compiled code of a built app, a framework or a library as well. A file name in it (`engine_default.png`) is strong evidence, kind `binary`; a bare name is weak, since it may be a method; a format with no word in it (`%@_%@`) is nothing. This is how a name that only a library without source knows is seen. Each `unused` and `stray` finding then also carries `shippedBytes`: what its files take in that app, under their own name or in another size. The size of a source on disk is not its size in the app: a build compresses, scales and packs. Do it before deleting when a build is at hand.

### A gate

```sh
xcode-assets check --strategy unused,missing,broken        # exit 3 when any of them finds something
xcode-assets check --max unused=12 --max duplicates=3      # room for what is there today
```

### Configuration

`.xcode-assets.json` in the scanned folder. The command line adds to it.

```json
{
  "exclude": ["Generated/**", "Tools"],
  "keep": ["remote_*", "Resources/Levels/**"],
  "strategies": ["unused", "stray", "missing", "broken"],
  "largeBytes": 2097152
}
```

| Key | Meaning |
|---|---|
| `exclude` | Paths that are not looked at, neither for assets nor for references |
| `keep` | Assets that are used though nothing in the folder says so, by path or by name: what a server names, what a plug-in loads |
| `strategies` | The strategies a scan runs when none is named |
| `largeBytes` | The size from which `large` flags an asset |

Patterns take `*`, `**` and `?`. One without `/` matches a file or a folder of that name anywhere. `Pods`, `Carthage`, `DerivedData`, `build`, `node_modules`, `vendor`, `SourcePackages`, frameworks, built apps and hidden folders are never looked at. A key the tool does not know is an error, not a silence.

### Exit codes

| Code | Meaning |
|---|---|
| 0 | Done |
| 1 | Could not: no such folder, a configuration that is not valid, a `.car` that cannot be read |
| 2 | Wrong arguments |
| 3 | Problems found: `check` did not pass, or `doctor` found the folder cannot be scanned |

## For agents

### MCP server

The same binary is the server; there is nothing else to install or keep running.

```sh
claude mcp add xcode-assets -- xcode-assets mcp
```

For another client, the usual shape:

```json
{
  "mcpServers": {
    "xcode-assets": { "command": "xcode-assets", "args": ["mcp"] }
  }
}
```

| Tool | Command |
|---|---|
| `scan`, `check`, `why`, `stats`, `car`, `doctor` | the same |
| `list_assets`, `list_strategies`, `list_kinds` | `list`, `strategies`, `kinds` |
| `delete` | `delete` (with `dry_run`); the only tool that changes anything |

Each tool runs its command with `--json` and returns what it printed, so what an agent sees over MCP is what you see in a terminal; a test compares the two byte for byte. A gate that does not pass is a normal answer with `"passed": false`. `xcode-assets mcp --tools` prints the tools and their parameters.

### Skill, agent and plugin for Claude Code

`skills/xcode-assets/SKILL.md` tells an agent how to read a scan, when evidence is a guess, and the rules for deleting: show a dry run first, delete what is certain, judge the rest with `why`.

```sh
make install-skill            # copies it to ~/.claude/skills/xcode-assets
xcode-assets skill            # prints it, wherever the command is installed
```

The repository is also a Claude Code plugin with the skill, the MCP server and an `asset-cleaner` agent that audits a project and comes back with a plan:

```text
/plugin marketplace add ezefranca/xcode-assets
/plugin install xcode-assets@xcode-assets
```

[AGENTS.md](AGENTS.md) is for agents that work on this repository itself.

### Why an agent wants a deterministic tool here

The part of this job that is the same every time, the reading, the matching and the following of references, is done by code that gives the same answer every time. The part that needs judgement is handed over with what is needed to judge: the uncertain findings, each with the file and the line that makes it uncertain. An agent that greps for file names does the first part worse and cannot show its work for the second.

## In a pipeline

```yaml
- name: Assets
  run: |
    xcode-assets check --strategy unused,stray,missing,broken
    xcode-assets stats
```

## The example

`Examples/Game` is a small game project in four languages. Every strategy has something to find in it, and the tests hold a scan to exactly that list:

| Planted | Found by |
|---|---|
| An image set, a shader, a sound and a design file nothing names; a level file nothing loads and the table it names | `unused` |
| `chalk_old.png` left in an image set after a rename | `stray` |
| A jingle among the sounds the project builds, and in no target | `unbundled` |
| The chalk, once in the catalog and once loose | `duplicates` |
| `Logo` as an image set and as `Logo.png` | `collisions` |
| `Image("Trophy")`, `intro.mp4`, and `Cheer.wav` for `cheer.wav` | `missing` |
| An image set that names `spin.png`, which is gone | `broken` |
| A frame of the sprite sheet and a name of `Skins.car` nothing asks for | `packed` |
| Balls loaded as `"ball_\(n)"`, sparks as `@"spark_%d"` from an atlas | weak evidence: `likely-used` |

```sh
xcode-assets scan Examples/Game
```

## Limits

- It does not run the app. A name that comes from a server, a database or the user is not in the folder; put those assets in `keep`.
- It reads text, not types. A literal that equals an asset's name counts as a reference whatever it is for, so a picture called `title` is seldom reported. The other way round, a name put together from pieces that are each a variable leaves no trace.
- A file of generated accessors (SwiftGen, R.swift) names every asset, so with it nothing is unused. Put it in `exclude` and scan with `--strict`: the accessors the code really uses are then weak evidence, and the rest is reported.
- `missing` looks only at calls it knows load an asset (`UIImage(named:)`, `Image(_:)`, `imageNamed:`, `pathForResource:ofType:`, `SKTextureAtlas(named:)`, a C++ call whose argument is a media file name, and their like), and only in the app's own bundle.
- Storyboards, xibs, `.strings` files and Core Data models are read for references and are not judged themselves. Unused localisation keys are not looked for.
- Targets and `unbundled` come from `.xcodeproj` files. A Swift package, or a project made by another tool with no `.xcodeproj` on disk, has every file count as shipped. The exception sets of Xcode's synchronised folders are not read.
- A folder of which the project builds nothing is taken to be filled by other means (a build script, a download), so `unbundled` says nothing of it, and a file name with a folder of that name in the tree (`menu.png`, `art/menu/`) is taken to be a sheet packed when the app is built, so `missing` says nothing of it.
- Files that go together are used together: a CocosBuilder `.ccbi` and the `.ccb` it is published from, a Spine `.skel` or `.json` and its `.atlas`. What is inside a `.bundle` that comes with a library, and the assets of an Android project in the folder, are not judged.
- A name that comes from a server, or is put together from pieces that are each a variable, is in no file and in no binary. No check finds it; `keep` is where a person says so.
- It is for projects that Xcode builds. A Unity project is recognised and left to Unity, which refers to assets by an id and not by name; the same goes, without the recognition, for any engine that keeps its own table of assets.
- `delete` edits a `.xcodeproj` in Xcode's own text format. One in XML or JSON is left alone, with a note.
- `duplicates` compares bytes. The same picture saved twice with different compression is two files to it.
- It does not look inside an asset: no advice on compression, sizes of pictures or bit rates.
- Tested on macOS with Xcode 26.6, on the example and on a handful of real projects. Sprite sheets of other tools than the three named above are read as plain data files.

## Development

```sh
swift build
swift test
make demo      # draws assets/demo.gif again from the command's real output
```

- `Sources/XcodeAssetsCore` walks the folder, reads the files and judges; `Sources/xcode-assets` is the command and the MCP server.
- `Tests/XcodeAssetsCoreTests` checks every reader and every strategy, on the example and on small folders made on the spot. `Tests/CommandTests` runs the built command and checks arguments, output, exit codes, and that each MCP tool answers with what its command prints.
- GitHub Actions runs both on every push, then deletes for real on a copy of the example and asks Xcode to read the project that is left.
- The version lives in `VERSION`, `XcodeAssetsVersion.number`, the formula's tag, the plugin and the top entry of `CHANGELOG.md`; a test fails if they disagree.

## FengNiao, and why this goes further

[FengNiao](https://github.com/onevcat/FengNiao) by Wei Wang ([@onevcat](https://github.com/onevcat)) is the tool that showed a whole generation of iOS developers that unused pictures can be found from a terminal. `xcode-assets` starts from its idea: collect the names of the resources, collect the strings of the code, and what is in the first list and not in the second is unused. Its handling of generated asset symbols and of numbered names shaped the ones here. Thank you.

It was written for pictures and for people at a terminal. This was written for every asset an app or a game ships, and for agents and pipelines, and that changed most of it:

| | FengNiao | xcode-assets |
|---|---|---|
| Assets | Pictures, by a list of extensions | Twelve kinds: pictures, colours, icons, sounds, films, fonts, scenes, models, shaders, data, scripts, compiled catalogs |
| Languages | Swift, Objective-C, xib, storyboard, plist, pbxproj | Those, with C and C++ read as their own languages, plus JSON, binary property lists, SpriteKit and SceneKit files, sprite sheets, build settings and plain text |
| Reading code | Regular expressions over the whole file; a name in a comment counts | A reader for each language: comments are left out, literals side by side are joined, interpolations and format strings become patterns |
| What "unused" means | The name is in no file | Nothing reaches the asset from the code: an asset named only by unused assets is unused |
| Certainty | Used or not | Strong and weak evidence; what only a guess speaks for is reported apart, with the line |
| Other problems | — | Stray and broken catalog files, assets in no target, duplicates, collisions, missing assets, unused names in sprite sheets and `.car` files, size limits |
| Explaining | — | `why`: every reference to an asset, with file and line |
| Deleting | All that was found, after a question at the prompt | Named strategies, ids or a reviewed plan; a dry run; a new scan before anything goes |
| The Xcode project | Removes every line that holds the file's name | Removes the objects that refer to the file, found through the project's own structure |
| Output | Text for a person | Tables or JSON with stable ids; exit codes; a gate |
| Agents | — | MCP server, skill, agent, plugin |
| The same input | Not a promise it makes | The same bytes, on every run and every Mac |

## The family

Tools of the same shape, one for each thing Xcode keeps behind its windows: a native binary, `--json` on every command, and a skill for agents.

- [xcode-frameworks](https://github.com/ezefranca/xcode-frameworks) reads and sets how an Xcode project links and embeds its frameworks.
- [xcode-permissions](https://github.com/ezefranca/xcode-permissions) reads, checks and sets the permissions an Xcode project declares.
- [xcode-tools](https://github.com/ezefranca/xcode-tools) reaches what Xcode shows only in its windows.
- [xcode-instruments](https://github.com/ezefranca/xcode-instruments) records Instruments traces and reads them as numbers.
- [xcode-tests](https://github.com/ezefranca/xcode-tests) says which tests run, turns code coverage on and off, and reads what a run measured.

## License

MIT. See [LICENSE](LICENSE).
