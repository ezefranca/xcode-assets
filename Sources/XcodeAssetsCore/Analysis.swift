import Foundation

/// An asset while it is being judged.
final class Record {
    var path: String
    var name: String
    let kind: AssetKind
    let type: String
    var bytes: Int
    var files: [String]
    var catalog: String?
    var targets: Set<String> = []
    var inProject = false

    /// The names code may ask for, without an extension.
    var names: Set<String> = []
    /// The names with an extension.
    var fileNames: Set<String> = []
    /// Keys of the symbols Xcode generates for it.
    var symbolKeys: Set<String> = []
    /// Class names generated from it (a machine learning model).
    var identifiers: Set<String> = []
    var atlas: String?
    var entry: CatalogEntry?
    var convention: String?
    var isLocalized = false
    var isPackage = false

    var status = Status.unused
    var incoming: [Edge] = []

    init(path: String, name: String, kind: AssetKind, type: String, bytes: Int, files: [String]) {
        self.path = path
        self.name = name
        self.kind = kind
        self.type = type
        self.bytes = bytes
        self.files = files
    }

    var asset: Asset {
        Asset(path: path, name: name, kind: kind, type: type, bytes: bytes, files: files, catalog: catalog, targets: targets.sorted())
    }
}

/// A reference: a file names an asset.
struct Edge {
    /// The file that refers, and the asset that file is, if it is one.
    let file: String
    let source: Int?
    let target: Int
    var line: Int
    let kind: String
    let strong: Bool
    let text: String
}

/// A scan of one folder: its assets, what refers to each, and from that what every strategy finds.
public final class Analysis {
    public let folder: String
    let root: URL
    public let configuration: Configuration
    public internal(set) var notes: [String] = []
    public private(set) var projectPaths: [String] = []

    var tree = Tree()
    var projects: [XcodeProject] = []
    var records: [Record] = []
    /// The calls that load an asset, for `missing`.
    var lookups: [(file: String, mention: Mention)] = []
    /// Sprite sheets: the file, and the names packed in it.
    var sheets: [(file: String, names: [String])] = []
    /// Every text any file mentions → the first file that does, and whether a second one does.
    var mentioned: [String: (first: String, more: Bool)] = [:]
    var symbolsSeen: Set<String> = []
    var patterns: [[String]] = []
    private(set) var index = Index()

    /// Every name and file name of an asset → the assets that have it.
    private(set) lazy var namesIndex: [String: [Int]] = index.byName.merging(index.byFileName) { $0 + $1 }
    var fileIndex: [String: Int] { index.byFile }

    func noteOnce(_ note: String) {
        if !notes.contains(note) { notes.append(note) }
    }

    struct Index {
        var byName: [String: [Int]] = [:]
        var byFileName: [String: [Int]] = [:]
        var byLower: [String: [Int]] = [:]
        var bySymbol: [String: [Int]] = [:]
        var byIdentifier: [String: [Int]] = [:]
        var bySequence: [String: [Int]] = [:]
        var byAtlas: [String: [Int]] = [:]
        var byFile: [String: Int] = [:]
    }

    public init(folder: String, options: Options = Options()) throws {
        self.folder = folder
        let url = URL(fileURLWithPath: folder).standardizedFileURL
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder), isFolder.boolValue else {
            throw Failure("no such folder: \(folder)")
        }
        root = url
        var configuration = try Configuration.load(folder: url, file: options.configFile)
        configuration.exclude += options.exclude
        configuration.keep += options.keep
        if let bytes = options.largeBytes { configuration.largeBytes = bytes }
        if let strategies = options.strategies { configuration.strategies = strategies }
        self.configuration = configuration

