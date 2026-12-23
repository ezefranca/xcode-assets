---
name: xcode-assets
description: Find and remove asset problems in an Xcode project with the `xcode-assets` command (or its MCP server). Use when asked to find unused images, sounds, fonts, colours, videos, 3D scenes, shaders, data files or other resources; to clean up or shrink an app or a game; to find duplicate files, assets no target ships, broken or stray asset catalog files, name collisions, code that loads an asset that does not exist, or unused frames in a sprite sheet or names in a compiled catalog (.car); to explain why an asset counts as used; or to fail a pipeline when unused assets appear. Works on Swift, Objective-C, Objective-C++, C and C++ projects. Use it instead of grepping for file names. It deletes only what it is told to, and only unused and stray findings.
---

# xcode-assets

`xcode-assets` reads every asset of a project and every file that can refer to one, follows the references from the code outwards, and reports what nine strategies find. The same folder always gives the same output.

It judges files, not behaviour: an asset whose name only exists on a server looks unused. That is what `keep` is for, and why uncertain findings are yours to judge.

If `xcode-assets` is not found, install it:

```sh
brew tap ezefranca/xcode-assets https://github.com/ezefranca/xcode-assets
brew trust ezefranca/xcode-assets   # Homebrew asks this once for a tap that is not its own
brew install xcode-assets
```

## Rules

- Pass `--json` and parse it. Ids, paths and messages are stable between runs.
- Never delete without showing the person what would go. Run `delete … --dry-run` first, show the list and the bytes, and wait for a yes unless they already said to delete.
- Delete only `certain` findings by default. For an `uncertain` one, run `why`, open the lines it names, and decide; pass `--include-uncertain` only for those you checked or the person approved.
- Do not make a finding go away by adding it to `keep` or `exclude` unless the person agrees, or you can say what loads the asset (a remote configuration, a server, a plug-in).
- Read the `notes` of every scan. A submodule that is not checked out, pods that are not installed, or a pod or package outside the folder mean code was not read: say so, and do not delete until it is settled.
- A finding with a `repository` is in a git submodule: another repository. Deleting there needs the person's yes for that repository (`--submodules`, or `--repository <path>`), and is committed there first.
- When a built app is at hand, scan with `--app <Game.app>` before deleting: what the compiled code names is then counted.
- After a delete, build the project or run its tests when you can, and say that you did or did not.
- `unused` on a file that is documentation (a screenshot for a README) is true and may still be unwanted: read the path before proposing it.

## Scan

```sh
xcode-assets scan --json                      # the project in the current folder, the default strategies
xcode-assets scan App --strategy unused,duplicates --kind image --kind audio --json
xcode-assets scan --strict --json             # also assets that only a guess speaks for
xcode-assets scan --strategy all --json       # with `large` too
```

The answer has `summary` (assets, bytes, findings, `deletableBytes`, counts per strategy), `findings` and `notes` (what could not be read). Each finding:

| Field | Meaning |
|---|---|
| `id` | `strategy:path`; give it to `delete --id` |
| `strategy`, `confidence` | which strategy; `certain` or `uncertain` |
| `path`, `line`, `name`, `kind`, `bytes` | what it is about. For `missing`, the path and line are the code that asks |
| `message` | the reason, in a sentence |
| `deletable`, `files` | whether `delete` can act, and what it would remove |
| `related` | the other files or names: the duplicates, the colliding assets, the unused frames, the unused referrers |
| `evidence` | up to five references, each with `file`, `line`, `kind`, `strength`, `text` |

## The strategies

