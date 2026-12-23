import Foundation

/// Compiled code: an app that was built, a framework, a static library. Its source may not be in the folder, and it may name assets all the same.
enum Binary {
    /// The compiled files at a path: the file itself, or every one inside a folder such as `Game.app`. With the name each is shown by.
    static func files(at path: String) -> [(url: URL, shown: String)] {
        let start = URL(fileURLWithPath: path).standardizedFileURL
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: start.path, isDirectory: &isFolder) else { return [] }
        let name = start.lastPathComponent
        if !isFolder.boolValue { return isCompiled(start) ? [(start, name)] : [] }
        var found: [(URL, String)] = []
        func visit(_ folder: URL, _ shown: String) {
            for child in ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted() {
                let url = folder.appendingPathComponent(child)
                let about = Tree.info(url.path)
                if about.isFolder { visit(url, shown + "/" + child) } else if about.isFile, isCompiled(url) { found.append((url, shown + "/" + child)) }
            }
        }
        visit(start, name)
        return found
    }

    /// Every file of a built bundle, by name, with its size. Empty for a path that is one file.
    static func contents(of path: String) -> [String: Int] {
        var sizes: [String: Int] = [:]
        func visit(_ folder: URL) {
            for child in ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted() {
                let url = folder.appendingPathComponent(child)
                let about = Tree.info(url.path)
                if about.isFolder { visit(url) } else if about.isFile { sizes[child, default: 0] += about.size }
            }
        }
        let start = URL(fileURLWithPath: path).standardizedFileURL
        if Tree.info(start.path).isFolder { visit(start) }
        return sizes
    }

    /// Mach-O, thin or fat, and static libraries.
    static func isCompiled(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        let head = [UInt8](handle.readData(ofLength: 8))
        guard head.count >= 4 else { return false }
        let magic = Array(head.prefix(4))
        if [[0xCF, 0xFA, 0xED, 0xFE], [0xCE, 0xFA, 0xED, 0xFE], [0xFE, 0xED, 0xFA, 0xCF], [0xFE, 0xED, 0xFA, 0xCE], [0xCA, 0xFE, 0xBA, 0xBE], [0xCA, 0xFE, 0xBA, 0xBF]].contains(magic) {
            return true
        }
        return head.elementsEqual(Array("!<arch>\n".utf8))
    }

    /// The texts in a compiled file: runs of printable characters that end where a C string ends. Each once, in order.
    static func strings(of url: URL) -> [String] {
        guard let data = try? Data(contentsOf: url, options: .alwaysMapped) else { return [] }
        var found: Set<String> = []
        data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            var start = -1
            for (offset, byte) in bytes.enumerated() {
                if byte >= 0x20, byte < 0x7F {
                    if start < 0 { start = offset }
                    continue
                }
                if byte == 0, start >= 0, offset - start >= 3, offset - start <= 200 {
                    found.insert(String(decoding: UnsafeRawBufferPointer(rebasing: bytes[start..<offset]), as: UTF8.self))
                }
                start = -1
            }
        }
        return found.sorted()
    }
}
