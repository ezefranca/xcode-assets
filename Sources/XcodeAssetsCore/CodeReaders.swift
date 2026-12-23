import Foundation

private let quote = UInt8(ascii: "\""), backslash = UInt8(ascii: "\\"), newline = UInt8(ascii: "\n"), slash = UInt8(ascii: "/")
private let star = UInt8(ascii: "*"), hash = UInt8(ascii: "#"), dot = UInt8(ascii: "."), open = UInt8(ascii: "("), close = UInt8(ascii: ")")

private func isSpace(_ byte: UInt8) -> Bool { byte == 32 || byte == 9 || byte == 10 || byte == 13 }
private func isDigit(_ byte: UInt8) -> Bool { byte >= 48 && byte <= 57 }
private func isWordStart(_ byte: UInt8) -> Bool { (byte >= 65 && byte <= 90) || (byte >= 97 && byte <= 122) || byte == 95 || byte >= 128 }
private func isWord(_ byte: UInt8) -> Bool { isWordStart(byte) || isDigit(byte) }
private func text(_ bytes: ArraySlice<UInt8>) -> String { String(decoding: bytes, as: UTF8.self) }
private func text(_ bytes: [UInt8]) -> String { String(decoding: bytes, as: UTF8.self) }

/// The last few tokens before the place being read: enough to tell `UIImage(named: "x")` from `print("x")`.
private struct Recent {
    private var tokens: [String] = []
    mutating func push(_ token: String) {
        tokens.append(token)
        if tokens.count > 12 { tokens.removeFirst() }
    }
    /// The token `back` places before the end; 1 is the last. "" when there is none.
    subscript(back: Int) -> String { back <= tokens.count ? tokens[tokens.count - back] : "" }
    func contains(_ token: String) -> Bool { tokens.contains(token) }
}

/// The rest of a call after one of its arguments, up to the bracket that closes it.
private func restOfCall(_ bytes: [UInt8], from start: Int, closing: UInt8, opening: UInt8) -> String {
    var depth = 0, index = start
    let end = min(bytes.count, start + 300)
    while index < end {
        let byte = bytes[index]
        if byte == opening { depth += 1 }
        if byte == closing {
            if depth == 0 { break }
            depth -= 1
        }
        index += 1
    }
    return text(bytes[start..<index])
}

private func firstMatch(_ pattern: String, in text: String, group: Int = 1) -> String? {
    guard let expression = try? NSRegularExpression(pattern: pattern),
          let match = expression.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
          let range = Range(match.range(at: group), in: text) else { return nil }
    return String(text[range])
}

// MARK: Swift

/// Reads Swift: string literals outside comments, with the interpolations of each kept as gaps,
/// the calls that load assets, and the generated asset symbols.
struct SwiftReader {
    private let bytes: [UInt8]
    private let lines: LineTable
    private let wanted: Set<String>
    private var index = 0
    private var recent = Recent()
    private var chainOpen = false, chainAnchored = false, chainColor: Bool?
    /// Inside the list of cases of an enum, and how deep in the brackets of a case's values.
    private var inCases = false, caseDepth = 0
    /// The symbol keys worth keeping when the place does not make them an asset. Nil: all.
    private let symbols: Set<String>?
    private(set) var reading = FileReading()

    init(_ bytes: [UInt8], wanted: Set<String>, symbols: Set<String>?) {
        self.bytes = bytes
        self.lines = LineTable(bytes)
        self.wanted = wanted
        self.symbols = symbols
    }

    static func read(_ bytes: [UInt8], wanted: Set<String>, symbols: Set<String>? = nil) -> FileReading {
        var reader = SwiftReader(bytes, wanted: wanted, symbols: symbols)
        reader.run()
        return reader.reading
    }

    private func at(_ offset: Int) -> UInt8 { offset < bytes.count ? bytes[offset] : 0 }

    private func startsString(_ offset: Int) -> Bool {
        var cursor = offset
        while at(cursor) == hash { cursor += 1 }
        return at(cursor) == quote
    }

    private mutating func skipComment() -> Bool {
        guard at(index) == slash else { return false }
        if at(index + 1) == slash {
            while index < bytes.count, bytes[index] != newline { index += 1 }
            return true
        }
        if at(index + 1) == star {
            var depth = 1
            index += 2
            while index < bytes.count, depth > 0 {
                if bytes[index] == slash, at(index + 1) == star { depth += 1; index += 2 } else if bytes[index] == star, at(index + 1) == slash { depth -= 1; index += 2 } else { index += 1 }
            }
            return true
        }
        return false
    }