| Strategy | Finds | Delete? |
|---|---|---|
| `unused` | Assets nothing reaches from the code, interface files, property lists and build settings. An asset named only by an unused asset is unused too | yes |
| `stray` | Files inside a catalog set that its `Contents.json` does not name; Xcode leaves them out | yes |
| `unbundled` | Assets no target ships, though the project lists them or builds other files of their folder | flags |
| `duplicates` | Files with the same bytes | flags |
| `collisions` | Different assets that answer to one name in one target | flags |
| `missing` | Calls that load an asset by a name nothing has, with a hint when only capitals differ | flags |
| `broken` | Catalog sets that name a file that is not there, or have no readable `Contents.json` | flags |
| `packed` | Frames of a sprite sheet and names of a `.car` that nothing refers to | flags |
| `large` | Assets over `--large-bytes` (default 1 MB). Runs only when named | flags |

A flag needs a decision the tool will not make: which duplicate to keep, whether a missing asset should be added or the call removed. Make the fix yourself with the person.

## Strong and weak evidence

- **Strong**: the asset is named. A string literal with its name, file name or path; a generated symbol in a place that makes it an asset (`Image(.hero)`, `UIImage(resource: .hero)`, `ImageResource.hero`, `ACImageNameHero`); an attribute of a storyboard or xib; a value of a property list or a build setting; a line of a used data file; a `keep` pattern; a file the system loads by its name.
- **Weak**: a guess. A name built at run time whose fixed parts fit (`"ball_\(n)"`, `@"frame%02d.png"`, `"icon_" + name`; kinds `pattern` and `numbered`); the case of a Swift enum whose raw value is its name (`enum`); a name that differs only in capitals (`case`); a member such as `.title` or `Asset.heroBanner` that may or may not be the asset (`symbol`); a texture whose atlas is loaded (`atlas`).

An asset with strong evidence is `used`. With only weak evidence it is `likely-used`: left out of a scan unless `--strict`, and then reported as `uncertain`. Comments are not references.

```sh
xcode-assets why hero --json                              # by name
xcode-assets why Game/Resources/sounds/cheer.wav --json   # by path
```

`why` returns the status and every reference. Evidence with `fromUnused: true` comes from an asset that is unused itself.

## Delete

```sh
xcode-assets delete --strategy unused --strategy stray --dry-run --json   # what would go
xcode-assets delete --strategy unused --strategy stray --json             # do it
xcode-assets delete --id 'unused:App/Art/old.png' --id 'stray:…' --json
xcode-assets scan --strategy unused --json > plan.json                    # a person reviews or edits the plan…
xcode-assets delete --plan plan.json --json                               # …and exactly that is deleted
xcode-assets delete --strategy unused --move-to ../removed-assets --json  # move away in place of deleting
```

- Something must be named: a strategy, ids or a plan.
- It scans again first. An id that is no longer a finding is `skipped` with the reason; nothing is deleted on the word of an old scan.
- It removes the files, and the file references and build files that name them from every `.xcodeproj` in the folder. `--keep-project-references` leaves the projects alone.
- Findings in a git submodule are `skipped` unless `--submodules` or `--repository <path>` is given. A submodule that is not checked out makes a real delete fail (exit 1); `--allow-missing-submodules` is for when the person says that submodule holds no code that loads assets.
- What git ignores is left out of the scan, as what a build makes; the note says how many paths. Pass `--include-ignored` only when the person says an ignored file is written by hand and loads assets.
- What CocoaPods, Swift packages and Carthage fetched (`Pods/`, `.build/checkouts`, `Carthage/Checkouts`) is read and never reported or deleted. The report lists it under `dependencies`.
- The answer lists `removed`, `skipped`, `projects` and `bytes`. Read `skipped`.
- Nothing is put in the Trash. Deleted files come back with `git checkout` when the project is in git; say so, or use `--move-to` when it is not.

## Gate

```sh
xcode-assets check --strategy unused,missing,broken --json     # exit 3 and "passed": false when any is found
xcode-assets check --max unused=12 --max duplicates=3 --json   # room for what is there already
```

Exit 3 with `passed: false` means the gate did its job. Do not raise a `--max` to make it pass unless the person asked.

## Look

