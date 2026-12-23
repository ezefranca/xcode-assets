import Foundation

/// What an Xcode project says about the files of the scanned folder: which are in it, which targets ship them,
/// and what its build settings name (the app icon, the accent colour).
struct XcodeProject {
    /// The `.xcodeproj`, relative to the scanned folder.
    let path: String
    var file: String { Paths.join(path, "project.pbxproj") }
    var folder: String { Paths.parent(path) }

    /// Files and folders the project refers to: path → the targets that build it. A folder stands for everything in it.
    private(set) var members: [String: Set<String>] = [:]
    /// File reference → its path, for removing references.
    private(set) var referencePaths: [String: String] = [:]
    /// A build setting and one word of its value.
    private(set) var settings: [(key: String, value: String)] = []
    private(set) var includesAllAppIcons = false
    /// Folders the project copies as they are, with the folders inside them: a file in one keeps its path in the bundle.
    private(set) var folderReferences: Set<String> = []
    private(set) var targetNames: [String] = []
    /// Local Swift packages the project names that are outside the scanned folder, as written.
    private(set) var outsidePackages: [String] = []

    private var objects: [String: [String: Any]] = [:]

    init?(root: URL, path: String) {
        self.path = path
        guard let data = try? Data(contentsOf: root.appendingPathComponent(path).appendingPathComponent("project.pbxproj")),
              let list = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any],
              let objects = list["objects"] as? [String: [String: Any]],
              let rootID = list["rootObject"] as? String, let project = objects[rootID] else { return nil }
        self.objects = objects

        var start = folder
        if let projectFolder = project["projectDirPath"] as? String, !projectFolder.isEmpty {
            start = Paths.normalize(Paths.join(folder, projectFolder)) ?? folder
        }
        if let main = project["mainGroup"] as? String { resolve(main, parent: start, variantOf: nil) }
        // A project made by a tool may hold references no group lists.
        for (id, object) in objects.sorted(by: { $0.key < $1.key }) where referencePaths[id] == nil && isReference(object) {
            resolve(id, parent: start, variantOf: nil)
        }

        for targetID in project["targets"] as? [String] ?? [] {
            guard let target = objects[targetID], let name = target["name"] as? String else { continue }
            targetNames.append(name)
            for phaseID in target["buildPhases"] as? [String] ?? [] {
                for buildFileID in objects[phaseID]?["files"] as? [String] ?? [] {
                    guard let reference = objects[buildFileID]?["fileRef"] as? String else { continue }
                    for id in [reference] + (variants[reference] ?? []) {
                        if let path = referencePaths[id] { members[path, default: []].insert(name) }
                    }
                }
            }
            for groupID in target["fileSystemSynchronizedGroups"] as? [String] ?? [] {
                if let path = referencePaths[groupID] { members[path, default: []].insert(name) }
            }
        }
        targetNames.sort()
        for (_, object) in objects.sorted(by: { $0.key < $1.key }) where object["isa"] as? String == "XCLocalSwiftPackageReference" {
            guard let path = object["relativePath"] as? String, !path.isEmpty else { continue }
            if path.hasPrefix("/") || Paths.normalize(Paths.join(start, path)) == nil { outsidePackages.append(path) }
        }