    private mutating func run() {
        while index < bytes.count {
            let byte = bytes[index]
            if isSpace(byte) { index += 1; continue }
            if skipComment() { continue }
            if byte == quote || (byte == hash && startsString(index)) {
                chainOpen = false
                string(lookup: lookup())
                continue
            }
            if isWordStart(byte) || isDigit(byte) {
                let start = index
                while index < bytes.count, isWord(bytes[index]) { index += 1 }
                let word = text(bytes[start..<index])
                chainOpen = false
                if word == "ImageResource" || word == "ColorResource" {
                    chainOpen = true
                    chainAnchored = true
                    chainColor = word == "ColorResource"
                }
                if wanted.contains(word), reading.identifiers[word] == nil { reading.identifiers[word] = lines.line(start) }
                if word == "case" {
                    // `case click, pop` of an enum; `case .click:` and `case let x` of a switch are not names.
                    var cursor = index
                    while isSpace(at(cursor)) { cursor += 1 }
                    inCases = isWordStart(at(cursor)) && !["let ", "var "].contains(text(bytes[cursor..<min(cursor + 4, bytes.count)]))
                    caseDepth = 0
                } else if inCases, caseDepth == 0, recent[1] == "case" || recent[1] == "," {
                    // `enum Sound: String { case click }` is loaded as "click": the name of a case may be the name of an asset.
                    // A case with a raw value of its own (`case pop = "pop_loud"`) is loaded by that value, which is a literal.
                    var cursor = index
                    while at(cursor) == 32 || at(cursor) == 9 { cursor += 1 }
                    if at(cursor) != UInt8(ascii: "=") {
                        reading.mentions.append(Mention(text: word, parts: nil, line: lines.line(start), lookup: nil, weak: true))
                    }
                }
                recent.push(word)
                continue
            }
            if byte == dot, isWordStart(at(index + 1)) {
                member()
                continue
            }
            chainOpen = false
            if inCases {
                if byte == open { caseDepth += 1 } else if byte == close { caseDepth -= 1 }
                if byte == UInt8(ascii: ":") || byte == UInt8(ascii: "{") || byte == UInt8(ascii: "}") || byte == UInt8(ascii: ";") { inCases = false }
            }
            recent.push(String(UnicodeScalar(byte)))
            index += 1
        }
    }

    /// `.name`: a generated asset symbol when nothing stands before the dot, or when it goes on from one.
    private mutating func member() {
        let start = index + 1
        index = start
        while index < bytes.count, isWord(bytes[index]) { index += 1 }
        let word = text(bytes[start..<index])
        let before = recent[1]
        let explicit = before.utf8.first.map { isWord($0) || $0 == close || $0 == UInt8(ascii: "]") || $0 == UInt8(ascii: "}") || $0 == quote
            || $0 == UInt8(ascii: "?") || $0 == UInt8(ascii: "!") || $0 == UInt8(ascii: ">") } ?? false
        // A member that is called is a function or a case with values, not an asset.
        var after = index
        while at(after) == 32 || at(after) == 9 { after += 1 }
        let isCalled = at(after) == open
        if !chainOpen {
            guard !explicit else {
                // `Asset.heroBanner`, `R.image.heroBanner`: the accessors of a generator. They may be an asset, and may be anything else.
                let key = Readers.symbolKey(word)
                if !isCalled, symbols?.contains(key) ?? true {
                    reading.symbols.append(SymbolUse(key: key, line: lines.line(start), anchored: false, isColor: nil))
                }
                recent.push(word)
                return
            }
            chainAnchored = false
            chainColor = nil
            if before == "(" , ["Image", "Color", "UIImage", "NSImage", "UIColor", "NSColor"].contains(recent[2]) {
                chainAnchored = true
                chainColor = recent[2].hasSuffix("Color")
            } else if before == ":", recent[2] == "resource" {
                chainAnchored = true
                if recent[3] == "(" { chainColor = recent[4].hasSuffix("Color") ? true : (recent[4].hasSuffix("Image") ? false : nil) }
            } else if before == "=", ["ImageResource", "ColorResource"].contains(recent[2]) {
                chainAnchored = true
                chainColor = recent[2] == "ColorResource"
            }
        }
        let key = Readers.symbolKey(word)
        if chainAnchored || (!isCalled && (symbols?.contains(key) ?? true)) {
            reading.symbols.append(SymbolUse(key: key, line: lines.line(start), anchored: chainAnchored, isColor: chainColor))
        }
        chainOpen = true
        recent.push(word)
    }

