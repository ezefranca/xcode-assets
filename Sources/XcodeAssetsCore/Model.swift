import Foundation

/// One way of finding a problem with the assets of a project.
public enum Strategy: String, Codable, CaseIterable, Sendable {
    case unused, stray, unbundled, duplicates, collisions, missing, broken, packed, large

    public var summary: String {
        switch self {
        case .unused: return "Assets that nothing reaches: no code, interface file, property list, build setting or used asset refers to them"
        case .stray: return "Files inside an asset catalog set that its Contents.json does not name, so Xcode leaves them out"
        case .unbundled: return "Assets on disk that no target of the project ships"
        case .duplicates: return "Files with the same bytes under different names"
        case .collisions: return "Different assets that answer to the same name in the same target"
        case .missing: return "Calls that load an asset by a name nothing in the folder has"
        case .broken: return "Asset catalog sets that name a file that is not there, or have no readable Contents.json"
        case .packed: return "Names inside a sprite sheet or a compiled catalog (.car) that nothing refers to"
        case .large: return "Assets over a size limit"
        }
    }

    /// Whether `delete` can act on what the strategy finds. The others only flag: fixing them takes a decision.
    public var canDelete: Bool { self == .unused || self == .stray }
    /// Whether a scan runs it when no strategy is named.
    public var isDefault: Bool { self != .large }

    public static var defaults: [Strategy] { allCases.filter(\.isDefault) }

    public static func parse(_ names: [String]) throws -> [Strategy] {
        var result: [Strategy] = []
        for name in names.flatMap({ $0.split(separator: ",").map { String($0).trimmingCharacters(in: .whitespaces) } }) {
            if name == "all" { return allCases }
            guard let strategy = Strategy(rawValue: name) else {
                throw Failure("no strategy '\(name)'; they are \(allCases.map(\.rawValue).joined(separator: ", ")), and all")
            }
            if !result.contains(strategy) { result.append(strategy) }
        }
        return allCases.filter(result.contains)
    }
}

public struct Asset: Codable, Equatable {
    /// Where it is, from the scanned folder. For a set of an asset catalog, the set's folder; for a picture with several scales, the first file.
    public let path: String
    /// The name code asks for.
    public let name: String
    public let kind: AssetKind
    /// The extension, or the catalog type: `png`, `imageset`.
    public let type: String
    public let bytes: Int
    /// Everything that is this asset on disk.
    public let files: [String]
    public var catalog: String?
    /// The targets that ship it. Empty when no project names it, and when there is no project.
    public var targets: [String]
}

/// One reason to think an asset is used.
public struct Evidence: Codable, Equatable {
    /// The file that refers to the asset.
    public let file: String
    public var line: Int?
    /// name, filename, path, symbol, class, setting, convention, keep (all strong); pattern, numbered, case, atlas, symbol (weak).
    public let kind: String
    /// strong: the asset is named. weak: a guess, such as a name built at run time that could come out as this one.
    public let strength: String
    public let text: String
    /// Set when the file that refers to the asset is itself an unused asset.
    public var fromUnused: Bool?
}

public enum Status: String, Codable, Sendable {
    case used
    case likelyUsed = "likely-used"
    case unused
}

public struct AssetState: Codable, Equatable {
    public let asset: Asset
    public let status: Status
    /// How many references were found; `evidence` holds the first of them.
    public let references: Int
    public let evidence: [Evidence]
}

public struct Finding: Codable, Equatable {
    /// The strategy, a colon and the path. The same problem has the same id on every run.
    public let id: String
    public let strategy: Strategy
    /// certain, or uncertain when only a guess stands against it.
    public let confidence: String
    public let path: String
    public var line: Int?
    public var name: String?
    public var kind: AssetKind?
    /// The size of what the finding is about.
    public let bytes: Int
    public let message: String
    /// Whether `delete` can remove it.
    public let deletable: Bool
    /// What `delete` removes.
    public let files: [String]
    /// The other files or names the finding is about.
    public var related: [String]
    public var evidence: [Evidence]
    /// With `--app`: the bytes that the files of this finding take in the built app, under their own name or with a mark of
    /// scale (`hero@2x.png`, `hero-hd.png`). 0: not there as a file; it may be packed into a sheet, or not shipped at all.
    public var shippedBytes: Int? = nil
    /// The git submodule the finding is in: another repository, with commits of its own. Absent in the folder's own repository.
    public var repository: String? = nil
}

/// Something a dependency manager fetched: a pod, a checkout of a Swift package or of Carthage.
public struct Dependency: Codable, Equatable {
    public let name: String
    /// CocoaPods, Swift packages or Carthage.
    public let manager: String
    public let path: String
    public var assets = 0
    public var bytes = 0
}

/// The folder's own repository (`.`) or a git submodule in it, and what a scan found there.
public struct Repository: Codable, Equatable {
    public let path: String
    /// False for a submodule that is not checked out: nothing of it was seen.
    public let checkedOut: Bool
    public var assets = 0
    public var bytes = 0
    public var findings = 0
    /// What `delete` would free there.
    public var deletableBytes = 0
}

public struct StrategyCount: Codable, Equatable {
    public var findings = 0
    public var bytes = 0
}

public struct Summary: Codable, Equatable {
    public var assets = 0
    public var bytes = 0
    public var findings = 0
    /// What `delete` would free: the bytes of the findings that can be deleted and are certain.
    public var deletableBytes = 0
    /// With `--app`: what the deletable, certain findings take in the built app as files. A file counts once.
    public var shippedBytes: Int? = nil
    public var strategies: [String: StrategyCount] = [:]
}

public struct Report: Codable, Equatable {
    public var root: String
    public var projects: [String]
    public var strategies: [Strategy]
    public var summary: Summary
    public var findings: [Finding]
    /// The folder's own repository and its git submodules. Absent when the folder has no submodules.
    public var repositories: [Repository]? = nil
    /// What dependency managers fetched into the folder and holds assets. It is read for references and names, and never judged.
    public var dependencies: [Dependency]? = nil
    /// What the scan could not look at, and why.
    public var notes: [String]
    /// Set by a gate.
    public var passed: Bool?
    public var limits: [String: Int]?
}

public struct KindCount: Codable, Equatable {
    public let kind: AssetKind
    public var assets = 0
    public var bytes = 0
    public var unused = 0
    public var unusedBytes = 0
    public var likelyUsed = 0
}

/// What a scan is asked to do.
public struct Options {
    public var strategies: [Strategy]?
    /// Count a guess as no evidence: assets that only a pattern or a loose symbol speaks for are reported, as uncertain.
    public var strict = false
    public var kinds: Set<AssetKind> = []
    public var largeBytes: Int?
    public var exclude: [String] = []
    public var keep: [String] = []
    /// Only the findings in these repositories: the path of a submodule, or `.` for the folder's own.
    public var repositories: [String] = []
    /// Built apps, frameworks or libraries to read as well: what the compiled code names counts as a reference.
    public var apps: [String] = []
    /// Read and judge what git ignores as well. By default it is left out: it is what a build or a tool makes.
    public var includeIgnored = false
    public var configFile: String?

    public init() {}
}
