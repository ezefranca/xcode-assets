import Foundation

/// One file of the scanned folder, or a folder that counts as one file (a package such as `.mlpackage`).
struct WalkedFile {
    let path: String
    let size: Int
    let isPackage: Bool
}

/// What the scanned folder holds, in a fixed order: the same folder always gives the same tree.
struct Tree {
    var files: [WalkedFile] = []
    /// Asset catalogs (`.xcassets`, `.xcstickers`).
    var catalogs: [String] = []
    /// Xcode projects (`.xcodeproj`).
    var projects: [String] = []
    /// Folders with a `Package.swift`; "" is the scanned folder itself.
    var packages: [String] = []
    /// Folders that are a Unity project: Unity refers to its assets by an id kept in `.meta` files, not by name.
    var unityProjects: [String] = []
    /// The git submodules `.gitmodules` files name, and whether each is checked out. Git itself is not run.
    var submodules: [(path: String, checkedOut: Bool)] = []
    /// The folders a dependency manager fills, and the manager.
    var fetched: [(path: String, manager: String)] = []
    /// What a manifest names that is outside the scanned folder: the manifest, and the path as written.
    var outside: [(file: String, path: String)] = []
    /// Folders with a Podfile.lock and no Pods beside it.
    var podsNotInstalled: [String] = []
    /// Folders that are an Android project.
    var androidProjects: [String] = []
    /// The name of every folder: a sprite sheet packed when the app is built is named after the folder of its pictures.
    var folderNames: Set<String> = []
    var fileNames: Set<String> = []
    var stems: Set<String> = []

    /// One line of a `.gitignore`: what git ignores is what a build or a tool makes, and it is neither read nor judged.
    private struct IgnoreRule {
        let glob: Glob
        /// The folder of the `.gitignore`.
        let base: String
        /// With a `/` in it, the pattern is a path from that folder; without, a name at any depth.
        let anchored: Bool
        let negated: Bool
        let foldersOnly: Bool
    }

    private var rules: [IgnoreRule] = []
    private var honoursIgnore = true
    /// What was left out because git ignores it.
    var ignored: [String] = []

    private func isIgnored(_ path: String, name: String, isFolder: Bool) -> Bool {
        var result = false
        // The last line that matches decides, as in git.
        for rule in rules where isFolder || !rule.foldersOnly {
            let hit = rule.anchored ? rule.glob.whole(rule.base.isEmpty ? path : String(path.dropFirst(rule.base.count + 1))) : rule.glob.whole(name)
            if hit { result = !rule.negated }
        }
        return result
    }

    private mutating func readIgnore(_ folder: URL, _ relative: String) {
        guard let text = try? String(contentsOf: folder.appendingPathComponent(".gitignore"), encoding: .utf8) else { return }
        for raw in text.split(whereSeparator: \.isNewline) {
            var line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#") else { continue }
            let negated = line.hasPrefix("!")
            if negated { line.removeFirst() }
            let foldersOnly = line.hasSuffix("/")
            if foldersOnly { line.removeLast() }
            let anchored = line.contains("/")
            if line.hasPrefix("/") { line.removeFirst() }
            // A pattern this cannot read (a class such as [abc]) matches nothing: the file is then read, which is the safe side.
            guard !line.isEmpty, !line.contains("["), let glob = try? Glob(line) else { continue }
            rules.append(IgnoreRule(glob: glob, base: relative, anchored: anchored, negated: negated, foldersOnly: foldersOnly))
        }
    }

    static func walk(_ root: URL, exclude: [Glob], includeIgnored: Bool = false) -> Tree {
        var tree = Tree()
        tree.honoursIgnore = !includeIgnored
        tree.visit(root, "", exclude, fetched: false)
        // A submodule that the configuration leaves out is left out on purpose, and is not missed.
        tree.submodules.removeAll { submodule in exclude.contains { $0.matches(path: submodule.path) } }
        tree.submodules.sort { $0.path < $1.path }
        return tree
    }

    static func info(_ path: String) -> (isFolder: Bool, isFile: Bool, size: Int) {
        var status = stat()
        // lstat: a link is neither followed nor counted, so nothing outside the folder is ever read or deleted.
        guard lstat(path, &status) == 0 else { return (false, false, 0) }
        let type = status.st_mode & S_IFMT
        return (type == S_IFDIR, type == S_IFREG, Int(status.st_size))
    }