    /// What the call around the next string literal asks for, if it is a call that loads an asset.
    private func lookup() -> Lookup? {
        let before = recent[1], name = recent[2]
        if before == "(" {
            switch name {
            case "Image": return .image
            case "Color": return .color
            case "playSoundFileNamed": return .file
            default: return nil
            }
        }
        guard before == ":" else { return nil }
        let callee = recent[3] == "(" ? recent[4] : ""
        switch name {
        case "named":
            if ["UIImage", "NSImage"].contains(callee) { return .image }
            if ["UIColor", "NSColor"].contains(callee) { return .color }
            if callee == "SKTextureAtlas" { return .atlas }
            if callee == "SCNScene" { return .file }
            return nil
        case "imageNamed": return .image
        case "decorative": return callee == "Image" ? .image : nil
        case "fileNamed": return .file
        case "name": return callee == "NSDataAsset" ? .data : nil
        case "forResource":
            // `Bundle.main.url(forResource:` and `Bundle.module.…` are this project's; another bundle is not.
            let receiver = recent[5]
            return callee == "url" || callee == "path" ? (["main", "module"].contains(receiver) ? .resource(nil) : nil) : nil
        default: return nil
        }
    }

    private mutating func string(lookup: Lookup?, nested: Bool = false) {
        var hashes = 0
        while at(index) == hash { hashes += 1; index += 1 }
        let start = index
        let multiline = at(index + 1) == quote && at(index + 2) == quote
        index += multiline ? 3 : 1
        var parts: [[UInt8]] = [[]]
        func hashesFollow(_ offset: Int) -> Bool {
            for step in 0..<hashes where at(offset + step) != hash { return false }
            return true
        }
        while index < bytes.count {
            let byte = bytes[index]
            if byte == quote {
                if multiline {
                    if at(index + 1) == quote, at(index + 2) == quote, hashesFollow(index + 3) { index += 3 + hashes; break }
                } else if hashesFollow(index + 1) {
                    index += 1 + hashes
                    break
                }
            } else if byte == backslash, hashesFollow(index + 1) {
                let escape = index + 1 + hashes
                let kind = at(escape)
                if kind == open {
                    // An interpolation: what stands here is known only when the program runs.
                    index = escape + 1
                    var depth = 1
                    while index < bytes.count, depth > 0 {
                        let inner = bytes[index]
                        if inner == quote || (inner == hash && startsString(index)) {
                            string(lookup: nil, nested: true)
                            continue
                        }
                        if inner == open { depth += 1 }
                        if inner == close { depth -= 1 }
                        index += 1
                    }
                    parts.append([])
                    continue
                }
                switch kind {
                case UInt8(ascii: "n"): parts[parts.count - 1].append(newline)
                case UInt8(ascii: "t"): parts[parts.count - 1].append(9)
                case UInt8(ascii: "r"): parts[parts.count - 1].append(13)
                case UInt8(ascii: "0"): break
                case UInt8(ascii: "u"):
                    var cursor = escape + 2, value: UInt32 = 0
                    while cursor < bytes.count, bytes[cursor] != UInt8(ascii: "}"), cursor < escape + 12 {
                        value = value * 16 + UInt32(UInt8(text(bytes[cursor...cursor]), radix: 16) ?? 0)
                        cursor += 1
                    }
                    if let scalar = UnicodeScalar(value) { parts[parts.count - 1].append(contentsOf: Array(String(scalar).utf8)) }
                    index = cursor + 1
                    continue
                default: parts[parts.count - 1].append(kind)
                }
                index = escape + 1
                continue
            } else if byte == newline, !multiline {
                break  // not closed on its line: the file does not compile, read on from here
            }
            parts[parts.count - 1].append(byte)
            index += 1
        }
        let line = lines.line(start)
        if !nested { recent.push("\"") }
        let texts = parts.map { text($0) }
        if texts.count > 1 {
            reading.mentions.append(Mention(text: texts.joined(separator: "*"), parts: texts, line: line, lookup: nil))
            return
        }
        if multiline {
            Readers.plain(texts[0], firstLine: line, into: &reading.mentions)
            return
        }
        var asked = lookup
        if asked != nil {
            let rest = restOfCall(bytes, from: index, closing: close, opening: open)
            // An asset of another bundle is not one this folder has to hold.
            if let bundle = firstMatch(#"(?:\bbundle|\bin)\s*:\s*([^,)\s]+)"#, in: rest),
               ![".main", "nil", "Bundle.main", ".module", "Bundle.module"].contains(bundle) {
                asked = nil
            } else if asked == .resource(nil) {
                asked = .resource(firstMatch(#"(?:withExtension|ofType)\s*:\s*"([^"]*)""#, in: rest))
            }
        }
        if let mention = Readers.mention(texts[0], line: line, lookup: asked) { reading.mentions.append(mention) }
    }
}

// MARK: Objective-C, Objective-C++, C and C++

/// Reads the C family: `"…"`, `@"…"`, prefixed and raw literals outside comments, literals that stand side by side joined as the
/// compiler joins them, the messages and calls that load assets, and the `ACImageName…` and `ACColorName…` symbols.
struct CReader {
    private let bytes: [UInt8]
    private let lines: LineTable
    private let wanted: Set<String>
    private var index = 0
    private var recent = Recent()
    private var lineHasCode = false
    private(set) var reading = FileReading()

    static func read(_ bytes: [UInt8], wanted: Set<String>) -> FileReading {
        var reader = CReader(bytes: bytes, lines: LineTable(bytes), wanted: wanted)
        reader.run()
        return reader.reading
    }

    private func at(_ offset: Int) -> UInt8 { offset < bytes.count ? bytes[offset] : 0 }

    private mutating func run() {
        while index < bytes.count {
            let byte = bytes[index]
            if byte == newline { lineHasCode = false; index += 1; continue }
            if isSpace(byte) { index += 1; continue }
            if byte == slash, at(index + 1) == slash {
                while index < bytes.count, bytes[index] != newline { index += 1 }
                continue
            }
            if byte == slash, at(index + 1) == star {
                index += 2
                while index < bytes.count, !(bytes[index] == star && at(index + 1) == slash) { index += 1 }
                index += 2
                continue
            }
            if byte == hash, !lineHasCode {
                // The file named by #import or #include is a header, not an asset.
                var cursor = index + 1
                while isSpace(at(cursor)), at(cursor) != newline { cursor += 1 }
                let start = cursor
                while isWord(at(cursor)) { cursor += 1 }
                if ["import", "include", "include_next", "pragma", "error", "warning", "line"].contains(text(bytes[start..<cursor])) {
                    while index < bytes.count, bytes[index] != newline { index += 1 }
                    continue
                }
            }
            lineHasCode = true
            if byte == UInt8(ascii: "'") {
                // A character, or a separator inside a number such as 1'000.
                if isWord(at(index - 1 >= 0 ? index - 1 : 0)), index > 0 { index += 1; continue }
                var cursor = index + 1
                while cursor < bytes.count, cursor < index + 12, bytes[cursor] != UInt8(ascii: "'"), bytes[cursor] != newline {
                    cursor += bytes[cursor] == backslash ? 2 : 1
                }
                index = at(cursor) == UInt8(ascii: "'") ? cursor + 1 : index + 1
                recent.push("'")
                continue
            }
            if byte == quote || (byte == UInt8(ascii: "@") && at(index + 1) == quote) {
                literal(raw: false)
                continue
            }
            if isWordStart(byte) || isDigit(byte) {
                let start = index
                while index < bytes.count, isWord(bytes[index]) { index += 1 }
                let word = text(bytes[start..<index])
                if at(index) == quote {
                    // A prefix of a literal: L"…", u8"…", R"(…)".
                    if ["R", "LR", "uR", "UR", "u8R"].contains(word) { literal(raw: true); continue }
                    if ["L", "u", "U", "u8"].contains(word) { literal(raw: false); continue }
                }
                for (prefix, isColor) in [("ACImageName", false), ("ACColorName", true)] where word.hasPrefix(prefix) && word.count > prefix.count {
                    reading.symbols.append(SymbolUse(key: Readers.symbolKey(String(word.dropFirst(prefix.count))), line: lines.line(start), anchored: true, isColor: isColor))
                }
                if wanted.contains(word), reading.identifiers[word] == nil { reading.identifiers[word] = lines.line(start) }
                recent.push(word)
                continue
            }
            recent.push(String(UnicodeScalar(byte)))
            index += 1
        }
    }

    private mutating func one(raw: Bool, into content: inout [UInt8]) {
        if at(index) == UInt8(ascii: "@") { index += 1 }
        index += 1  // the opening quote
        if raw {
            let start = index
            while index < bytes.count, bytes[index] != open, bytes[index] != newline { index += 1 }
            let end = Array(")".utf8) + bytes[start..<index] + [quote]
            index += 1
            while index < bytes.count {
                if bytes[index] == close, index + end.count <= bytes.count, Array(bytes[index..<index + end.count]) == end {
                    index += end.count
                    return
                }
                content.append(bytes[index])
                index += 1
            }
            return
        }
        while index < bytes.count {
            let byte = bytes[index]
            if byte == quote { index += 1; return }
            if byte == newline { return }
            if byte == backslash {
                let kind = at(index + 1)
                switch kind {
                case UInt8(ascii: "n"): content.append(newline)
                case UInt8(ascii: "t"): content.append(9)
                case UInt8(ascii: "r"): content.append(13)
                case newline: break  // a line that goes on
                default: content.append(kind)
                }
                index += 2
                continue
            }
            content.append(byte)
            index += 1
        }
    }

    private mutating func literal(raw: Bool) {
        let start = index
        let asked = lookup()
        var content: [UInt8] = []
        one(raw: raw, into: &content)
        // "a" "b" and @"a" @"b" are one literal to the compiler.
        while true {
            var cursor = index
            while isSpace(at(cursor)) { cursor += 1 }
            if at(cursor) == quote || (at(cursor) == UInt8(ascii: "@") && at(cursor + 1) == quote) {
                index = cursor
                one(raw: false, into: &content)
            } else {
                break
            }
        }
        let value = text(content)
        let line = lines.line(start)
        recent.push("\"")
        var lookup = asked
        if lookup != nil {
            let message = restOfCall(bytes, from: index, closing: UInt8(ascii: "]"), opening: UInt8(ascii: "["))
            if value.contains("://") {
                lookup = nil  // an address, not a file of the project
            } else if let bundle = firstMatch(#"inBundle\s*:\s*([^\]\s]+)"#, in: message), bundle != "nil", !message.contains("mainBundle") {
                lookup = nil
            } else if lookup == .resource(nil) {
                lookup = .resource(firstMatch(#"(?:ofType|withExtension)\s*:\s*@"([^"]*)""#, in: message))
            } else if lookup == .file, recent[2] == "(" {
                // A plain call, such as Sprite::create("table.png"): held to account only when the text is the file of a picture, a sound,
                // a film, a font or a scene.
                let plainName = value.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) || "_-@~ ./+".unicodeScalars.contains($0) }
                if let kind = Kinds.kind(ofFile: value), !kind.needsMembership, plainName, Paths.stem(value).contains(where: { $0.isLetter || $0.isNumber }) {} else { lookup = nil }
            }
        }
        if value.contains("\n") {
            Readers.plain(value, firstLine: line, into: &reading.mentions)
        } else if let mention = Readers.mention(value, line: line, lookup: lookup) {
            reading.mentions.append(mention)
        }
    }

    private func lookup() -> Lookup? {
        let before = recent[1], name = recent[2]
        if before == ":" {
            switch name {
            case "imageNamed", "spriteNodeWithImageNamed", "textureWithImageNamed", "initWithImageNamed": return .image
            case "colorNamed": return .color
            case "atlasNamed": return .atlas
            case "fileNamed", "playSoundFileNamed", "sceneNamed", "nodeWithFileNamed", "emitterNodeWithFileNamed": return .file
            case "initWithName": return recent.contains("NSDataAsset") ? .data : nil
            case "pathForResource", "URLForResource": return recent.contains("mainBundle") ? .resource(nil) : nil
            default: return nil
            }
        }
        if before == "(" {
            // A function that writes a file names one that is not there yet.
            let lower = name.lowercased()
            for word in ["save", "write", "export", "output", "capture", "dump", "log", "print", "create_file", "remove", "delete"] where lower.contains(word) && lower != "create" {
                return nil
            }
            return name.isEmpty ? nil : .file
        }
        return nil
    }
}
