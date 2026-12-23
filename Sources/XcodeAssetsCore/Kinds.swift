import Foundation

/// What an asset is. Every file extension and every asset catalog type belongs to one kind.
public enum AssetKind: String, Codable, CaseIterable, Sendable {
    case image, color, icon, audio, video, font, scene, model, shader, data, script, archive

    public var summary: String {
        switch self {
        case .image: return "Pictures, textures and sprite sheets, loose or in an asset catalog"
        case .color: return "Named colours of an asset catalog"
        case .icon: return "App icons, icon sets and brand assets"
        case .audio: return "Sounds, music, sound banks and haptic patterns"
        case .video: return "Films"
        case .font: return "Fonts, by file name and by the names inside the file"
        case .scene: return "3D models, scenes, particles, tile maps, skeletons and animations"
        case .model: return "Machine learning models"
        case .shader: return "Shader files loaded by name"
        case .data: return "Data and text files: JSON, property lists, XML, CSV, YAML, text, databases, packs, certificates, data sets"
        case .script: return "Pages, style sheets and scripts shipped with the app: HTML, CSS, JavaScript, Lua"
        case .archive: return "Compiled asset catalogs (.car)"
        }
    }

    /// Kinds that are assets only where a project ships them: a JSON file in a repository is as often a tool's configuration.
    var needsMembership: Bool { self == .data || self == .script }
}

enum Kinds {
    static let extensions: [AssetKind: [String]] = [
        .image: ["png", "jpg", "jpeg", "gif", "heic", "heif", "webp", "pdf", "svg", "tiff", "tif", "bmp", "ico", "icns", "avif", "jxl",
                 "ktx", "ktx2", "astc", "pvr", "pkm", "basis", "dds", "tga", "exr", "hdr"],
        .audio: ["mp3", "wav", "aiff", "aif", "aifc", "caf", "m4a", "aac", "ogg", "oga", "flac", "mid", "midi", "opus", "amr", "ac3", "m4r", "sf2", "dls",
                 "bank", "fsb", "bnk", "wem", "xm", "mod", "s3m", "ahap"],
        .video: ["mp4", "mov", "m4v", "avi", "webm", "mkv", "mpg", "mpeg", "3gp"],
        .font: ["ttf", "otf", "ttc", "otc", "woff", "woff2", "fnt"],
        .scene: ["scn", "scnp", "dae", "obj", "mtl", "usdz", "usd", "usda", "usdc", "abc", "ply", "stl", "gltf", "glb", "fbx", "sks", "reality",
                 "tmx", "tsx", "skel", "atlas", "riv", "lottie", "c3b", "c3t", "csb", "csd", "ccb", "ccbi", "exportjson", "pex", "particle", "mesh", "anim"],
        .model: ["mlmodel", "mlpackage", "mlmodelc", "tflite", "onnx"],
        .shader: ["fsh", "vsh", "glsl", "frag", "vert", "shader", "metallib", "spv", "cso", "hlsl"],
        .data: ["json", "plist", "xml", "csv", "tsv", "yaml", "yml", "txt", "db", "sqlite", "sqlite3", "realm", "bin", "dat", "zip", "gz", "pb",
                "geojson", "gpx", "pak", "obb", "assetbundle", "unity3d", "mo", "po", "bfbs", "msgpack", "cer", "der", "pem", "crt", "p12"],
        .script: ["html", "htm", "css", "js", "lua", "luac", "jsc"],
        .archive: ["car"],
    ]

    static let kindOfExtension: [String: AssetKind] = {
        var map: [String: AssetKind] = [:]
        for (kind, list) in extensions { for name in list { map[name] = kind } }
        return map
    }()

    /// Wrappers around another file: `table.pvr.ccz` is the texture `table.pvr`, compressed.
    static let wrappers: Set<String> = ["ccz", "gz", "zst", "lz4", "br"]

    /// The kind of a loose file, by its extension; a compressed file has the kind of what it wraps.
    static func kind(ofFile name: String) -> AssetKind? {
        let ext = Paths.ext(name)
        if wrappers.contains(ext), let inner = kindOfExtension[Paths.ext(Paths.stem(name))] { return inner }
        return kindOfExtension[ext]
    }

