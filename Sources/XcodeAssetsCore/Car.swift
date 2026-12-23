import Foundation

/// One name of a compiled asset catalog.
public struct CarEntry: Codable, Equatable {
    public let name: String
    /// What it is, as the catalog says: Image, Color, Data, Icon Image, Vector, …
    public let type: String
    public let renditions: Int
    public let bytes: Int
}

public enum Car {
    /// The program that reads a compiled catalog. XCODE_ASSETS_ASSETUTIL names another, for tests.
    public static var assetutil: String {
        ProcessInfo.processInfo.environment["XCODE_ASSETS_ASSETUTIL"] ?? "/usr/bin/assetutil"
    }

    public static var isAvailable: Bool { FileManager.default.isExecutableFile(atPath: assetutil) }

    /// What a compiled asset catalog (`.car`) holds, by name, read with Apple's `assetutil`.
    public static func entries(of path: String, timeout: Double = 60) throws -> [CarEntry] {
        guard FileManager.default.fileExists(atPath: path) else { throw Failure("no such file: \(path)") }
        guard isAvailable else { throw Failure("assetutil is not at \(assetutil); it comes with Xcode's command line tools") }
        let output = try runProgram(assetutil, ["--info", path], limit: timeout)
        guard output.code == 0, let list = (try? JSONSerialization.jsonObject(with: output.out)) as? [[String: Any]] else {
            let said = output.err.trimmingCharacters(in: .whitespacesAndNewlines)
            throw Failure("assetutil could not read \(path)" + (said.isEmpty ? "" : ": \(said)"))
        }
        var groups: [String: (type: String, renditions: Int, bytes: Int)] = [:]
        for item in list {
            // The first item describes the file, and has no name. A packed atlas is the catalog's own business.
            guard let name = item["Name"] as? String, !name.hasPrefix("ZZZZPackedAsset") else { continue }
            let type = item["AssetType"] as? String ?? "Unknown"
            var group = groups[name] ?? (type, 0, 0)
            group.renditions += 1
            group.bytes += (item["SizeOnDisk"] as? NSNumber)?.intValue ?? 0
            groups[name] = group
        }
        return groups.sorted { $0.key < $1.key }.map { CarEntry(name: $0.key, type: $0.value.type, renditions: $0.value.renditions, bytes: $0.value.bytes) }
    }
}