```sh
xcode-assets list --status unused --sort size --top 20 --json   # the assets, with status, references and targets
xcode-assets stats --json                                       # per kind: assets, bytes, unused
xcode-assets car Build/App.app/Assets.car --json                # what a compiled catalog holds, by name
xcode-assets kinds                                              # every kind and its extensions
xcode-assets strategies
xcode-assets doctor                                             # why a scan cannot run
```

## Configuration

`.xcode-assets.json` in the scanned folder; the command line adds to it.

```json
{
  "exclude": ["Generated/**", "Tools"],
  "keep": ["remote_*", "Resources/Levels/**"],
  "strategies": ["unused", "stray", "missing", "broken"],
  "largeBytes": 2097152
}
```

- `exclude`: paths not looked at, for assets or for references. Patterns take `*`, `**` and `?`; one without `/` matches a folder or file of that name anywhere.
- `keep`: assets that are used though nothing in the folder says so, by path or by name.
- `Pods`, `Carthage`, `DerivedData`, `build`, `node_modules`, `vendor`, `SourcePackages`, frameworks, built apps and hidden folders are never looked at.

## Exit codes

| Code | Meaning |
|---|---|
| 0 | Done |
| 1 | Could not: no such folder, a configuration that is not valid, a `.car` that cannot be read. The reason is on the error output |
| 2 | Wrong arguments |
| 3 | Problems found: `check` did not pass, or `doctor` found the folder cannot be scanned |

## As an MCP server

```sh
claude mcp add xcode-assets -- xcode-assets mcp
```

The tools are the commands, and answer with the same JSON: `scan`, `check`, `why`, `list_assets`, `stats`, `delete`, `car`, `list_strategies`, `list_kinds`, `doctor`. Only `delete` changes anything; call it with `dry_run` first. A gate that does not pass is a normal answer with `passed: false`; `isError` is only for exit codes 1 and 2.

## A usual session

1. `scan --json`. Tell the person the count and the bytes per strategy.
2. For what looks wrong or surprising, `why <asset>`. Open the file and line when the evidence is weak.
3. `delete --strategy unused --strategy stray --dry-run --json`; show what would go.
4. On a yes, `delete` without `--dry-run`. Report `removed`, `skipped` and the projects that were edited.
5. Build or test. Then go through the flags (`duplicates`, `collisions`, `missing`, `broken`, `unbundled`, `packed`) with the person, one by one.
6. For a pipeline, propose `check` with the strategies that are clean now.

## What it does not do

- It does not run the app. An asset whose name comes from a server, a database or user input looks unused: add it to `keep`.
- It reads text, not types. `Image(name)` with a name computed elsewhere is found only through the literal that holds the name. A literal that happens to equal an asset's name counts as a reference even if it is something else.
- Storyboards, xibs, `.strings` files and Core Data models are read for references and are not judged themselves. Unused localisation keys are not looked for.
- `unbundled` and the targets of an asset come from `.xcodeproj` files. In a Swift package, or a project made by another tool with no `.xcodeproj` on disk, every file counts as shipped.
- Exception sets of Xcode's synchronised folders are not read: a file excluded from a target there still counts as in it.
- A file of generated accessors (SwiftGen, R.swift) names every asset, so nothing looks unused. Exclude that file and scan with `--strict`; the accessors the code uses are then weak evidence.
- Game projects: a `.ccbi` and its `.ccb`, and a Spine skeleton and its `.atlas`, are used together (evidence kind `set`). A name such as `menu.png` with a folder `menu` in the tree is taken to be a sheet packed at build time, not `missing`. A folder the project builds nothing of is not judged by `unbundled`. The inside of a library's `.bundle` and of an Android project is not judged.
- Names that come from a server (live events, promotions, seasons) leave no trace in the folder. Before deleting in a game, ask which folders are filled that way and put them in `keep`.
- A Unity project is recognised and its assets are counted as used: Unity refers to them by an id. Other engines with their own asset table are not recognised; do not trust `unused` there.
- It does not rewrite code. Fixing a duplicate, a collision or a missing asset is an edit for you to make.
- It does not judge the inside of an asset: no image compression, no audio bit rates.