        for (_, object) in objects.sorted(by: { $0.key < $1.key }) where object["isa"] as? String == "XCBuildConfiguration" {
            for (key, value) in (object["buildSettings"] as? [String: Any] ?? [:]).sorted(by: { $0.key < $1.key }) {
                let values: [String] = (value as? [String]) ?? [(value as? String) ?? ""]
                let words: [String] = values.flatMap { $0.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init) }
                for word in words where !word.isEmpty { settings.append((key, word)) }
                if key == "ASSETCATALOG_COMPILER_INCLUDE_ALL_APPICON_ASSETS", words.contains("YES") { includesAllAppIcons = true }
            }
        }
    }

    /// Variant group → the references of its localisations.
    private var variants: [String: [String]] = [:]

    private func isReference(_ object: [String: Any]) -> Bool {
        ["PBXFileReference", "PBXFileSystemSynchronizedRootGroup"].contains(object["isa"] as? String ?? "")
    }

    private mutating func resolve(_ id: String, parent: String?, variantOf: String?) {
        guard let object = objects[id], referencePaths[id] == nil else { return }
        let isa = object["isa"] as? String ?? ""
        var base: String?
        switch object["sourceTree"] as? String ?? "<group>" {
        case "<group>": base = parent
        case "SOURCE_ROOT": base = folder
        default: base = nil  // the SDK, the build folder, an absolute path: not a file of this folder
        }
        var full = base
        if let path = object["path"] as? String, !path.isEmpty {
            full = base.flatMap { Paths.normalize(Paths.join($0, path)) }
        }
        switch isa {
        case "PBXGroup", "PBXVariantGroup":
            if isa == "PBXVariantGroup" { referencePaths[id] = "\u{0}variant/" + id }
            for child in object["children"] as? [String] ?? [] {
                if isa == "PBXVariantGroup" { variants[id, default: []].append(child) }
                resolve(child, parent: full, variantOf: isa == "PBXVariantGroup" ? id : nil)
            }
        case "PBXFileReference", "PBXFileSystemSynchronizedRootGroup":
            guard let full, !full.isEmpty else { return }
            referencePaths[id] = full
            if members[full] == nil { members[full] = [] }
            let type = object["lastKnownFileType"] as? String ?? object["explicitFileType"] as? String ?? ""
            if isa == "PBXFileReference", type == "folder" { folderReferences.insert(full) }
        default:
            break
        }
    }

    /// Whether the project refers to the file (itself or a folder above it), and the targets that ship it.
    func membership(of path: String) -> (inProject: Bool, targets: Set<String>) {
        var inProject = false, targets: Set<String> = []
        for candidate in Paths.selfAndAncestors(path) where !candidate.isEmpty {
            if let found = members[candidate] {
                inProject = true
                targets.formUnion(found)
            }
        }
        return (inProject, targets)
    }

    /// Whether the file is in a folder that is copied with its inner folders, so that two files of one name do not meet.
    func keepsFolders(of path: String) -> Bool {
        Paths.selfAndAncestors(path).dropFirst().contains { folderReferences.contains($0) }
    }

    // MARK: Removing references

    /// The text of the project file without the references to the given files, and how many objects were removed.
    /// Nil when the project names none of them, or is not in Xcode's own text format.
    func removingReferences(to paths: Set<String>, text: String) -> (text: String, removed: Int)? {
        guard text.hasPrefix("// !$*UTF8*$!") else { return nil }
        var remove = Set(referencePaths.filter { paths.contains($0.value) }.keys)
        guard !remove.isEmpty else { return nil }
        // A variant group left with no localisation goes too.
        for (group, children) in variants where !children.isEmpty && children.allSatisfy(remove.contains) { remove.insert(group) }
        for (id, object) in objects where object["isa"] as? String == "PBXBuildFile" {
            if let reference = object["fileRef"] as? String, remove.contains(reference) { remove.insert(id) }
        }
        var kept: [Substring] = [], skipping = false, removed = 0
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = line.drop(while: { $0 == "\t" || $0 == " " })
            if skipping {
                if trimmed == "};" { skipping = false }
                continue
            }
            let id = String(trimmed.prefix(while: { $0 != " " && $0 != "," && $0 != ";" }))
            if !id.isEmpty, remove.contains(id) {
                // An object written over several lines ends at its own `};`.
                if trimmed.hasSuffix("= {") { skipping = true }
                if trimmed.contains(" = {") { removed += 1 }
                continue
            }
            kept.append(line)
        }
        return (kept.joined(separator: "\n"), removed)
    }
}
