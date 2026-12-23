import Foundation

extension Analysis {
    /// What the strategies find, in a fixed order: by strategy, then by path.
    public func findings(strategies: [Strategy]? = nil, strict: Bool = false, kinds: Set<AssetKind> = []) -> [Finding] {
        let chosen = strategies ?? configuration.strategies ?? Strategy.defaults
        var all: [Finding] = []
        for strategy in Strategy.allCases where chosen.contains(strategy) {
            var found: [Finding]
            switch strategy {
            case .unused: found = unused(strict: strict)
            case .stray: found = stray()
            case .unbundled: found = unbundled()
            case .duplicates: found = duplicates()
            case .collisions: found = collisions()
            case .missing: found = missing()
            case .broken: found = broken()
            case .packed: found = packed()
            case .large: found = large()
            }
            if !kinds.isEmpty { found = found.filter { $0.kind.map(kinds.contains) ?? false } }
            if !bundleFiles.isEmpty, strategy.canDelete {
                for position in found.indices {
                    found[position].shippedBytes = shipped(found[position].files).reduce(0) { $0 + (bundleFiles[$1] ?? 0) }
                }
            }
            // What a dependency manager fetched is not the project's: nothing is found in it.
            if !tree.fetched.isEmpty { found = found.filter { dependency(of: $0.path) == nil } }
            if !tree.submodules.isEmpty {
                for position in found.indices { found[position].repository = repository(of: found[position].path) }
                if !repositoryFilter.isEmpty { found = found.filter { repositoryFilter.contains($0.repository ?? "") } }
            }
            all += found.sorted { ($0.path, $0.id) < ($1.path, $1.id) }
        }
        return all
    }

    public func report(strategies: [Strategy]? = nil, strict: Bool = false, kinds: Set<AssetKind> = []) -> Report {
        let chosen = strategies ?? configuration.strategies ?? Strategy.defaults
        let found = findings(strategies: chosen, strict: strict, kinds: kinds)
        var summary = Summary()
        summary.assets = records.count
        summary.bytes = records.reduce(0) { $0 + $1.bytes }
        summary.findings = found.count
        var counted: Set<String> = []
        for finding in found {
            var count = summary.strategies[finding.strategy.rawValue] ?? StrategyCount()
            count.findings += 1
            count.bytes += finding.bytes
            summary.strategies[finding.strategy.rawValue] = count
            if finding.deletable, finding.confidence == "certain", counted.insert(finding.path).inserted { summary.deletableBytes += finding.bytes }
        }
        if !bundleFiles.isEmpty {
            var names: Set<String> = []
            for finding in found where finding.deletable && finding.confidence == "certain" { names.formUnion(shipped(finding.files)) }
            summary.shippedBytes = names.reduce(0) { $0 + (bundleFiles[$1] ?? 0) }
        }
        var repositories: [Repository]?
        if !tree.submodules.isEmpty {
            var all = [Repository(path: ".", checkedOut: true)] + tree.submodules.map { Repository(path: $0.path, checkedOut: $0.checkedOut) }
            let place = Dictionary(uniqueKeysWithValues: all.enumerated().map { ($1.path, $0) })
            for record in records {
                let number = place[repository(of: record.path) ?? "."] ?? 0
                all[number].assets += 1
                all[number].bytes += record.bytes
            }
            var freed: Set<String> = []
            for finding in found {
                let number = place[finding.repository ?? "."] ?? 0
                all[number].findings += 1
                if finding.deletable, finding.confidence == "certain", freed.insert(finding.path).inserted { all[number].deletableBytes += finding.bytes }
            }
            repositories = all
        }
        var dependencies: [Dependency]?
        if !tree.fetched.isEmpty {
            var byPath: [String: Dependency] = [:]
            for record in records {
                guard let owner = dependency(of: record.path) else { continue }
                var entry = byPath[owner.path] ?? Dependency(name: owner.name, manager: owner.manager, path: owner.path)
                entry.assets += 1
                entry.bytes += record.bytes
                byPath[owner.path] = entry
            }
            dependencies = byPath.values.sorted { $0.path < $1.path }
        }
        return Report(root: folder, projects: projectPaths, strategies: Strategy.allCases.filter(chosen.contains), summary: summary, findings: found,
                      repositories: repositories, dependencies: dependencies, notes: notes, passed: nil, limits: nil)
    }

    private func finding(_ strategy: Strategy, _ record: Record, id: String? = nil, confidence: String = "certain", bytes: Int? = nil, message: String,
                         files: [String] = [], related: [String] = [], evidence: [Evidence] = []) -> Finding {
        Finding(id: id ?? "\(strategy.rawValue):\(record.path)", strategy: strategy, confidence: confidence, path: record.path, line: nil, name: record.name,
                kind: record.kind, bytes: bytes ?? record.bytes, message: message, deletable: strategy.canDelete, files: files, related: related, evidence: evidence)
    }