    static func folderSize(_ url: URL) -> Int {
        var total = 0
        for name in ((try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []).sorted() where name != ".DS_Store" {
            let child = url.appendingPathComponent(name)
            let about = info(child.path)
            if about.isFolder { total += folderSize(child) } else if about.isFile { total += about.size }
        }
        return total
    }

    /// The paths a manifest gives after one of the markers, in quotes: `:path => '../Shared'`, `.package(path: "../Kit")`.
    private mutating func localPaths(in file: String, of folder: URL, _ relative: String, markers: [String]) {
        guard let text = try? String(contentsOf: folder.appendingPathComponent(file), encoding: .utf8) else { return }
        for line in text.split(whereSeparator: \.isNewline) {
            let code = line.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
            for marker in markers {
                var rest = Substring(code)
                while let found = rest.range(of: marker) {
                    rest = rest[found.upperBound...]
                    let value = rest.drop(while: { $0 == " " || $0 == ">" || $0 == "=" || $0 == ":" })
                    guard let quote = value.first, quote == "\"" || quote == "'" else { continue }
                    let path = String(value.dropFirst().prefix(while: { $0 != quote }))
                    guard !path.isEmpty else { continue }
                    let inside = path.hasPrefix("/") || path.hasPrefix("~") ? nil : Paths.normalize(Paths.join(relative, path))
                    if inside == nil, !outside.contains(where: { $0.file == Paths.join(relative, file) && $0.path == path }) {
                        outside.append((Paths.join(relative, file), path))
                    }
                }
            }
        }
    }

    private mutating func visit(_ folder: URL, _ relative: String, _ exclude: [Glob], fetched isFetched: Bool) {
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
        if isFetched { return visitChildren(folder, relative, exclude, names: names, isUnity: false, fetched: true) }
        let outer = rules
        defer { rules = outer }
        // A repository inside the folder has rules of its own, and those above it do not reach in.
        if !relative.isEmpty, names.contains(".git") { rules = [] }
        if honoursIgnore, names.contains(".gitignore") { readIgnore(folder, relative) }
        // A Swift package, or a pod kept in the folder: what it ships is said by its manifest, not by an Xcode project.
        if names.contains("Package.swift") || names.contains(where: { $0.hasSuffix(".podspec") || $0.hasSuffix(".podspec.json") }) { packages.append(relative) }
        if names.contains("Package.swift") { localPaths(in: "Package.swift", of: folder, relative, markers: ["path:"]) }
        if names.contains("Podfile") { localPaths(in: "Podfile", of: folder, relative, markers: [":path", "path:"]) }
        if names.contains("Podfile.lock"), !names.contains("Pods") { podsNotInstalled.append(relative) }
        for place in Kinds.fetchedFolders where names.contains(place.name) && (place.beside.map(names.contains) ?? true) {
            let path = place.inside.map { Paths.join(Paths.join(relative, place.name), $0) } ?? Paths.join(relative, place.name)
            let url = place.inside.map { folder.appendingPathComponent(place.name).appendingPathComponent($0) } ?? folder.appendingPathComponent(place.name)
            guard Tree.info(url.path).isFolder, !exclude.contains(where: { $0.matches(path: path) || $0.matches(path: Paths.join(relative, place.name)) }) else { continue }
            fetched.append((path, place.manager))
            visit(url, path, exclude, fetched: true)
        }
        if names.contains(".gitmodules"), let text = try? String(contentsOf: folder.appendingPathComponent(".gitmodules"), encoding: .utf8) {
            for line in text.split(whereSeparator: \.isNewline) {
                let parts = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                guard parts.count == 2, parts[0] == "path", let inner = Paths.normalize(parts[1]), !inner.isEmpty else { continue }
                let path = Paths.join(relative, inner)
                // A submodule that is checked out has a `.git` of its own; one that is not is an empty folder, or none.
                let checkedOut = FileManager.default.fileExists(atPath: folder.appendingPathComponent(inner).appendingPathComponent(".git").path)
                if !submodules.contains(where: { $0.path == path }) { submodules.append((path, checkedOut)) }
            }
        }
        let isUnity = names.contains("Assets") && names.contains("ProjectSettings")
        if isUnity { unityProjects.append(relative) }
        if !relative.isEmpty, !Kinds.androidMarkers.isDisjoint(with: names), !androidProjects.contains(where: { Paths.isInside(relative, $0) }) {
            androidProjects.append(relative)
        }
        visitChildren(folder, relative, exclude, names: names, isUnity: isUnity, fetched: false)
    }

    private mutating func visitChildren(_ folder: URL, _ relative: String, _ exclude: [Glob], names: [String], isUnity: Bool, fetched isFetched: Bool) {
        for name in names where !name.hasPrefix(".") {
            // The folders of dependency managers were walked on their own.
            if !isFetched, Kinds.fetchedFolders.contains(where: { $0.name == name }) { continue }
            // What Unity makes for itself is not part of the project.
            if isUnity, ["Library", "Temp", "Logs", "Obj", "UserSettings", "ProjectSettings", "Packages"].contains(name) { continue }
            let path = Paths.join(relative, name)
            if exclude.contains(where: { $0.matches(path: path) }) { continue }
            let url = folder.appendingPathComponent(name)
            let about = Tree.info(url.path)
            if !isFetched, !rules.isEmpty, about.isFile || about.isFolder, isIgnored(path, name: name, isFolder: about.isFolder) {
                ignored.append(path)
                continue
            }
            if about.isFile {
                files.append(WalkedFile(path: path, size: about.size, isPackage: false))
                fileNames.insert(name)
                stems.insert(Kinds.assetStem(name))
                stems.insert(Paths.stem(name))
                continue
            }
            guard about.isFolder else { continue }
            folderNames.insert(name)
            let ext = Paths.ext(name)
            if Kinds.catalogExtensions.contains(ext) {
                catalogs.append(path)
            } else if ext == "xcodeproj" {
                // The project a manager writes for what it fetched says nothing of the app's own files.
                if !isFetched { projects.append(path) }
            } else if Kinds.packageKinds[ext] != nil {
                files.append(WalkedFile(path: path, size: Tree.folderSize(url), isPackage: true))
                fileNames.insert(name)
                stems.insert(Paths.stem(name))
            } else if Kinds.skippedFolderExtensions.contains(ext) || Kinds.skippedFolderNames.contains(name) {
                continue
            } else {
                visit(url, path, exclude, fetched: isFetched)
            }
        }
    }
}

/// One set of an asset catalog, such as `hero.imageset`.
struct CatalogEntry {
    let path: String
    let catalog: String
    let name: String
    /// The name with the folders that provide a namespace: `Icons/home`.
    let fullName: String
    let type: String
    let kind: AssetKind
    let bytes: Int
    /// The sprite atlas the set is in, if any.
    let atlas: String?
    /// Files in the set that its Contents.json does not name.
    var stray: [String] = []
    /// What is wrong with the set: a file that is named and not there, no Contents.json, no file at all.
    var problems: [String] = []
}

enum Catalog {
    static func read(root: URL, catalog: String) -> [CatalogEntry] {
        var entries: [CatalogEntry] = []
        visit(root, catalog, catalog, namespace: [], atlas: nil, into: &entries)
        return entries
    }