        tree = Tree.walk(url, exclude: try configuration.exclude.map(Glob.init), includeIgnored: options.includeIgnored)
        if !tree.ignored.isEmpty {
            let names = tree.ignored.prefix(5).joined(separator: ", ") + (tree.ignored.count > 5 ? " and \(tree.ignored.count - 5) more" : "")
            notes.append("\(tree.ignored.count) path\(tree.ignored.count == 1 ? "" : "s") that git ignores \(tree.ignored.count == 1 ? "was" : "were") left out, as what a build makes: \(names) (--include-ignored reads them)")
        }
        for path in tree.projects {
            if let project = XcodeProject(root: url, path: path) {
                projects.append(project)
                projectPaths.append(path)
            } else {
                notes.append("\(path) could not be read; its files are judged as if it were not there")
            }
        }
        let absent = tree.submodules.filter { !$0.checkedOut }.map(\.path)
        if !absent.isEmpty {
            let names = absent.prefix(5).joined(separator: ", ") + (absent.count > 5 ? " and \(absent.count - 5) more" : "")
            notes.append("\(absent.count == 1 ? "the submodule \(names) is" : "\(absent.count) submodules are") not checked out\(absent.count == 1 ? "" : " (\(names))"): "
                + "their assets and code were not seen, and what only they refer to looks unused (git submodule update --init --recursive)")
        }
        for app in options.apps {
            let files = Binary.files(at: app)
            guard !files.isEmpty else { throw Failure("no compiled code at \(app): give a built .app, a framework, a library or a folder of them") }
            binaries += files
            for (name, size) in Binary.contents(of: app) { bundleFiles[name, default: 0] += size }
        }
        for name in bundleFiles.keys {
            // `hero-hd.png`, `hero@2x.png`, `hero~ipad.png` are `hero.png` in another size.
            let ext = Paths.ext(name), stem = Paths.stem(name)
            if let mark = stem.lastIndex(where: { "-@~".contains($0) }), mark > stem.startIndex {
                bundleVariants[String(stem[..<mark]) + (ext.isEmpty ? "" : "." + ext), default: []].append(name)
            }
        }
        for folder in tree.podsNotInstalled {
            notes.append("\(Paths.join(folder, "Podfile.lock")) is there and \(Paths.join(folder, "Pods")) is not: the pods are not installed, so their assets and code were not seen (pod install)")
        }
        var outside = tree.outside
        for project in projects { outside += project.outsidePackages.map { (project.path, $0) } }
        for item in outside.sorted(by: { ($0.file, $0.path) < ($1.file, $1.path) }) {
            notes.append("\(item.file) names \(item.path), outside the scanned folder: its code was not read, and what only it refers to looks unused; scan a folder that holds both")
        }
        for wanted in options.repositories {
            let path = wanted == "." ? "" : (Paths.normalize(wanted) ?? wanted)
            guard path.isEmpty || tree.submodules.contains(where: { $0.path == path }) else {
                let known = ["."] + tree.submodules.map(\.path)
                throw Failure("no repository '\(wanted)' in \(folder); they are \(known.joined(separator: ", "))")
            }
            repositoryFilter.insert(path)
        }
        inventory()
        buildIndex()
        try refer(keep: configuration.keep.map(Glob.init))
        reach()
    }

    // MARK: The assets

    private func membership(of path: String) -> (inProject: Bool, targets: Set<String>) {
        var inProject = false, targets: Set<String> = []
        for project in projects {
            let found = project.membership(of: path)
            inProject = inProject || found.inProject
            targets.formUnion(found.targets)
        }
        return (inProject, targets)
    }

    /// The dependency a path belongs to, when a manager fetched it: `Pods/Kit/a.png` is of the pod Kit.
    func dependency(of path: String) -> (name: String, manager: String, path: String)? {
        for place in tree.fetched where Paths.isInside(path, place.path) && path != place.path {
            let name = String(path.dropFirst(place.path.count + 1).split(separator: "/").first ?? "")
            return (name, place.manager, Paths.join(place.path, name))
        }
        return nil
    }

    /// The files of the built apps named with `--app`, by name, and the names that are another by a mark of scale.
    var bundleFiles: [String: Int] = [:]
    var bundleVariants: [String: [String]] = [:]

    /// The files of a built app that are these files: under the same name, in another size, or in the form they are published in.
    func shipped(_ files: [String]) -> [String] {
        var found: Set<String> = []
        for file in files {
            let name = Paths.last(file), ext = Paths.ext(name)
            var names = [name]
            for (published, sources) in Kinds.otherForms where sources.contains(ext) { names.append(String(name.dropLast(ext.count)) + published) }
            for candidate in names {
                if bundleFiles[candidate] != nil { found.insert(candidate) }
                found.formUnion(bundleVariants[candidate] ?? [])
            }
        }
        return found.sorted()
    }

    /// Compiled files to read for names, outside the folder: the person named them.
    var binaries: [(url: URL, shown: String)] = []

    /// The repositories asked for; empty: all. The folder's own is the empty path.
    var repositoryFilter: Set<String> = []

    /// The submodules that are not checked out.
    public var missingSubmodules: [String] { tree.submodules.filter { !$0.checkedOut }.map(\.path) }
    public var submodules: [String] { tree.submodules.map(\.path) }

    /// The submodule a path is in, the innermost one. Nil: the folder's own repository.
    public func repository(of path: String) -> String? {
        var best: String?
        for submodule in tree.submodules where Paths.isInside(path, submodule.path) && submodule.path.count > (best?.count ?? -1) { best = submodule.path }
        return best
    }

    /// Whether the nearest thing that builds the file is an Xcode project (true) or a Swift package (false). Nil: neither is above it.
    func builtByProject(_ path: String) -> Bool? {
        var best = -1, isProject: Bool?
        for project in projects where Paths.isInside(path, project.folder) && project.folder.count >= best {
            best = project.folder.count
            isProject = true
        }
        for package in tree.packages where Paths.isInside(path, package) && package.count > best {
            best = package.count
            isProject = false
        }
        return isProject
    }

    private func inventory() {
        for catalog in tree.catalogs {
            let member = membership(of: catalog)
            for entry in Catalog.read(root: root, catalog: catalog) {
                let record = Record(path: entry.path, name: entry.fullName, kind: entry.kind, type: entry.type, bytes: entry.bytes, files: [entry.path])
                record.catalog = catalog
                record.entry = entry
                record.atlas = entry.atlas
                record.names = [entry.name, entry.fullName]
                record.inProject = member.inProject
                record.targets = member.targets
                if Kinds.catalogTypesWithSymbols.contains(entry.type) {
                    let key = Readers.symbolKey(entry.name)
                    record.symbolKeys.insert(key)
                    // Xcode drops a closing "Color" or "Image" from the symbol: AccentColor is .accent.
                    for ending in ["color", "image"] where key.hasSuffix(ending) && key.count > ending.count { record.symbolKeys.insert(String(key.dropLast(ending.count))) }
                }
                records.append(record)
            }
        }
        var pictures: [String: Record] = [:]
        let metaFiles = Set(tree.files.lazy.filter { $0.path.hasSuffix(".meta") }.map(\.path))
        for folder in tree.unityProjects {
            notes.append("\(folder.isEmpty ? "the folder" : folder) is a Unity project: Unity refers to assets by an id, not by name, so the assets it keeps are counted as used")
        }
        for folder in tree.androidProjects {
            notes.append("\(folder) is an Android project: its files are read for references, and its own assets are not judged")
        }
        for file in tree.files {
            let fileName = Paths.last(file.path), ext = Paths.ext(fileName)
            if tree.androidProjects.contains(where: { Paths.isInside(file.path, $0) }) { continue }
            guard let kind = file.isPackage ? Kinds.packageKinds[ext] : Kinds.kind(ofFile: fileName) else { continue }
            let member = membership(of: file.path)
            if kind.needsMembership, !projects.isEmpty, !member.inProject, builtByProject(file.path) != false { continue }
            let stem = Kinds.assetStem(fileName)
            let base = kind == .image ? Kinds.baseName(ofImage: stem) : stem
            let suffix = String(fileName.dropFirst(stem.count))  // ".png", ".pvr.ccz"
            let key = Paths.join(Paths.parent(file.path), base + suffix)
            if kind == .image, !file.isPackage, let record = pictures[key] {
                // hero.png, hero@2x.png and hero@3x.png are one asset.
                record.files.append(file.path)
                record.bytes += file.size
                record.fileNames.insert(fileName)
                record.targets.formUnion(member.targets)
                record.inProject = record.inProject || member.inProject
                continue
            }
            let record = Record(path: file.path, name: kind == .image ? base : Paths.stem(fileName), kind: kind, type: ext, bytes: file.size, files: [file.path])
            record.names = [base, stem, Paths.stem(fileName)]
            record.fileNames = [fileName, base + suffix]
            record.inProject = member.inProject
            record.targets = member.targets
            record.isPackage = file.isPackage
            record.convention = Kinds.convention(for: fileName)
            if metaFiles.contains(file.path + ".meta"), tree.unityProjects.contains(where: { Paths.isInside(file.path, $0) }) {
                record.convention = "kept by Unity, which refers to assets by an id that this tool does not read"
            }
            let folders = Paths.parent(file.path).split(separator: "/").map(String.init)
            if let bundle = folders.last(where: { Paths.ext($0) == "bundle" }), record.convention == nil {
                record.convention = "inside \(bundle), a bundle that the code which comes with it loads"
            }
            record.isLocalized = folders.last.map { Paths.ext($0) == "lproj" } ?? false
            if let atlas = folders.last(where: { Paths.ext($0) == "atlas" }) { record.atlas = Paths.stem(atlas) }
            if kind == .font, ["ttf", "otf", "ttc", "otc"].contains(ext) {
                record.names.formUnion(Fonts.names(of: root.appendingPathComponent(file.path)))
            }
            if ["mlmodel", "mlpackage"].contains(ext) {
                // The class Xcode generates has the model's name, with what a name cannot hold replaced.
                record.identifiers.insert(String(stem.map { $0.isLetter || $0.isNumber || $0 == "_" ? $0 : "_" }))
            }
            if kind == .image, !file.isPackage {
                pictures[key] = record
                // What a generator of accessors (SwiftGen, R.swift) would call it.
                record.symbolKeys.insert(Readers.symbolKey(base))
            }
            records.append(record)
        }
        for record in records {
            guard let dependency = dependency(of: record.path) else { continue }
            record.convention = "comes with \(dependency.name), fetched by \(dependency.manager): not the project's to remove"
        }
        records.sort { $0.path < $1.path }
    }

    private static func sequenceKey(_ name: String) -> String? {
        let scalars = Array(name.unicodeScalars)
        guard let end = scalars.lastIndex(where: { $0.value >= 48 && $0.value <= 57 }) else { return nil }
        var start = end
        while start > 0, scalars[start - 1].value >= 48, scalars[start - 1].value <= 57 { start -= 1 }
        var view = String.UnicodeScalarView()
        view.append(contentsOf: scalars[..<start])
        view.append(contentsOf: scalars[(end + 1)...])
        let key = String(view)
        return key.count >= 2 ? key : nil
    }

    private func buildIndex() {
        for (number, record) in records.enumerated() {
            for name in record.names.sorted() {
                index.byName[name, default: []].append(number)
                index.byLower[name.lowercased(), default: []].append(number)
                if let key = Analysis.sequenceKey(name) { index.bySequence[key, default: []].append(number) }
            }
            for name in record.fileNames.sorted() {
                index.byFileName[name, default: []].append(number)
                index.byLower[name.lowercased(), default: []].append(number)
                if let key = Analysis.sequenceKey(name) { index.bySequence[key, default: []].append(number) }
            }
            for key in record.symbolKeys.sorted() { index.bySymbol[key, default: []].append(number) }
            for name in record.identifiers.sorted() { index.byIdentifier[name, default: []].append(number) }
            if let atlas = record.atlas { index.byAtlas[atlas, default: []].append(number) }
            if record.entry == nil { for file in record.files { index.byFile[file] = number } }
        }
    }

    // MARK: The references

    static func read(_ url: URL, path: String, wanted: Set<String>, symbols: Set<String>? = nil) -> FileReading {
        var reading = FileReading()
        guard let language = Kinds.languages[Paths.ext(path)], let data = try? Data(contentsOf: url) else { return reading }
        switch language {
        case .swift: return SwiftReader.read(Array(data), wanted: wanted, symbols: symbols)
        case .c: return CReader.read(Array(data), wanted: wanted)
        case .interface:
            if let text = readText(data) { Readers.markup(text, interface: true, into: &reading) }
        case .data, .markup, .plain:
            if language == .data, let object = Readers.parsed(data) {
                Readers.data(object, into: &reading)
                return reading
            }
            let hasMark = data.count >= 2 && (data[0] == 0xFF || data[0] == 0xFE)
            if !hasMark, data.prefix(1024).contains(0) { return reading }  // not text
            guard let text = readText(data) else { return reading }
            let isMarkup = language == .markup || (language == .data && text.drop(while: { $0.isWhitespace }).hasPrefix("<"))
            if isMarkup { Readers.markup(text, interface: false, into: &reading) } else { Readers.plain(text, into: &reading.mentions) }
            if Paths.ext(path) == "atlas" { reading.packed = Readers.packedNames(atlas: text) }
        }
        return reading
    }

    /// The texts a mention may stand for: itself, the last part of a path, and the same without `%20` and the like.
    static func candidates(_ text: String) -> [String] {
        var list = [text]
        let path = text.contains("\\") ? text.replacingOccurrences(of: "\\", with: "/") : text
        if path.contains("/") {
            let last = Paths.last(path)
            if !last.isEmpty { list.append(last) }
        }
        if text.contains("%"), let decoded = text.removingPercentEncoding, decoded != text {
            list.append(decoded)
            if decoded.contains("/") { list.append(Paths.last(decoded)) }
        }
        for candidate in list {
            let ext = Paths.ext(candidate)
            for other in Kinds.otherForms[ext] ?? [] { list.append(String(candidate.dropLast(ext.count)) + other) }
        }
        return list
    }

    /// The assets a text names, and how.
    private func matches(_ text: String) -> [(target: Int, kind: String, strong: Bool)] {
        var found: [(Int, String, Bool)] = []
        let isPath = text.contains("/")
        var anyStrong = false
        let all = Analysis.candidates(text)
        for candidate in all {
            for target in index.byName[candidate] ?? [] { found.append((target, isPath ? "path" : "name", true)); anyStrong = true }
            for target in index.byFileName[candidate] ?? [] { found.append((target, isPath ? "path" : "filename", true)); anyStrong = true }
            if let kind = Kinds.kind(ofFile: candidate) {
                let stem = Kinds.assetStem(candidate)
                let base = kind == .image ? Kinds.baseName(ofImage: stem) : stem
                if base != stem {
                    // hero@2x.png names the asset hero.png, whichever scales it has.
                    for target in index.byFileName[base + candidate.dropFirst(stem.count)] ?? [] { found.append((target, "filename", true)); anyStrong = true }
                }
                if kind == .image {
                    // UIImage(named: "hero.png") also finds the image set hero.
                    for target in index.byName[base] ?? [] where records[target].entry != nil && records[target].kind == .image {
                        found.append((target, "filename", true))
                        anyStrong = true
                    }
                }
            }
        }
        for candidate in all {
            if !anyStrong { for target in index.byLower[candidate.lowercased()] ?? [] { found.append((target, "case", false)) } }
            for target in index.bySequence[candidate] ?? [] { found.append((target, "numbered", false)) }
            var atlas = candidate
            for ending in [".atlas", ".spriteatlas"] where atlas.hasSuffix(ending) { atlas = String(atlas.dropLast(ending.count)) }
            for target in index.byAtlas[atlas] ?? [] { found.append((target, "atlas", false)) }
        }
        return found
    }

    /// Whether a name fits the fixed parts of a text built at run time, and whether only digits fill the gaps.
    static func fits(_ name: String, _ parts: [String]) -> (fits: Bool, digits: Bool) {
        guard parts.count > 1, let first = parts.first, let last = parts.last else { return (false, false) }
        guard name.count >= first.count + last.count, name.hasPrefix(first), name.hasSuffix(last) else { return (false, false) }
        var rest = name.dropFirst(first.count).dropLast(last.count)
        var digits = true
        for part in parts.dropFirst().dropLast() {
            guard !part.isEmpty else { continue }
            guard let range = rest.range(of: part) else { return (false, false) }
            let gap = rest[rest.startIndex..<range.lowerBound]
            if gap.isEmpty || !gap.allSatisfy(\.isNumber) { digits = false }
            rest = rest[range.upperBound...]
        }
        if rest.isEmpty || !rest.allSatisfy(\.isNumber) { digits = false }
        return (true, digits)
    }

    /// The assets a text built at run time could name. Always a guess.
    func patternMatches(_ parts: [String]) -> [(target: Int, kind: String)] {
        let gap = "\u{0}"
        let joined = parts.joined(separator: gap)
        var folder = "", namePart = joined
        if let slash = joined.lastIndex(of: "/") {
            folder = String(joined[..<slash])
            namePart = String(joined[joined.index(after: slash)...])
        }
        var nameParts = namePart.components(separatedBy: gap)
        guard nameParts.count > 1 else { return [] }
        var fixed = nameParts.reduce(0) { $0 + $1.count }
        var bareParts: [String]?
        var isPicture = false
        if let last = nameParts.last, let dot = last.lastIndex(of: "."), let kind = Kinds.kind(ofFile: "x" + last) {
            // The text ends in an extension: it names files.
            var bare = nameParts
            bare[bare.count - 1] = String(last[..<dot])
            if Kinds.wrappers.contains(Paths.ext("x" + last)), let inner = bare[bare.count - 1].lastIndex(of: ".") {
                bare[bare.count - 1] = String(bare[bare.count - 1][..<inner])
            }
            fixed = bare.reduce(0) { $0 + $1.count }
            bareParts = bare
            isPicture = kind == .image
        }
        let folderIsFixed = !folder.isEmpty && !folder.contains(gap)
        if fixed == 0, !folderIsFixed { return [] }
        if bareParts == nil, nameParts.allSatisfy(\.isEmpty) { nameParts = ["", ""] }
        var found: [(Int, String)] = []
        // Only the assets whose names start or end as the text does are looked at.
        var some: Set<Int>?
        func narrow(_ table: NameTable, _ parts: [String]) {
            guard let first = parts.first, let last = parts.last, let fitting = table.records(prefix: first, suffix: last) else { return }
            some = (some ?? []).union(fitting)
        }
        if (nameParts.first ?? "") != "" || (nameParts.last ?? "") != "" {
            some = []
            if let bareParts {
                narrow(fileNameTable, nameParts)
                if isPicture, (bareParts.first ?? "") != "" || (bareParts.last ?? "") != "" { narrow(nameTable, bareParts) } else if isPicture { some = nil }
            } else {
                narrow(nameTable, nameParts)
            }
        }
        for number in some?.sorted() ?? Array(records.indices) {
            let record = records[number]
            var best: (fits: Bool, digits: Bool) = (false, false)
            func tryAll(_ names: Set<String>, _ parts: [String]) {
                for name in names {
                    let result = Analysis.fits(name, parts)
                    if result.fits { best = (true, best.digits || result.digits) }
                }
            }
            if let bareParts {
                tryAll(record.fileNames, nameParts)
                if record.entry != nil, isPicture, record.kind == .image { tryAll(record.names, bareParts) }
            } else {
                tryAll(record.names, nameParts)
            }
            guard best.fits else { continue }
            if fixed >= 3 {
                found.append((number, best.digits ? "numbered" : "pattern"))
            } else if fixed >= 1 {
                if best.digits { found.append((number, "numbered")) }
            } else if record.files.contains(where: { Paths.parent($0) == folder || Paths.parent($0).hasSuffix("/" + folder) }) {
                found.append((number, "pattern"))
            }
        }
        return found
    }

    private func refer(keep: [Glob]) throws {
        var wanted: Set<String> = [], symbols: Set<String> = []
        for record in records {
            wanted.formUnion(record.identifiers)
            symbols.formUnion(record.symbolKeys)
        }

        var sources: [WalkedFile] = [], tooLarge: [String] = []
        for file in tree.files where !file.isPackage && Kinds.languages[Paths.ext(file.path)] != nil {
            if file.size > Kinds.largestSource { tooLarge.append(file.path) } else { sources.append(file) }
        }
        if !tooLarge.isEmpty {
            notes.append("\(tooLarge.count) file\(tooLarge.count == 1 ? "" : "s") over \(readableBytes(Kinds.largestSource)) not read for references: \(tooLarge.prefix(5).joined(separator: ", "))")
        }
        var readings = [FileReading](repeating: FileReading(), count: sources.count)
        let root = self.root
        readings.withUnsafeMutableBufferPointer { buffer in
            let slots = UncheckedSlots(buffer: buffer)
            DispatchQueue.concurrentPerform(iterations: sources.count) { number in
                slots.buffer[number] = Analysis.read(root.appendingPathComponent(sources[number].path), path: sources[number].path, wanted: wanted, symbols: symbols)
            }
        }

        var seen: Set<String> = []
        func add(_ edge: Edge) {
            guard edge.source != edge.target else { return }  // a file that holds its own name does not use itself
            guard seen.insert("\(edge.file)\u{0}\(edge.target)\u{0}\(edge.kind)\u{0}\(edge.line)").inserted else { return }
            records[edge.target].incoming.append(edge)
        }
        // Files that go together under one name.
        var byEnding: [String: [Int]] = [:]
        for (number, record) in records.enumerated() where record.catalog == nil { byEnding[Paths.ext(record.path), default: []].append(number) }
        for set in Kinds.sets {
            let targets = byEnding[set.to] ?? []
            guard !targets.isEmpty else { continue }
            var places: [String: [Int]] = [:]
            for target in targets {
                let path = records[target].path
                places[set.anywhere ? Paths.stem(Paths.last(path)) : Paths.join(Paths.parent(path), Paths.stem(Paths.last(path))), default: []].append(target)
            }
            for file in tree.files where !file.isPackage && Paths.ext(file.path) == set.from {
                let stem = Paths.stem(Paths.last(file.path))
                let all = places[set.anywhere ? stem : Paths.join(Paths.parent(file.path), stem)] ?? []
                // Of several with the name, the one in the same folder is the one meant.
                let near = all.filter { Paths.parent(records[$0].path) == Paths.parent(file.path) }
                for target in near.isEmpty ? all : near {
                    add(Edge(file: file.path, source: fileIndex[file.path], target: target, line: 0, kind: "set", strong: true, text: Paths.last(records[target].path)))
                }
            }
        }
        func note(_ text: String, _ file: String) {
            for candidate in Analysis.candidates(text) {
                if let known = mentioned[candidate] {
                    if known.first != file, !known.more { mentioned[candidate] = (known.first, true) }
                } else {
                    mentioned[candidate] = (file, false)
                }
            }
        }
        var patternUses: [String: [(file: String, source: Int?, line: Int)]] = [:], patternOrder: [[String]] = []
        /// Patterns that come from a whole name and not from a name put together: they do not speak for the names packed in a sheet.
        var wholeNames: Set<String> = []

        for (number, reading) in readings.enumerated() {
            let file = sources[number].path
            let source = index.byFile[file]
            if reading.isInfoPlist, let source { records[source].convention = records[source].convention ?? "an Info.plist, read by the system" }
            if !reading.packed.isEmpty { sheets.append((file, reading.packed)) }
            for mention in reading.mentions {
                if let parts = mention.parts {
                    let key = parts.joined(separator: "\u{0}")
                    if patternUses[key] == nil { patternOrder.append(parts) }
                    if patternUses[key]?.last?.file != file { patternUses[key, default: []].append((file, source, mention.line)) }
                    continue
                }
                note(mention.text, file)
                if mention.weak {
                    for match in matches(mention.text) where match.strong {
                        add(Edge(file: file, source: source, target: match.target, line: mention.line, kind: "enum", strong: false, text: mention.text))
                    }
                    continue
                }
                if mention.lookup != nil { lookups.append((file, mention)) }
                let found = matches(mention.text)
                for match in found {
                    add(Edge(file: file, source: source, target: match.target, line: mention.line, kind: match.kind, strong: match.strong, text: mention.text))
                }
                // `prize.png` when there is no such file, and `prize_01.png` and `prize_gold.png` are there: the program adds the rest.
                if found.isEmpty, mention.text.count <= 80, !mention.text.contains("%"), !mention.text.contains("*") {
                    let name = Paths.last(mention.text), stem = Kinds.assetStem(name)
                    if stem.count >= 4, Kinds.kind(ofFile: name) != nil {
                        let parts = [stem, String(name.dropFirst(stem.count))]
                        let key = parts.joined(separator: "\u{0}")
                        if patternUses[key] == nil {
                            patternOrder.append(parts)
                            wholeNames.insert(key)
                        }
                        if patternUses[key]?.last?.file != file { patternUses[key, default: []].append((file, source, mention.line)) }
                    }
                }
                // "icon_" + name, name + "_selected", "sounds/" + file: one fixed end of a name put together when the program runs.
                let text = mention.text
                if text.count >= 3, text.count <= 60, let last = text.last, let first = text.first {
                    var parts: [String]?
                    if "_-/".contains(last) { parts = [text, ""] } else if "_-".contains(first) { parts = ["", text] }
                    if let parts {
                        let key = parts.joined(separator: "\u{0}")
                        if patternUses[key] == nil { patternOrder.append(parts) }
                        if patternUses[key]?.last?.file != file { patternUses[key, default: []].append((file, source, mention.line)) }
                    }
                }
            }
            for symbol in reading.symbols {
                symbolsSeen.insert(symbol.key)
                for target in index.bySymbol[symbol.key] ?? [] {
                    let fitsKind = symbol.isColor.map { $0 == (records[target].kind == .color) } ?? true
                    add(Edge(file: file, source: source, target: target, line: symbol.line, kind: "symbol", strong: symbol.anchored && fitsKind, text: symbol.key))
                }
            }
            for (name, line) in reading.identifiers.sorted(by: { $0.key < $1.key }) {
                for target in index.byIdentifier[name] ?? [] {
                    add(Edge(file: file, source: source, target: target, line: line, kind: "class", strong: true, text: name))
                }
            }
        }
        // What compiled code names. A file name is as good as one in the source; a bare name may be a method or a symbol, and is a guess.
        var binaryNames = 0
        for binary in binaries {
            for text in Binary.strings(of: binary.url) {
                if let parts = Readers.formatParts(text) {
                    // A compiled file is full of formats of every library in it, for logs and keys. One with no word in it
                    // (`%@_%@_%@`) fits half the assets and says nothing; in source it would at least be the project's own.
                    guard parts.joined().unicodeScalars.filter({ CharacterSet.alphanumerics.contains($0) }).count >= 3 else { continue }
                    let key = parts.joined(separator: "\u{0}")
                    if patternUses[key] == nil { patternOrder.append(parts) }
                    if patternUses[key]?.last?.file != binary.shown { patternUses[key, default: []].append((binary.shown, nil, -1)) }
                    continue
                }
                let found = matches(text)
                guard !found.isEmpty else { continue }
                note(text, binary.shown)
                binaryNames += 1
                for match in found {
                    add(Edge(file: binary.shown, source: nil, target: match.target, line: -1, kind: "binary",
                             strong: match.strong && ["filename", "path"].contains(match.kind), text: text))
                }
            }
        }
        if !binaries.isEmpty {
            notes.append("compiled code read as well: \(binaries.count) file\(binaries.count == 1 ? "" : "s"), \(binaryNames) name\(binaryNames == 1 ? "" : "s") of assets in \(binaries.count == 1 ? "it" : "them")")
        }
        patterns = patternOrder.filter { !wholeNames.contains($0.joined(separator: "\u{0}")) }
        for parts in patternOrder {
            let found = patternMatches(parts)
            guard !found.isEmpty else { continue }
            for use in patternUses[parts.joined(separator: "\u{0}")] ?? [] {
                for match in found {
                    add(Edge(file: use.file, source: use.source, target: match.target, line: use.line, kind: match.kind, strong: false, text: parts.joined(separator: "*")))
                }
            }
        }

        for project in projects {
            for setting in project.settings {
                note(setting.value, project.file)
                for match in matches(setting.value) where match.strong {
                    add(Edge(file: project.file, source: nil, target: match.target, line: 0, kind: "setting", strong: true, text: "\(setting.key) = \(setting.value)"))
                }
            }
            if project.includesAllAppIcons {
                for (number, record) in records.enumerated() where record.type == "appiconset" || record.type == "icon" {
                    add(Edge(file: project.file, source: nil, target: number, line: 0, kind: "setting", strong: true, text: "ASSETCATALOG_COMPILER_INCLUDE_ALL_APPICON_ASSETS = YES"))
                }
            }
        }
        if projects.isEmpty {
            // Which icon and which accent colour an app uses is said by a project. With none to read, they are not held against the folder.
            for record in records where record.convention == nil {
                if record.kind == .icon || record.type == "launchimage" || (record.type == "colorset" && record.name == "AccentColor") {
                    record.convention = "named by a build setting, and there is no project in the folder to read it from"
                }
            }
        }
        for (number, record) in records.enumerated() {
            if let convention = record.convention {
                add(Edge(file: record.path, source: nil, target: number, line: -1, kind: "convention", strong: true, text: convention))
            }
            if let glob = keep.first(where: { $0.matches(path: record.path) || $0.matches(name: record.name) }) {
                add(Edge(file: Configuration.fileName, source: nil, target: number, line: -1, kind: "keep", strong: true, text: glob.pattern))
            }
        }
    }

    private(set) lazy var nameTable = NameTable(records.enumerated().flatMap { number, record in record.names.map { ($0, number) } })
    private(set) lazy var fileNameTable = NameTable(records.enumerated().flatMap { number, record in record.fileNames.map { ($0, number) } })

    /// Marks what can be reached. A reference from an asset counts only when that asset is reached itself:
    /// a picture named only by a level file that nothing loads is as unused as the level file.
    private func reach() {
        var outgoing: [Int: [(target: Int, strong: Bool)]] = [:]
        for (number, record) in records.enumerated() {
            for edge in record.incoming { if let source = edge.source { outgoing[source, default: []].append((number, edge.strong)) } }
        }
        func spread(from start: Set<Int>, strongOnly: Bool) -> Set<Int> {
            var live = start, queue = start.sorted()
            while let next = queue.popLast() {
                for edge in outgoing[next] ?? [] where (edge.strong || !strongOnly) && live.insert(edge.target).inserted { queue.append(edge.target) }
            }
            return live
        }
        var strongStart: Set<Int> = [], anyStart: Set<Int> = []
        for (number, record) in records.enumerated() {
            for edge in record.incoming where edge.source == nil {
                anyStart.insert(number)
                if edge.strong { strongStart.insert(number) }
            }
        }
        let used = spread(from: strongStart, strongOnly: true)
        let likely = spread(from: used.union(anyStart), strongOnly: false)
        var finder = LineFinder(root: root)
        for (number, record) in records.enumerated() {
            record.status = used.contains(number) ? .used : (likely.contains(number) ? .likelyUsed : .unused)
            record.incoming.sort {
                ($0.strong ? 0 : 1, $0.file, $0.line, $0.kind, $0.text) < ($1.strong ? 0 : 1, $1.file, $1.line, $1.kind, $1.text)
            }
        }
        // The line of a reference in a parsed file is looked up only for what is shown.
        for record in records {
            for position in record.incoming.indices.prefix(Analysis.shown) where record.incoming[position].line == 0 {
                let edge = record.incoming[position]
                let text = edge.kind == "setting" ? String(edge.text.split(separator: " ").last ?? "") : (edge.text.split(separator: "*").first.map(String.init) ?? edge.text)
                record.incoming[position].line = finder.line(of: text, in: edge.file)
            }
        }
    }

    static let shown = 50

    func evidence(of record: Record, limit: Int = Analysis.shown) -> [Evidence] {
        record.incoming.prefix(limit).map { edge in
            let dead = edge.source.map { records[$0].status == .unused } ?? false
            return Evidence(file: edge.file, line: edge.line > 0 ? edge.line : nil, kind: edge.kind, strength: edge.strong ? "strong" : "weak",
                            text: edge.text, fromUnused: dead ? true : nil)
        }
    }

    // MARK: What a scan gives

    public var assets: [AssetState] {
        records.map { AssetState(asset: $0.asset, status: $0.status, references: $0.incoming.count, evidence: evidence(of: $0)) }
    }

    public var counts: [KindCount] {
        var counts: [AssetKind: KindCount] = [:]
        for record in records {
            var count = counts[record.kind] ?? KindCount(kind: record.kind)
            count.assets += 1
            count.bytes += record.bytes
            if record.status == .unused { count.unused += 1; count.unusedBytes += record.bytes }
            if record.status == .likelyUsed { count.likelyUsed += 1 }
            counts[record.kind] = count
        }
        return AssetKind.allCases.compactMap { counts[$0] }
    }

    /// The assets a text names: by path, by name, or by file name.
    public func assets(matching query: String) -> [AssetState] {
        let path = Paths.normalize(query) ?? query
        let all = assets
        let byPath = all.filter { $0.asset.path == path || $0.asset.files.contains(path) }
        if !byPath.isEmpty { return byPath }
        let numbers = Set((index.byName[query] ?? []) + (index.byFileName[query] ?? []))
        return numbers.sorted().map { all[$0] }
    }
}

