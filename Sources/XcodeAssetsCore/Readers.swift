import Foundation

/// What a call asks for, when the call is one that loads an asset. Only these are held against the `missing` strategy.
enum Lookup: Equatable {
    case image, color, data, atlas
    /// Any asset, by name or by file name.
    case file
    /// A bundle resource with the given extension (nil: the name carries it).
    case resource(String?)
}

/// A piece of text in a file that may name an asset.
struct Mention {
    /// The text, or for a pattern its fixed parts with `*` between them.
    var text: String
    /// The fixed parts of a text built at run time (`"level_\(n)"`, `"frame%02d.png"`). Nil for a plain text.
    var parts: [String]?
    /// The line, from 1. 0: not known (the file was parsed, not read line by line).
    var line: Int
    var lookup: Lookup?
    /// A name that is not in a string: a case of a Swift enum, whose raw value is its name. A guess.
    var weak = false
}

/// A use of a symbol Xcode generates for a catalog image or colour: `.heroBanner`, `ACImageNameHeroBanner`.
struct SymbolUse {
    /// Letters and digits only, in lower case.
    var key: String
    var line: Int
    /// Whether the place makes it an asset for sure: `Image(.x)`, `UIImage(resource: .x)`, `ImageResource.x`, `ACImageNameX`.
    var anchored: Bool
    var isColor: Bool?
}

struct FileReading {
    var mentions: [Mention] = []
    var symbols: [SymbolUse] = []
    /// Identifiers the scan asked about (class names of machine learning models), with the line of the first use.
    var identifiers: [String: Int] = [:]
    var isInfoPlist = false
    /// Names packed in this file, when it is a sprite sheet.
    var packed: [String] = []
}

