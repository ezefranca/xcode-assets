import Foundation

/// The settings of a scan. They come from `.xcode-assets.json` in the scanned folder, and the command line adds to them.
public struct Configuration: Equatable {
    public static let fileName = ".xcode-assets.json"

    /// Paths that are not looked at: neither for assets nor for references.
    public var exclude: [String] = []
    /// Assets that are used even though nothing in the folder says so: loaded by a name that comes from a server, say.
    public var keep: [String] = []
    /// The strategies to run. Nil: the default ones.
    public var strategies: [Strategy]?
    /// The size from which the `large` strategy flags an asset.
    public var largeBytes = 1 << 20

    public init() {}

    public static func load(folder: URL, file: String? = nil) throws -> Configuration {
        let url = file.map { URL(fileURLWithPath: $0) } ?? folder.appendingPathComponent(fileName)
        var configuration = Configuration()
        guard let data = try? Data(contentsOf: url) else {
            if let file { throw Failure("no such configuration file: \(file)") }
            return configuration
        }
        let name = file ?? fileName
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw Failure("\(name) is not a JSON object")
        }
        func strings(_ key: String) throws -> [String]? {
            guard let value = object[key] else { return nil }
            guard let list = value as? [String] else { throw Failure("\(name): \(key) must be a list of texts") }
            return list
        }
        for key in object.keys.sorted() where !["exclude", "keep", "strategies", "largeBytes"].contains(key) {
            throw Failure("\(name): unknown key \(key); the keys are exclude, keep, strategies and largeBytes")
        }
        configuration.exclude = try strings("exclude") ?? []
        configuration.keep = try strings("keep") ?? []
        if let names = try strings("strategies") { configuration.strategies = try Strategy.parse(names) }
        if let value = object["largeBytes"] {
            guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(), number.intValue > 0 else { throw Failure("\(name): largeBytes must be a number above 0") }
            configuration.largeBytes = number.intValue
        }
        return configuration
    }
}