    /// The name without its extension, and without the extension under a wrapper: `table` for `table.pvr.ccz`.
    static func assetStem(_ name: String) -> String {
        let stem = Paths.stem(name)
        if wrappers.contains(Paths.ext(name)), kindOfExtension[Paths.ext(stem)] != nil { return Paths.stem(stem) }
        return stem
    }

    /// Asset catalog types, and the kind of each.
    static let catalogTypes: [String: AssetKind] = [
        "imageset": .image, "colorset": .color, "appiconset": .icon, "launchimage": .image, "symbolset": .image, "dataset": .data,
        "textureset": .image, "cubetextureset": .image, "mipmapset": .image, "arresourcegroup": .data, "brandassets": .icon,
        "imagestack": .image, "solidimagestack": .icon, "stickerpack": .image, "stickersiconset": .icon, "complicationset": .icon,
        "gcdashboardimage": .image, "gcleaderboard": .image, "gcleaderboardset": .image, "iconset": .icon,
    ]

    /// Catalog types whose Contents.json names the files of the set.
    static let catalogTypesWithFiles: Set<String> = ["imageset", "appiconset", "launchimage", "dataset", "symbolset", "mipmapset", "stickersiconset"]
    /// Catalog types that are nothing without a file.
    static let catalogTypesNeedingFiles: Set<String> = ["imageset", "dataset", "symbolset"]
    /// Catalog types for which Xcode generates a symbol (`ImageResource`, `ColorResource`, `ACImageName…`).
    static let catalogTypesWithSymbols: Set<String> = ["imageset", "colorset", "symbolset"]

    static let catalogExtensions: Set<String> = ["xcassets", "xcstickers"]
    /// Files that go together under one name: when the first is used, so is the second, though no text says so.
    /// `anywhere`: the two may be in different folders (a CocosBuilder file and what it is published as); otherwise they share a folder.
    static let sets: [(from: String, to: String, anywhere: Bool)] = [
        ("ccbi", "ccb", true), ("ccb", "ccbi", true),       // what the game loads, and what it is published from
        ("skel", "atlas", false), ("json", "atlas", false), // a Spine skeleton and the atlas of its pictures
    ]
    /// The other forms a file goes by: what a scene is published as when the app is built (`Menu.ccbi` for `Menu.ccb`),
    /// and the two forms a Spine skeleton is exported in. A text that names one form names the file in the other.
    static let otherForms: [String: [String]] = ["ccbi": ["ccb"], "json": ["skel"], "skel": ["json"]]
    /// Where a dependency manager puts what it fetches: the folder, what has to be next to it, the folder inside it that holds the
    /// sources, and the manager. What is in there is read, and is not the project's to judge: the next install brings it back.
    static let fetchedFolders: [(name: String, beside: String?, inside: String?, manager: String)] = [
        ("Pods", nil, nil, "CocoaPods"),
        ("Carthage", nil, "Checkouts", "Carthage"),
        (".build", "Package.swift", "checkouts", "Swift packages"),
        ("SourcePackages", nil, "checkouts", "Swift packages"),
    ]
    /// Files that mark a folder as the project of another platform, whose assets are named by files this tool does not judge.
    static let androidMarkers: Set<String> = ["build.gradle", "build.gradle.kts", "AndroidManifest.xml"]
    /// Folders that are one asset: their inside is not looked at.
    static let packageKinds: [String: AssetKind] = ["mlpackage": .model, "mlmodelc": .model, "icon": .icon, "iconset": .icon]
    /// Folders that are never assets and never hold any.
    static let skippedFolderExtensions: Set<String> = [
        "framework", "xcframework", "app", "appex", "xcarchive", "dsym", "xcresult", "playground", "xcworkspace", "xcdatamodeld", "xcdatamodel",
        "xcmappingmodel", "swiftpm", "xctest",
    ]
    static let skippedFolderNames: Set<String> = [
        "DerivedData", "build", "node_modules", "vendor", "xcuserdata", "Settings.bundle",
    ]

