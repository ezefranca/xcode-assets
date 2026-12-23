# Changelog

## 0.1.0 — 2026-12-23

First version. A command and an MCP server for agents and pipelines: the same folder gives the same output, byte for byte.

- Twelve kinds of asset: pictures and textures (loose, in asset catalogs, compressed), colours, icons, sounds and sound banks, films, fonts, scenes and models, machine learning models, shaders, data files, scripts, and compiled catalogs (`.car`).
- References are read from Swift, Objective-C, Objective-C++, C and C++ (string literals outside comments, joined literals, raw literals, format strings, generated asset symbols), storyboards and xibs, property lists, build settings, JSON, XML, sprite sheets, SpriteKit and SceneKit archives, and plain text.
- `scan` runs nine strategies: `unused`, `stray`, `unbundled`, `duplicates`, `collisions`, `missing`, `broken`, `packed` and `large`.
- `unused` follows references from the code outwards: an asset named only by an unused asset is unused too.
- Evidence is strong or weak. An asset that only a guess speaks for (a name built at run time, a loose symbol) is `likely-used`; `--strict` reports it as uncertain.
- Files that go together are used together: a CocosBuilder `.ccbi` and its `.ccb`, a Spine skeleton and its `.atlas`. A sheet packed from a folder when the app is built is not `missing`; a folder the project builds nothing of is not `unbundled`. Unity and Android projects in the folder, and the bundles of libraries, are not judged.
- Git submodules are known from `.gitmodules`: findings carry their `repository`, `--repository` keeps one, `delete` leaves submodules alone unless `--submodules`, and refuses while one is not checked out. What CocoaPods, Swift packages and Carthage fetched is read and never judged; a pod or package outside the folder is a note.
- What git ignores is left out, as what a build makes; `--include-ignored` reads it.
- `--app` reads the compiled code of a built app or library as evidence.
- `why` gives every reference to one asset, with file and line.
- `delete` removes `unused` and `stray` findings and takes their references out of the Xcode project. It scans again first, takes a strategy, ids or a reviewed plan, and has `--dry-run` and `--move-to`.
- `check` is a gate: it exits 3 when a strategy finds more than `--max` allows.
- `list`, `stats` and `car` show the assets, their weight by kind, and what a compiled catalog holds.
- `.xcode-assets.json` holds `exclude`, `keep`, `strategies` and `largeBytes`.
- `mcp` serves the same commands over the Model Context Protocol. Each tool returns what its command prints with `--json`.
- A skill and an agent for Claude Code, installable as a plugin; `xcode-assets skill` prints the skill.
- Every command takes `--json`. Exit codes: 0 done, 1 could not, 2 wrong arguments, 3 problems found.
- Installs with Homebrew (the repository is its own tap) or `make install`.
