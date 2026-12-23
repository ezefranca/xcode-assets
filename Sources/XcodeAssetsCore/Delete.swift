import Foundation

public struct Removal: Codable, Equatable {
    public let id: String
    public let files: [String]
    public let bytes: Int
    /// The git submodule the files were in, if any: the deletion is to be committed there.
    public var repository: String? = nil
}

public struct Skipped: Codable, Equatable {
    public let id: String
    public let reason: String
}

public struct ProjectEdit: Codable, Equatable {
    public let project: String
    /// File references and build files taken out of the project.
    public let removedObjects: Int
}

public struct DeleteReport: Codable, Equatable {
    public var root: String
    /// True when nothing was touched: this is what would happen.
    public var dryRun: Bool
    public var removed: [Removal] = []
    public var skipped: [Skipped] = []
    public var projects: [ProjectEdit] = []
    public var bytes = 0
    /// Where the files went, when they were moved and not deleted.
    public var movedTo: String?
    public var notes: [String] = []
}

/// What to delete. Something has to be named: there is no "everything" by default.
public struct DeleteRequest {
    public var strategies: [Strategy] = []
    public var ids: [String] = []
    /// Also what is only probably unused.
    public var includeUncertain = false
    public var dryRun = false
    /// Move the files here, keeping their paths, in place of deleting them.
    public var moveTo: String?
    /// Leave the Xcode projects as they are.
    public var keepProjectReferences = false
    /// Also delete inside git submodules: each is another repository, and the deletion is a change to make there.
    public var submodules = false
    /// Delete though a submodule is not checked out, and so though the references from it were not seen.
    public var allowMissingSubmodules = false

    public init() {}
}

extension Analysis {
    /// Ids from a plan: the JSON a scan printed, or a list of ids.
    public static func planIDs(file: String) throws -> [String] {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: file)) else { throw Failure("no such plan: \(file)") }
        let object = try? JSONSerialization.jsonObject(with: data)
        if let list = object as? [String] { return list }
        if let report = object as? [String: Any], let findings = report["findings"] as? [[String: Any]] {
            return findings.compactMap { $0["id"] as? String }
        }
        throw Failure("\(file) is not a plan: it must be what `scan --json` printed, or a JSON list of ids")
    }

    /// Deletes what the request names, out of what this scan found. The scan is always this run's own:
    /// an id of an older scan that is no longer a finding is skipped, never trusted.
    public func delete(_ request: DeleteRequest, kinds: Set<AssetKind> = []) throws -> DeleteReport {
        for strategy in request.strategies where !strategy.canDelete {
            throw Failure("the \(strategy.rawValue) strategy only flags; delete acts on \(Strategy.allCases.filter(\.canDelete).map(\.rawValue).joined(separator: " and "))")
        }
        guard !request.strategies.isEmpty || !request.ids.isEmpty else {
            throw Failure("say what to delete: --strategy unused, --id <id>, or --plan <file>")
        }
        var report = DeleteReport(root: folder, dryRun: request.dryRun)
        if !missingSubmodules.isEmpty, !request.allowMissingSubmodules {
            let names = missingSubmodules.joined(separator: ", ")
            let reason = "\(missingSubmodules.count == 1 ? "the submodule \(names) is" : "the submodules \(names) are") not checked out, so what refers to an asset from there was not seen"
            guard request.dryRun else {
                throw Failure("\(reason); check out (git submodule update --init), leave out with --exclude, or pass --allow-missing-submodules")
            }
            report.notes.append("\(reason): a real delete is refused until that is settled")
        }
        let found = findings(strategies: Strategy.allCases, strict: request.includeUncertain, kinds: kinds)
        let byID = Dictionary(found.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var chosen: [Finding] = []
        var taken: Set<String> = []
        for finding in found where request.strategies.contains(finding.strategy) && taken.insert(finding.id).inserted { chosen.append(finding) }
        for id in request.ids where !taken.contains(id) {
            if let finding = byID[id] {
                taken.insert(id)
                chosen.append(finding)
            } else {
                report.skipped.append(Skipped(id: id, reason: "not a finding of this scan: it was fixed, it is used now, or the id is wrong"))
            }
        }
        var destination: URL?
        if let moveTo = request.moveTo {
            let url = URL(fileURLWithPath: moveTo).standardizedFileURL
            if Paths.isInside(url.path, root.path) && !Paths.last(url.path).hasPrefix(".") {
                throw Failure("--move-to must be outside the scanned folder, or a folder whose name starts with a dot: the files would be found again as assets")
            }
            destination = url
            report.movedTo = moveTo
        }

        var gone: Set<String> = []
        for finding in chosen.sorted(by: { ($0.strategy.rawValue, $0.path) < ($1.strategy.rawValue, $1.path) }) {
            guard finding.deletable else {
                report.skipped.append(Skipped(id: finding.id, reason: "the \(finding.strategy.rawValue) strategy only flags"))
                continue
            }
            if finding.confidence != "certain", !request.includeUncertain {
                report.skipped.append(Skipped(id: finding.id, reason: "uncertain: pass --include-uncertain to delete it"))
                continue
            }
            // Naming a submodule with --repository is saying yes to deleting in it.
            if let repository = finding.repository, !request.submodules, !repositoryFilter.contains(repository) {
                report.skipped.append(Skipped(id: finding.id, reason: "in the submodule \(repository), a repository of its own: pass --submodules, or --repository \(repository), to delete there"))
                continue
            }
            let files = finding.files.filter { file in !gone.contains(where: { Paths.isInside(file, $0) }) }
            guard !files.isEmpty else { continue }
            if !request.dryRun {
                do {
                    for file in files {
                        guard let safe = Paths.normalize(file), safe == file, !file.isEmpty else { throw Failure("not a path inside the folder: \(file)") }
                        let url = root.appendingPathComponent(file)
                        if let destination {
                            let target = destination.appendingPathComponent(file)
                            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                            try FileManager.default.moveItem(at: url, to: target)
                        } else {
                            try FileManager.default.removeItem(at: url)
                        }
                    }
                } catch {
                    report.skipped.append(Skipped(id: finding.id, reason: "could not be removed: \((error as? Failure)?.description ?? error.localizedDescription)"))
                    continue
                }
            }
            gone.formUnion(files)
            report.removed.append(Removal(id: finding.id, files: files, bytes: finding.bytes, repository: finding.repository))
            report.bytes += finding.bytes
        }

        let touched = Set(report.removed.compactMap(\.repository)).sorted()
        if !touched.isEmpty {
            report.notes.append("files \(request.dryRun ? "would go" : "went") from \(touched.count == 1 ? "the submodule" : "the submodules") \(touched.joined(separator: ", ")): commit there first, then the new commit of the submodule here")
        }
        if !request.keepProjectReferences, !gone.isEmpty {
            for project in projects {
                let url = root.appendingPathComponent(project.file)
                guard let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
                guard let edited = project.removingReferences(to: gone, text: text) else {
                    if !text.hasPrefix("// !$*UTF8*$!"), gone.contains(where: { project.membership(of: $0).inProject }) {
                        report.notes.append("\(project.file) is not in Xcode's text format and was left as it is; remove the references in Xcode")
                    }
                    continue
                }
                if !request.dryRun {
                    do { try edited.text.write(to: url, atomically: true, encoding: .utf8) } catch {
                        report.notes.append("\(project.file) could not be written: \(error.localizedDescription)")
                        continue
                    }
                }
                report.projects.append(ProjectEdit(project: project.path, removedObjects: edited.removed))
            }
        }
        return report
    }
}