/// Names in order, forwards and backwards, so that those with a given start or end are found without looking at all of them.
struct NameTable {
    private var forward: [(key: [UInt8], record: Int)]
    private var backward: [(key: [UInt8], record: Int)]

    init(_ names: [(String, Int)]) {
        forward = names.map { (Array($0.0.utf8), $0.1) }.sorted { $0.key.lexicographicallyPrecedes($1.key) }
        backward = names.map { (Array($0.0.utf8.reversed()), $0.1) }.sorted { $0.key.lexicographicallyPrecedes($1.key) }
    }

    private func starting(_ list: [(key: [UInt8], record: Int)], with prefix: [UInt8]) -> Set<Int> {
        var low = 0, high = list.count
        while low < high {
            let middle = (low + high) / 2
            if list[middle].key.lexicographicallyPrecedes(prefix) { low = middle + 1 } else { high = middle }
        }
        var found: Set<Int> = []
        while low < list.count, list[low].key.starts(with: prefix) {
            found.insert(list[low].record)
            low += 1
        }
        return found
    }

    /// The assets with a name that starts or ends so. Nil when neither end is given: any could fit.
    func records(prefix: String, suffix: String) -> Set<Int>? {
        if !prefix.isEmpty { return starting(forward, with: Array(prefix.utf8)) }
        if !suffix.isEmpty { return starting(backward, with: Array(suffix.utf8.reversed())) }
        return nil
    }
}