    private static func contents(_ folder: URL) -> (object: [String: Any]?, exists: Bool) {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("Contents.json")) else { return (nil, false) }
        return ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any], true)
    }

    private static func visit(_ root: URL, _ catalog: String, _ folder: String, namespace: [String], atlas: String?, into entries: inout [CatalogEntry]) {
        let url = root.appendingPathComponent(folder)
        for name in ((try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []).sorted() where !name.hasPrefix(".") {
            let child = url.appendingPathComponent(name)
            var isFolder: ObjCBool = false
            guard FileManager.default.fileExists(atPath: child.path, isDirectory: &isFolder), isFolder.boolValue else { continue }
            let path = Paths.join(folder, name), ext = Paths.ext(name), stem = Paths.stem(name)
            if ext == "spriteatlas" {
                // The textures of a sprite atlas are asked for one by one, by the name of their set.
                visit(root, catalog, path, namespace: namespace, atlas: stem, into: &entries)
            } else if let kind = Kinds.catalogTypes[ext] {
                var entry = CatalogEntry(path: path, catalog: catalog, name: stem, fullName: (namespace + [stem]).joined(separator: "/"),
                                         type: ext, kind: kind, bytes: Tree.folderSize(child), atlas: atlas)
                check(&entry, child)
                entries.append(entry)
            } else {
                let properties = contents(child).object?["properties"] as? [String: Any]
                let provides = properties?["provides-namespace"] as? Bool ?? false
                visit(root, catalog, path, namespace: provides ? namespace + [name] : namespace, atlas: atlas, into: &entries)
            }
        }
    }

    private static func fileNames(in value: Any, into names: inout Set<String>) {
        if let object = value as? [String: Any] {
            for (key, inner) in object {
                if key == "filename", let name = inner as? String { names.insert(name) } else { fileNames(in: inner, into: &names) }
            }
        } else if let list = value as? [Any] {
            for inner in list { fileNames(in: inner, into: &names) }
        }
    }

    private static func check(_ entry: inout CatalogEntry, _ folder: URL) {
        guard Kinds.catalogTypesWithFiles.contains(entry.type) else { return }
        let read = contents(folder)
        guard let object = read.object else {
            entry.problems.append(read.exists ? "its Contents.json is not valid JSON" : "it has no Contents.json")
            return
        }
        var named: Set<String> = []
        fileNames(in: object, into: &named)
        var present: Set<String> = []
        for name in ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []) where !name.hasPrefix(".") && name != "Contents.json" {
            var isFolder: ObjCBool = false
            if FileManager.default.fileExists(atPath: folder.appendingPathComponent(name).path, isDirectory: &isFolder), !isFolder.boolValue {
                present.insert(name)
            }
        }
        entry.stray = present.subtracting(named).sorted()
        for name in named.subtracting(present).sorted() { entry.problems.append("its Contents.json names \(name), which is not there") }
        if named.isEmpty, Kinds.catalogTypesNeedingFiles.contains(entry.type) { entry.problems.append("it names no file: there is nothing in it to show") }
    }
}