    /// Scale and device markers of a loose picture: `hero@2x~ipad.png` is the asset `hero`.
    static func baseName(ofImage stem: String) -> String {
        var name = Substring(stem)
        for device in ["~ipad", "~iphone", "~mac", "~tv", "~watch", "~car"] where name.hasSuffix(device) {
            name = name.dropLast(device.count)
            break
        }
        if name.count > 3, name.hasSuffix("x"), let at = name.lastIndex(of: "@") {
            let scale = name[name.index(after: at)...].dropLast()
            if !scale.isEmpty, scale.allSatisfy(\.isNumber), at != name.startIndex { name = name[..<at] }
        }
        return String(name)
    }

    /// Files the system, the store or a tool loads by its own rule, so no code names them.
    static func convention(for name: String) -> String? {
        let lower = name.lowercased()
        let stem = Paths.stem(lower)
        if lower == "info.plist" || lower.hasSuffix("-info.plist") || lower.hasSuffix("_info.plist") { return "an Info.plist, read by the system" }
        if lower == "assets.car" { return "the compiled catalog of a bundle, read by the system" }
        if lower == "root.plist" { return "the root of a settings bundle, read by the system" }
        if lower == "exportoptions.plist" { return "export options, read by xcodebuild" }
        if lower == "default.metallib" { return "the default Metal library, loaded by Metal" }
        if ["readme", "license", "licence", "changelog", "notice", "contributing", "authors", "copying", "third-party-notices"].contains(stem) {
            return "a document of the repository"
        }
        if ["cmakelists.txt", "requirements.txt", "robots.txt", "package.json", "package-lock.json", "tsconfig.json", "composer.json",
            "apple-app-site-association", "itunesmetadata.plist"].contains(lower) {
            return "a file a tool reads by its name"
        }
        if stem.hasPrefix("default"), ["png", "jpg"].contains(Paths.ext(lower)) {
            let rest = Kinds.baseName(ofImage: stem).dropFirst("default".count)
            if rest.isEmpty || rest.hasPrefix("-") { return "a launch image, loaded by the system by its name" }
        }
        if stem.hasPrefix("itunesartwork") { return "store artwork, read by its name" }
        return nil
    }

    // MARK: Files that are read for references

    enum Language: String {
        case swift, c, interface, data, markup, plain
    }

    static let languages: [String: Language] = {
        var map: [String: Language] = [:]
        func add(_ language: Language, _ names: [String]) { for name in names { map[name] = language } }
        add(.swift, ["swift"])
        // Objective-C, Objective-C++, C and C++ share one reader: their string literals and comments are the same.
        add(.c, ["m", "mm", "h", "hh", "hpp", "hxx", "h++", "c", "cc", "cpp", "cxx", "c++", "inl", "ipp", "tpp", "pch"])
        add(.interface, ["storyboard", "xib"])
        add(.data, ["plist", "entitlements", "json", "xcstrings", "stringsdict", "sks", "scn", "scnp", "gltf", "geojson", "resolved",
                    "exportjson", "c3t", "ccb", "pex", "particle", "ahap", "lottie"])
        add(.markup, ["xml", "tmx", "tsx", "dae", "html", "htm", "xhtml", "svg", "csd"])
        add(.plain, ["md", "markdown", "txt", "yaml", "yml", "csv", "tsv", "css", "scss", "js", "mjs", "ts", "jsx", "lua", "py", "rb", "sh", "kt",
                     "java", "dart", "cs", "gd", "xcconfig", "strings", "atlas", "fnt", "mtl", "obj", "usda", "gyb", "stencil", "cmake", "metal",
                     "fsh", "vsh", "glsl", "frag", "vert", "shader", "hlsl", "po", "proto"])
        return map
    }()

    /// Files larger than this are not read for references.
    static let largestSource = 8 << 20
}

extension AssetKind {
    public static func extensions(of kind: AssetKind) -> [String] { (Kinds.extensions[kind] ?? []).sorted() }
    public static func catalogTypes(of kind: AssetKind) -> [String] { Kinds.catalogTypes.filter { $0.value == kind }.keys.sorted() }
}