/// Lets the files be read side by side: each task writes one slot of its own.
private struct UncheckedSlots: @unchecked Sendable {
    let buffer: UnsafeMutableBufferPointer<FileReading>
}

/// Finds the line of a text in a file that was parsed and not read line by line.
struct LineFinder {
    let root: URL
    /// The bytes of each file and where each of its lines starts. Bytes, because a search over characters is far slower.
    private var files: [String: (bytes: [UInt8], starts: [Int])] = [:]

    init(root: URL) { self.root = root }

    mutating func line(of text: String, in file: String) -> Int {
        let needle = Array(text.utf8)
        guard !needle.isEmpty else { return 0 }
        if files[file] == nil {
            let data = (try? Data(contentsOf: root.appendingPathComponent(file))) ?? Data()
            let bytes = data.prefix(1024).contains(0) ? [] : Array(data)
            var starts = [0]
            for (offset, byte) in bytes.enumerated() where byte == 10 { starts.append(offset + 1) }
            files[file] = (bytes, starts)
        }
        guard let (bytes, starts) = files[file], bytes.count >= needle.count else { return 0 }
        func isWord(_ byte: UInt8) -> Bool {
            (byte >= 48 && byte <= 57) || (byte >= 65 && byte <= 90) || (byte >= 97 && byte <= 122) || byte == 95 || byte >= 128
        }
        func line(at offset: Int) -> Int {
            var low = 0, high = starts.count
            while low + 1 < high {
                let middle = (low + high) / 2
                if starts[middle] <= offset { low = middle } else { high = middle }
            }
            return low + 1
        }
        // The text as a whole word first: `Launch` is in `UILaunchScreen` too.
        var loose = 0
        let found: Int = bytes.withUnsafeBytes { hay in
            needle.withUnsafeBytes { pin in
                var from = 0
                while from + needle.count <= bytes.count,
                      let hit = memmem(hay.baseAddress! + from, bytes.count - from, pin.baseAddress!, needle.count) {
                    let offset = hay.baseAddress!.distance(to: UnsafeRawPointer(hit))
                    if loose == 0 { loose = line(at: offset) }
                    let end = offset + needle.count
                    if !(offset > 0 && isWord(bytes[offset - 1])), !(end < bytes.count && isWord(bytes[end])) { return line(at: offset) }
                    from = offset + 1
                }
                return 0
            }
        }
        return found > 0 ? found : loose
    }
}
