import CryptoKit
import Foundation

/// Something the tool could not do. The command exits 1 and prints the description.
public struct Failure: Error, CustomStringConvertible {
    public let description: String
    public init(_ description: String) { self.description = description }
}

/// A gate did not pass. The command exits 3; what it found is already printed.
public struct ProblemsFound: Error {
    public init() {}
}

/// Paths relative to the scanned folder, with `/` between the parts and no `.` or `..`.
enum Paths {
    static func join(_ folder: String, _ name: String) -> String {
        folder.isEmpty ? name : folder + "/" + name
    }

    static func parent(_ path: String) -> String {
        guard let slash = path.lastIndex(of: "/") else { return "" }
        return String(path[..<slash])
    }

    static func last(_ path: String) -> String {
        guard let slash = path.lastIndex(of: "/") else { return path }
        return String(path[path.index(after: slash)...])
    }

    /// The extension in lower case, without the dot. Empty for none and for names that start with their only dot.
    static func ext(_ path: String) -> String {
        let name = last(path)
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return "" }
        return name[name.index(after: dot)...].lowercased()
    }

    /// The name without its extension.
    static func stem(_ path: String) -> String {
        let name = last(path)
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return name }
        return String(name[..<dot])
    }

    /// Resolves `.` and `..`. Nil when the path leaves the scanned folder.
    static func normalize(_ path: String) -> String? {
        var parts: [Substring] = []
        for part in path.split(separator: "/", omittingEmptySubsequences: true) {
            if part == "." { continue }
            if part == ".." {
                if parts.isEmpty { return nil }
                parts.removeLast()
            } else {
                parts.append(part)
            }
        }
        return parts.joined(separator: "/")
    }

    /// The path and each folder above it, nearest first, ending with "" for the scanned folder.
    static func selfAndAncestors(_ path: String) -> [String] {
        var all = [path], current = path
        while !current.isEmpty {
            current = parent(current)
            all.append(current)
        }
        return all
    }

    static func isInside(_ path: String, _ folder: String) -> Bool {
        folder.isEmpty || path == folder || path.hasPrefix(folder + "/")
    }
}

/// A pattern with `*` (anything but `/`), `**` (anything) and `?`.
/// A pattern without `/` also matches any single part of a path, so `Generated` matches a folder of that name anywhere.
public struct Glob {
    public let pattern: String
    private let expression: NSRegularExpression
    private let hasSlash: Bool

    public init(_ pattern: String) throws {
        var source = "^"
        var rest = Substring(pattern.hasSuffix("/") ? String(pattern.dropLast()) : pattern)
        while let character = rest.first {
            if rest.hasPrefix("**/") {
                source += "(?:.*/)?"
                rest = rest.dropFirst(3)
            } else if rest.hasPrefix("**") {
                source += ".*"
                rest = rest.dropFirst(2)
            } else if character == "*" {
                source += "[^/]*"
                rest = rest.dropFirst()
            } else if character == "?" {
                source += "[^/]"
                rest = rest.dropFirst()
            } else {
                source += NSRegularExpression.escapedPattern(for: String(character))
                rest = rest.dropFirst()
            }
        }
        source += "$"
        guard !pattern.isEmpty, let expression = try? NSRegularExpression(pattern: source) else {
            throw Failure("not a pattern: '\(pattern)'")
        }
        self.pattern = pattern
        self.expression = expression
        self.hasSlash = pattern.dropLast(pattern.hasSuffix("/") ? 1 : 0).contains("/")
    }

    func whole(_ text: String) -> Bool {
        expression.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    /// Whether the pattern matches the path, a folder above it, or (without `/` in the pattern) one of its parts.
    public func matches(path: String) -> Bool {
        if whole(path) { return true }
        if hasSlash {
            return Paths.selfAndAncestors(path).dropFirst().contains { !$0.isEmpty && whole($0) }
        }
        return path.split(separator: "/").contains { whole(String($0)) }
    }

    /// Whether the pattern matches the name as a whole.
    public func matches(name: String) -> Bool { whole(name) }
}

/// A size for people: decimal units, one decimal, the same text on every Mac.
public func readableBytes(_ bytes: Int) -> String {
    let units = ["kB", "MB", "GB", "TB"]
    if bytes < 1000 { return "\(bytes) B" }
    var value = Double(bytes), unit = -1
    while value >= 1000, unit < units.count - 1 {
        value /= 1000
        unit += 1
    }
    return String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), value) + " " + units[unit]
}

func sha256(of url: URL) -> String? {
    guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
    defer { try? handle.close() }
    var hasher = SHA256()
    while true {
        guard let chunk = try? handle.read(upToCount: 1 << 20), !chunk.isEmpty else { break }
        hasher.update(data: chunk)
    }
    return hasher.finalize().map { String(format: "%02x", $0) }.joined()
}

/// The text of a file: UTF-8, or UTF-16 when it starts with a byte order mark (old .strings files).
func readText(_ data: Data) -> String? {
    if data.count >= 2, (data[data.startIndex] == 0xFF && data[data.startIndex + 1] == 0xFE) || (data[data.startIndex] == 0xFE && data[data.startIndex + 1] == 0xFF) {
        return String(data: data, encoding: .utf16)
    }
    return String(decoding: data, as: UTF8.self)
}

/// Runs a program and returns what it printed. It is stopped after `limit` seconds.
public func runProgram(_ path: String, _ arguments: [String], limit: Double) throws -> (code: Int32, out: Data, err: String) {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: path)
    process.arguments = arguments
    let out = Pipe(), err = Pipe()
    process.standardOutput = out
    process.standardError = err
    process.standardInput = FileHandle.nullDevice
    do { try process.run() } catch { throw Failure("cannot run \(path): \(error.localizedDescription)") }
    var outData = Data(), errData = Data()
    let group = DispatchGroup()
    let queue = DispatchQueue(label: "xcode-assets.read", attributes: .concurrent)
    group.enter()
    queue.async { outData = out.fileHandleForReading.readDataToEndOfFile(); group.leave() }
    group.enter()
    queue.async { errData = err.fileHandleForReading.readDataToEndOfFile(); group.leave() }
    let timer = DispatchWorkItem { if process.isRunning { process.terminate() } }
    DispatchQueue.global().asyncAfter(deadline: .now() + limit, execute: timer)
    process.waitUntilExit()
    let late = !timer.isCancelled && process.terminationReason == .uncaughtSignal
    timer.cancel()
    group.wait()
    if late { throw Failure("\(Paths.last(path)) did not answer in \(Int(limit)) seconds") }
    return (process.terminationStatus, outData, String(decoding: errData, as: UTF8.self))
}