    // MARK: unused

    private func unused(strict: Bool) -> [Finding] {
        var found: [Finding] = []
        for record in records {
            switch record.status {
            case .used:
                continue
            case .likelyUsed:
                guard strict else { continue }
                let shown = evidence(of: record, limit: 5)
                let first = shown.first.map { " (\($0.kind) '\($0.text)' in \($0.file)\($0.line.map { ":\($0)" } ?? ""))" } ?? ""
                found.append(finding(.unused, record, confidence: "uncertain",
                                     message: "nothing names it; only a guess says it may be used\(first)", files: record.files, evidence: shown))
            case .unused:
                let shown = evidence(of: record, limit: 5)
                let referrers = Array(Set(record.incoming.map(\.file))).sorted()
                let message = referrers.isEmpty
                    ? "nothing refers to it"
                    : "only unused assets refer to it: \(referrers.prefix(3).joined(separator: ", "))\(referrers.count > 3 ? " and \(referrers.count - 3) more" : "")"
                found.append(finding(.unused, record, message: message, files: record.files, related: referrers, evidence: shown))
            }
        }
        return found
    }

    // MARK: stray, broken

    private func size(_ path: String) -> Int {
        ((try? FileManager.default.attributesOfItem(atPath: root.appendingPathComponent(path).path))?[.size] as? NSNumber)?.intValue ?? 0
    }

    private func stray() -> [Finding] {
        var found: [Finding] = []
        for record in records {
            for name in record.entry?.stray ?? [] {
                let path = Paths.join(record.path, name)
                found.append(Finding(id: "stray:\(path)", strategy: .stray, confidence: "certain", path: path, line: nil, name: record.name, kind: record.kind,
                                     bytes: size(path), message: "the Contents.json of \(Paths.last(record.path)) does not name it, so it is not built into the app",
                                     deletable: true, files: [path], related: [], evidence: []))
            }
        }
        return found
    }

    private func broken() -> [Finding] {
        records.compactMap { record in
            guard let problems = record.entry?.problems, !problems.isEmpty else { return nil }
            return finding(.broken, record, bytes: 0, message: problems.joined(separator: "; "))
        }
    }

    // MARK: unbundled

    private func unbundled() -> [Finding] {
        guard !projects.isEmpty else { return [] }
        var found: [Finding] = [], catalogs: Set<String> = []
        // The folders of which some target builds a file. A folder the project builds nothing of is filled by other means
        // (a build script, a download, another platform), and what is in it is not the project's to miss.
        var builtFolders: Set<String> = []
        for project in projects { for (path, targets) in project.members where !targets.isEmpty { builtFolders.insert(Paths.parent(path)) } }
        for record in records where record.targets.isEmpty && record.convention == nil && !record.kind.needsMembership {
            let place = record.catalog ?? record.path
            guard builtByProject(place) == true else { continue }
            guard record.inProject || builtFolders.contains(Paths.parent(place)) else { continue }
            // A picture only a document shows is where it should be: next to the document, outside the app.
            let writers = Set(record.incoming.filter(\.strong).map { Paths.ext($0.file) })
            if !writers.isEmpty, writers.isSubset(of: ["md", "markdown"]) { continue }
            let reason = record.inProject ? "the project lists it, but no target builds it, so it is not in the app"
                : "no target builds it, though the project builds other files of its folder, so it is not in the app"
            if let catalog = record.catalog {
                // One finding for a catalog that is left out, not one for each of its sets.
                guard catalogs.insert(catalog).inserted else { continue }
                let inside = records.filter { $0.catalog == catalog }
                found.append(Finding(id: "unbundled:\(catalog)", strategy: .unbundled, confidence: "certain", path: catalog, line: nil, name: Paths.stem(catalog),
                                     kind: record.kind, bytes: inside.reduce(0) { $0 + $1.bytes }, message: reason + " (\(inside.count) sets)",
                                     deletable: false, files: [], related: [], evidence: []))
            } else {
                found.append(finding(.unbundled, record, message: reason))
            }
        }
        return found
    }

    // MARK: duplicates