enum Readers {
    static func symbolKey(_ name: String) -> String {
        String(name.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }).lowercased()
    }

    // MARK: Texts built at run time

    /// The fixed parts of a format string, or nil when it has no conversion: `frame%02d.png` → ["frame", ".png"].
    static func formatParts(_ text: String) -> [String]? {
        guard text.contains("%") else { return nil }
        let scalars = Array(text.unicodeScalars)
        var parts: [String] = [], current = String.UnicodeScalarView(), index = 0, found = false
        func isDigit(_ scalar: Unicode.Scalar) -> Bool { scalar.value >= 48 && scalar.value <= 57 }
        while index < scalars.count {
            let scalar = scalars[index]
            guard scalar == "%" else { current.append(scalar); index += 1; continue }
            if index + 1 < scalars.count, scalars[index + 1] == "%" { current.append("%"); index += 2; continue }
            var next = index + 1
            while next < scalars.count, isDigit(scalars[next]) { next += 1 }
            if next < scalars.count, scalars[next] == "$" { next += 1 } else { next = index + 1 }
            while next < scalars.count, "-+ #0".unicodeScalars.contains(scalars[next]) { next += 1 }
            while next < scalars.count, isDigit(scalars[next]) || scalars[next] == "*" { next += 1 }
            if next < scalars.count, scalars[next] == "." {
                next += 1
                while next < scalars.count, isDigit(scalars[next]) || scalars[next] == "*" { next += 1 }
            }
            while next < scalars.count, "hlqLztj".unicodeScalars.contains(scalars[next]) { next += 1 }
            if next < scalars.count, "@dDiuUxXoOfFeEgGcCsSaAp".unicodeScalars.contains(scalars[next]) {
                parts.append(String(current))
                current = String.UnicodeScalarView()
                found = true
                index = next + 1
            } else {
                current.append(scalar)
                index += 1
            }
        }
        parts.append(String(current))
        return found ? parts : nil
    }

    static func mention(_ text: String, line: Int, lookup: Lookup? = nil) -> Mention? {
        guard !text.isEmpty, text.utf8.count <= 300 else { return nil }
        if let parts = formatParts(text) { return Mention(text: parts.joined(separator: "*"), parts: parts, line: line, lookup: nil) }
        return Mention(text: text, parts: nil, line: line, lookup: lookup)
    }

    // MARK: Plain text

    private static let separators: Set<Unicode.Scalar> = [" ", "\t", "\r", "\n", "\"", "'", "`", "<", ">", "(", ")", "[", "]", "{", "}", ",", ";", ":", "=", "|",
                                                         "*", "?", "!", "#", "&", "\\", "^", "~"]

    /// Every word of a text that could be a name or a path, and every quoted text of one line.
    static func plain(_ text: String, firstLine: Int = 1, into mentions: inout [Mention]) {
        var line = firstLine
        var word = String.UnicodeScalarView(), quoted = String.UnicodeScalarView(), quote: Unicode.Scalar?, quotedHasSpace = false
        func flush(_ view: inout String.UnicodeScalarView, _ line: Int, into mentions: inout [Mention]) {
            defer { view = String.UnicodeScalarView() }
            guard !view.isEmpty else { return }
            var text = String(view)
            while let last = text.last, last == "." || last == "/" { text.removeLast() }
            guard text.unicodeScalars.contains(where: { CharacterSet.alphanumerics.contains($0) }) else { return }
            if let mention = mention(text, line: line) { mentions.append(mention) }
        }
        for scalar in text.unicodeScalars {
            if scalar == "\"" || scalar == "'" {
                if quote == scalar {
                    if quotedHasSpace { flush(&quoted, line, into: &mentions) }
                    quote = nil
                } else if quote == nil {
                    quote = scalar
                    quoted = String.UnicodeScalarView()
                    quotedHasSpace = false
                }
            } else if quote != nil {
                if scalar == "\n" { quote = nil } else {
                    quoted.append(scalar)
                    if scalar == " " { quotedHasSpace = true }
                }
            }
            if separators.contains(scalar) {
                flush(&word, line, into: &mentions)
                if scalar == "\n" { line += 1 }
            } else {
                word.append(scalar)
            }
        }
        flush(&word, line, into: &mentions)
    }

    // MARK: Data: JSON, property lists, keyed archives

    static func parsed(_ data: Data) -> Any? {
        let head = data.prefix(64)
        let first = head.first { !($0 == 0x20 || $0 == 0x0A || $0 == 0x0D || $0 == 0x09 || $0 == 0xEF || $0 == 0xBB || $0 == 0xBF) }
        if first == UInt8(ascii: "{") || first == UInt8(ascii: "["), let json = try? JSONSerialization.jsonObject(with: data) { return json }
        if head.starts(with: Array("bplist".utf8)) || first == UInt8(ascii: "<") {
            return try? PropertyListSerialization.propertyList(from: data, format: nil)
        }
        return nil
    }

    /// Reads a parsed file: every key and every text value may name an asset.
    static func data(_ object: Any, into reading: inout FileReading) {
        if let dictionary = object as? [String: Any] {
            if dictionary["CFBundleIdentifier"] != nil || dictionary["CFBundleExecutable"] != nil || dictionary["CFBundlePackageType"] != nil
                || dictionary["NSExtension"] != nil || dictionary["UIApplicationSceneManifest"] != nil {
                reading.isInfoPlist = true
            }
            reading.packed = packedNames(dictionary)
        }
        var seen: Set<String> = []
        func add(_ text: String, lookup: Lookup? = nil) {
            guard seen.insert(text).inserted else { return }
            if text.contains("\n") || text.utf8.count > 300 {
                // The words of a text inside a parsed file have no line of their own.
                let before = reading.mentions.count
                plain(text, firstLine: 0, into: &reading.mentions)
                for index in before..<reading.mentions.count { reading.mentions[index].line = 0 }
            } else if let mention = mention(text, line: 0, lookup: lookup) {
                reading.mentions.append(mention)
            }
        }
        func visit(_ value: Any, key: String?) {
            if let text = value as? String {
                add(text, lookup: key == "UIAppFonts" ? .file : nil)
            } else if let dictionary = value as? [String: Any] {
                for (name, inner) in dictionary.sorted(by: { $0.key < $1.key }) {
                    add(name)
                    visit(inner, key: name)
                }
            } else if let list = value as? [Any] {
                for inner in list { visit(inner, key: key) }
            }
        }
        visit(object, key: nil)
    }

    /// The frames of a sprite sheet written by TexturePacker and tools like it, as a property list or as JSON.
    static func packedNames(_ dictionary: [String: Any]) -> [String] {
        guard dictionary["metadata"] != nil || dictionary["meta"] != nil else { return [] }
        if let frames = dictionary["frames"] as? [String: Any] { return frames.keys.sorted() }
        if let frames = dictionary["frames"] as? [[String: Any]] { return frames.compactMap { $0["filename"] as? String }.sorted() }
        return []
    }

    /// The regions of a Spine or libGDX `.atlas`: the lines that are neither a page, a `key: value` nor empty.
    static func packedNames(atlas text: String) -> [String] {
        var names: Set<String> = [], startsPage = true
        for raw in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { startsPage = true; continue }
            if startsPage { startsPage = false; continue }  // the page's picture, which is a file and not a region
            if raw.first == " " || raw.first == "\t" || line.contains(":") { continue }
            names.insert(line)
        }
        return names.sorted()
    }

    // MARK: Markup: storyboards, xibs, XML, HTML

    private static let tag = try! NSRegularExpression(pattern: #"<([A-Za-z][\w:.-]*)((?:\s+[\w:.-]+\s*=\s*(?:"[^"]*"|'[^']*'))*)\s*/?>"#)
    private static let attribute = try! NSRegularExpression(pattern: #"([\w:.-]+)\s*=\s*(?:"([^"]*)"|'([^']*)')"#)
    private static let between = try! NSRegularExpression(pattern: #">([^<>]+)<"#)

    private static func decoded(_ text: String) -> String {
        guard text.contains("&") else { return text }
        var result = text
        for (entity, plain) in [("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&apos;", "'"), ("&amp;", "&")] {
            result = result.replacingOccurrences(of: entity, with: plain)
        }
        return result
    }

    static func markup(_ text: String, interface: Bool, into reading: inout FileReading) {
        let whole = text as NSString
        var starts = [0]
        for index in 0..<whole.length where whole.character(at: index) == 10 { starts.append(index + 1) }
        func line(_ offset: Int) -> Int {
            var low = 0, high = starts.count - 1
            while low < high {
                let middle = (low + high + 1) / 2
                if starts[middle] <= offset { low = middle } else { high = middle - 1 }
            }
            return low + 1
        }
        let imageAttributes: Set<String> = ["image", "selectedImage", "highlightedImage", "landscapeImage", "backgroundImage", "largeContentSizeImage",
                                            "disabledImage", "shadowImage", "scopeBarBackgroundImage", "alternateImage", "catalog-image"]
        for match in tag.matches(in: text, range: NSRange(location: 0, length: whole.length)) {
            let name = whole.substring(with: match.range(at: 1))
            let range = match.range(at: 2)
            guard range.length > 0 else { continue }
            var pairs: [(String, String, Int)] = []
            for found in attribute.matches(in: text, range: range) {
                let value = found.range(at: 2).location != NSNotFound ? found.range(at: 2) : found.range(at: 3)
                pairs.append((whole.substring(with: found.range(at: 1)), decoded(whole.substring(with: value)), line(found.range.location)))
            }
            // An image that names a catalog (`catalog="system"`) is a system symbol, not an asset of the project.
            let system = pairs.contains { $0.0 == "catalog" }
            for (key, value, at) in pairs {
                var lookup: Lookup?
                if interface, !system {
                    if name == "image", key == "name" { lookup = .image }
                    if name == "namedColor", key == "name" { lookup = .color }
                    if imageAttributes.contains(key), value != "YES", value != "NO" { lookup = .image }  // `image="YES"` is a trait of accessibility
                }
                if value.contains(" ") && lookup == nil {
                    plain(value, firstLine: at, into: &reading.mentions)
                }
                if let mention = mention(value, line: at, lookup: lookup) { reading.mentions.append(mention) }
            }
        }
        guard !interface else { return }
        for match in between.matches(in: text, range: NSRange(location: 0, length: whole.length)) {
            let inner = decoded(whole.substring(with: match.range(at: 1)))
            let trimmed = inner.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let at = line(match.range(at: 1).location)
            if !trimmed.contains("\n"), trimmed.contains(" "), let mention = mention(trimmed, line: at) { reading.mentions.append(mention) }
            plain(inner, firstLine: at, into: &reading.mentions)
        }
    }
}

/// Byte offsets of the starts of lines.
struct LineTable {
    private var starts: [Int] = [0]

    init(_ bytes: [UInt8]) {
        for (index, byte) in bytes.enumerated() where byte == 10 { starts.append(index + 1) }
    }

    func line(_ offset: Int) -> Int {
        var low = 0, high = starts.count - 1
        while low < high {
            let middle = (low + high + 1) / 2
            if starts[middle] <= offset { low = middle } else { high = middle - 1 }
        }
        return low + 1
    }
}