    private func filesInside(_ folder: String) -> [String] {
        var all: [String] = []
        let url = root.appendingPathComponent(folder)
        for name in ((try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []).sorted() where !name.hasPrefix(".") && name != "Contents.json" {
            var isFolder: ObjCBool = false
            let path = Paths.join(folder, name)
            guard FileManager.default.fileExists(atPath: url.appendingPathComponent(name).path, isDirectory: &isFolder) else { continue }
            if isFolder.boolValue { all += filesInside(path) } else { all.append(path) }
        }
        return all
    }

    private func duplicates() -> [Finding] {
        var bySize: [Int: [(path: String, record: Record)]] = [:]
        for record in records where !record.isPackage {
            for path in record.entry != nil ? filesInside(record.path) : record.files {
                let bytes = size(path)
                if bytes > 0 { bySize[bytes, default: []].append((path, record)) }
            }
        }
        var found: [Finding] = []
        for (bytes, files) in bySize where files.count > 1 {
            // Only files of one size can be the same, so only those are read.
            var byHash: [String: [(path: String, record: Record)]] = [:]
            for file in files {
                if let hash = sha256(of: root.appendingPathComponent(file.path)) { byHash[hash, default: []].append(file) }
            }
            for (_, same) in byHash where same.count > 1 {
                let sorted = same.sorted { $0.path < $1.path }
                let first = sorted[0]
                found.append(Finding(id: "duplicates:\(first.path)", strategy: .duplicates, confidence: "certain", path: first.path, line: nil, name: first.record.name,
                                     kind: first.record.kind, bytes: bytes * (sorted.count - 1),
                                     message: "\(sorted.count) files have the same bytes; one would do, and \(readableBytes(bytes * (sorted.count - 1))) would go",
                                     deletable: false, files: [], related: sorted.dropFirst().map(\.path), evidence: []))
            }
        }
        return found
    }

    // MARK: collisions

    private func meet(_ first: Record, _ second: Record) -> Bool {
        if projects.isEmpty { return true }
        return !first.targets.isDisjoint(with: second.targets)
    }

    private func collisions() -> [Finding] {
        var groups: [String: [Record]] = [:], order: [String] = []
        func add(_ key: String, _ record: Record) {
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(record)
        }
        for record in records {
            if let entry = record.entry {
                // A texture of a sprite atlas is asked for through its atlas.
                if entry.atlas == nil { add("\(record.kind == .icon ? "icon" : record.kind.rawValue) named \(entry.fullName)", record) }
                continue
            }
            guard !projects.isEmpty, !record.isLocalized, record.atlas == nil, !projects.contains(where: { $0.keepsFolders(of: record.path) }) else { continue }
            // Loose files land side by side in the bundle: two of one name cannot both be there.
            for name in record.fileNames.sorted() where name == Paths.last(record.path) { add("file \(name)", record) }
            if record.kind == .image { add("image named \(record.name)", record) }
        }
        var found: [Finding] = [], seen: Set<String> = []
        for key in order {
            guard let group = groups[key], group.count > 1 else { continue }
            // A picture next to an image set of its name is a collision; two loose pictures of one name are one only as files.
            if key.hasPrefix("image named"), !group.contains(where: { $0.entry != nil }) { continue }
            var clash: [Record] = []
            for record in group where group.contains(where: { $0 !== record && meet($0, record) }) { clash.append(record) }
            guard clash.count > 1 else { continue }
            let paths = clash.map(\.path).sorted()
            guard seen.insert(paths.joined(separator: "\u{0}")).inserted else { continue }
            let first = clash.sorted { $0.path < $1.path }[0]
            found.append(finding(.collisions, first, id: "collisions:\(key.replacingOccurrences(of: " named ", with: ":").replacingOccurrences(of: "file ", with: "file:"))",
                                 bytes: 0, message: "\(clash.count) assets answer to the \(key) in the same target; only one of them is loaded",
                                 related: Array(paths.dropFirst())))
        }
        return found
    }

    // MARK: missing

    private func missing() -> [Finding] {
        var found: [Finding] = [], seen: Set<String> = []
        let lower: [String: String] = {
            var map: [String: String] = [:]
            for record in records {
                for name in record.names.union(record.fileNames).sorted() where map[name.lowercased()] == nil { map[name.lowercased()] = name }
            }
            for name in tree.fileNames.sorted() where map[name.lowercased()] == nil { map[name.lowercased()] = name }
            return map
        }()
        // A frame of a sprite sheet is there, though no file has its name.
        var packedNames: Set<String> = []
        for sheet in sheets { for name in sheet.names { packedNames.formUnion([name, Kinds.assetStem(name)]) } }
        for (file, mention) in lookups {
            guard let lookup = mention.lookup, !mention.text.contains("://") else { continue }
            if Analysis.candidates(mention.text).contains(where: packedNames.contains) { continue }
            let text = mention.text
            let last = Paths.last(text.replacingOccurrences(of: "\\", with: "/"))
            // `menu.png` with a folder `menu` in the tree: a sheet packed from that folder when the app is built.
            if tree.folderNames.contains(Kinds.assetStem(last)) || tree.folderNames.contains(last) { continue }
            var kind: AssetKind?, what = "asset", present = false, wanted = last
            func named(_ fits: @escaping (Record) -> Bool) -> Bool {
                var names = Analysis.candidates(text)
                if let fileKind = Kinds.kind(ofFile: last) {
                    let stem = Kinds.assetStem(last)
                    names.append(fileKind == .image ? Kinds.baseName(ofImage: stem) : stem)
                    names.append(Kinds.baseName(ofImage: stem) + last.dropFirst(stem.count))
                }
                return names.contains { name in (namesIndex[name] ?? []).contains { fits(records[$0]) } }
            }
            switch lookup {
            case .image:
                kind = .image; what = "image"
                present = named { $0.kind == .image || $0.kind == .icon }
            case .color:
                kind = .color; what = "colour"
                present = named { $0.kind == .color }
            case .data:
                kind = .data; what = "data set"
                present = named { $0.type == "dataset" }
            case .atlas:
                kind = .image; what = "sprite atlas"
                let name = text.hasSuffix(".atlas") ? String(text.dropLast(6)) : text
                present = records.contains { $0.atlas == name } || tree.stems.contains(name)
            case .file:
                kind = Kinds.kind(ofFile: last); what = "file"
                present = named { _ in true } || tree.fileNames.contains(last) || (Paths.ext(last).isEmpty && tree.stems.contains(last))
            case .resource(let ext):
                // Only the extensions of assets are held to account: a compiled model or a nib has another name on disk.
                let full = ext.map { $0.isEmpty ? last : "\(last).\($0)" } ?? last
                guard let fileKind = Kinds.kind(ofFile: full) else { continue }
                kind = fileKind; what = "resource"; wanted = full
                present = tree.fileNames.contains(full) || namesIndex[full] != nil || (fileKind == .image && named { $0.kind == .image })
            }
            guard !present else { continue }
            let id = "missing:\(file):\(mention.line):\(text)"
            guard seen.insert(id).inserted else { continue }
            var message = "the code asks for the \(what) '\(wanted)', and nothing in the scanned folder has that name"
            if let near = lower[wanted.lowercased()] ?? lower[text.lowercased()], near != wanted {
                message += "; '\(near)' differs only in capitals, which works in the simulator and fails on a device"
            }
            found.append(Finding(id: id, strategy: .missing, confidence: "certain", path: file, line: mention.line > 0 ? mention.line : nil, name: wanted, kind: kind,
                                 bytes: 0, message: message, deletable: false, files: [], related: [], evidence: []))
        }
        return found
    }

    // MARK: packed

    private func isMentioned(_ name: String, outside file: String) -> Bool {
        var names = [name]
        if Kinds.kind(ofFile: name) != nil { names.append(Kinds.assetStem(name)) }
        for candidate in names {
            if let known = mentioned[candidate], known.first != file || known.more { return true }
            if symbolsSeen.contains(Readers.symbolKey(candidate)) { return true }
        }
        for parts in patterns where names.contains(where: { name in
            let result = Analysis.fits(name, parts)
            return result.fits && (parts.reduce(0) { $0 + $1.count } >= 3 || result.digits)
        }) { return true }
        return false
    }

    private func packed() -> [Finding] {
        var found: [Finding] = []
        func add(_ record: Record, names: [(name: String, bytes: Int)], total: Int) {
            let idle = names.filter { !isMentioned($0.name, outside: record.path) }
            guard !idle.isEmpty, record.status != .unused else { return }
            let shown = idle.prefix(5).map(\.name).joined(separator: ", ") + (idle.count > 5 ? " and \(idle.count - 5) more" : "")
            found.append(finding(.packed, record, bytes: idle.reduce(0) { $0 + $1.bytes },
                                 message: "\(idle.count) of the \(total) names packed in it \(idle.count == 1 ? "is" : "are") not referred to anywhere: \(shown)",
                                 related: idle.map(\.name)))
        }
        let skeletons = Set(tree.files.lazy.filter { ["skel", "json"].contains(Paths.ext($0.path)) }.map { String($0.path.dropLast(Paths.ext($0.path).count)) })
        for sheet in sheets {
            // The regions of a Spine atlas are named by its skeleton, which is not text.
            if Paths.ext(sheet.file) == "atlas", skeletons.contains(String(sheet.file.dropLast(5))) { continue }
            guard let number = fileIndex[sheet.file] else { continue }
            add(records[number], names: sheet.names.map { ($0, 0) }, total: sheet.names.count)
        }
        for record in records where record.type == "car" && !record.path.contains(".bundle/") {
            do {
                let entries = try Car.entries(of: root.appendingPathComponent(record.path).path)
                add(record, names: entries.map { ($0.name, $0.bytes) }, total: entries.count)
            } catch {
                noteOnce("\(record.path) was not read: \((error as? Failure)?.description ?? "\(error)")")
            }
        }
        return found
    }

    // MARK: large

    private func large() -> [Finding] {
        let limit = configuration.largeBytes
        return records.filter { $0.bytes >= limit }.map {
            finding(.large, $0, message: "\(readableBytes($0.bytes)) is over the limit of \(readableBytes(limit))")
        }
    }
}
