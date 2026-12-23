import XCTest
@testable import XcodeAssetsCore

class FolderTestCase: XCTestCase {
    let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("xcode-assets-" + UUID().uuidString).resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    func write(_ path: String, _ text: String) throws {
        try writeData(path, Data(text.utf8))
    }

    func writeData(_ path: String, _ data: Data) throws {
        let url = folder.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
    }

    /// A set of an asset catalog with one file.
    func imageSet(_ path: String, file: String = "a.png", bytes: String? = nil) throws {
        try write("\(path)/Contents.json", #"{"images":[{"idiom":"universal","filename":"\#(file)"}],"info":{"author":"xcode","version":1}}"#)
        try write("\(path)/\(file)", bytes ?? path)
    }

    func colorSet(_ path: String) throws {
        try write("\(path)/Contents.json", #"{"colors":[{"idiom":"universal"}],"info":{"author":"xcode","version":1}}"#)
    }

    func scan(_ options: Options = Options()) throws -> Analysis {
        try Analysis(folder: folder.path, options: options)
    }

    func status(_ analysis: Analysis, _ path: String, file: StaticString = #filePath, line: UInt = #line) throws -> Status {
        try XCTUnwrap(analysis.assets.first { $0.asset.path == path }, "no asset \(path) among \(analysis.assets.map(\.asset.path))", file: file, line: line).status
    }

    func ids(_ analysis: Analysis, _ strategy: Strategy, strict: Bool = false) -> [String] {
        analysis.findings(strategies: [strategy], strict: strict).map(\.id)
    }

    /// The example project, copied so that a test can change it.
    func copyOfExample() throws -> URL {
        let copy = folder.appendingPathComponent("Game")
        try FileManager.default.copyItem(at: repository.appendingPathComponent("Examples/Game"), to: copy)
        return copy
    }
}

final class ReaderTests: XCTestCase {
    func swift(_ text: String) -> FileReading { SwiftReader.read(Array(text.utf8), wanted: ["Classifier"]) }
    func c(_ text: String) -> FileReading { CReader.read(Array(text.utf8), wanted: ["Classifier"]) }

    func testSwiftLiteralsLeaveCommentsOut() {
        let reading = swift("""
            let a = "one" // "two"
            /* "three" /* "four" */ "five" */
            let b = #"six "quoted""#
            let c = "se\\"ven"
            """)
        XCTAssertEqual(reading.mentions.map(\.text), ["one", "six \"quoted\"", "se\"ven"])
        XCTAssertEqual(reading.mentions.map(\.line), [1, 3, 4])
    }

    func testSwiftInterpolationBecomesAPattern() {
        let reading = swift(#"let a = "level_\(n)_\(name("inner")).json"; let b = String(format: "frame%02d", 3)"#)
        XCTAssertEqual(reading.mentions.map(\.text), ["inner", "level_*_*.json", "frame*"])
        XCTAssertEqual(reading.mentions[1].parts, ["level_", "_", ".json"])
        XCTAssertEqual(reading.mentions[2].parts, ["frame", ""])
    }

    func testSwiftCallsThatLoadAssets() {
        let reading = swift("""
            Image("logo")
            Color("tint")
            UIImage(named: "hero")
            UIImage(named: "theirs", in: otherBundle, compatibleWith: nil)
            Image(systemName: "star")
            Bundle.main.url(forResource: "intro", withExtension: "mp4")
            other.url(forResource: "x", withExtension: "mp4")
            SKTextureAtlas(named: "Sparks")
            NSDataAsset(name: "blob")
            print("plain")
            """)
        let lookups = Dictionary(reading.mentions.map { ($0.text, $0.lookup) }, uniquingKeysWith: { first, _ in first })
        XCTAssertEqual(lookups["logo"], .image)
        XCTAssertEqual(lookups["tint"], .color)
        XCTAssertEqual(lookups["hero"], .image)
        XCTAssertEqual(lookups["theirs"], .some(nil))
        XCTAssertEqual(lookups["star"], .some(nil))
        XCTAssertEqual(lookups["intro"], .resource("mp4"))
        XCTAssertEqual(lookups["x"], .some(nil))
        XCTAssertEqual(lookups["Sparks"], .atlas)
        XCTAssertEqual(lookups["blob"], .data)
        XCTAssertEqual(lookups["plain"], .some(nil))
    }

    func testSwiftSymbols() {
        let reading = swift("""
            Image(.heroBanner)
            UIColor(resource: .accent)
            let x: ImageResource = .Icons.home
            ImageResource.logo
            view.padding(.top)
            foo.bar
            Classifier()
            """)
        let anchored = reading.symbols.filter(\.anchored).map(\.key)
        XCTAssertEqual(anchored, ["herobanner", "accent", "icons", "home", "logo"])
        // What stands after another name may be the accessor of a generator; what is called is not an asset.
        XCTAssertEqual(reading.symbols.filter { !$0.anchored }.map(\.key), ["top", "bar"])
        XCTAssertEqual(SwiftReader.read(Array("a.padding(.top); foo.bar; Image(.hero)".utf8), wanted: [], symbols: ["bar"]).symbols.map(\.key), ["bar", "hero"])
        XCTAssertEqual(reading.symbols.first { $0.key == "accent" }?.isColor, true)
        XCTAssertEqual(reading.identifiers, ["Classifier": 7])
    }

    func testObjectiveCLiterals() {
        let reading = c("""
            #import "Header.h"
            #include <string>
            NSString *a = @"one"; // @"two"
            /* "three" */
            const char *b = "fo" "ur" @"!";
            char quote = '"';
            NSString *f = [NSString stringWithFormat:@"pocket_%d.png", 3];
            #define NAME @"five"
            """)
        XCTAssertEqual(reading.mentions.map(\.text), ["one", "four!", "pocket_*.png", "five"])
        XCTAssertEqual(reading.mentions.map(\.line), [3, 5, 7, 8])
    }

    func testCPlusPlusLiterals() {
        let reading = c(#"""
            auto a = R"x(raw "text")x";
            auto b = u8"utf";
            auto c = L"wide";
            int n = 1'000;
            auto d = "after";
            """#)
        XCTAssertEqual(reading.mentions.map(\.text), ["raw \"text\"", "utf", "wide", "after"])
    }

    func testCFamilyCallsThatLoadAssets() {
        let reading = c("""
            [UIImage imageNamed:@"cue"];
            [UIImage imageNamed:@"theirs" inBundle:other compatibleWithTraitCollection:nil];
            [UIColor colorNamed:@"tint"];
            [[NSBundle mainBundle] pathForResource:@"levels" ofType:@"json"];
            [SKTextureAtlas atlasNamed:@"Sparks"];
            Sprite::create("table.png");
            saveScreenshot("shot.png");
            fopen("notes.txt", "r");
            log("hello");
            UIImage *x = [UIImage imageNamed:ACImageNameCushionTop];
            """)
        let lookups = Dictionary(reading.mentions.map { ($0.text, $0.lookup) }, uniquingKeysWith: { first, _ in first })
        XCTAssertEqual(lookups["cue"], .image)
        XCTAssertEqual(lookups["theirs"], .some(nil))
        XCTAssertEqual(lookups["tint"], .color)
        XCTAssertEqual(lookups["levels"], .resource("json"))
        XCTAssertEqual(lookups["Sparks"], .atlas)
        XCTAssertEqual(lookups["table.png"], .file)
        XCTAssertEqual(lookups["shot.png"], .some(nil))
        XCTAssertEqual(lookups["notes.txt"], .some(nil))
        XCTAssertEqual(lookups["hello"], .some(nil))
        XCTAssertEqual(reading.symbols.map(\.key), ["cushiontop"])
        XCTAssertEqual(reading.symbols.first?.anchored, true)
    }

    func testFormatParts() {
        XCTAssertEqual(Readers.formatParts("frame%02d.png"), ["frame", ".png"])
        XCTAssertEqual(Readers.formatParts("%@_%ld"), ["", "_", ""])
        XCTAssertEqual(Readers.formatParts("%1$@-x"), ["", "-x"])
        XCTAssertNil(Readers.formatParts("100%"))
        XCTAssertNil(Readers.formatParts("50%% off"))
        XCTAssertNil(Readers.formatParts("plain"))
    }

    func testPlainText() {
        var mentions: [Mention] = []
        Readers.plain("image: art/table.png\nsee \"my file.png\", and docs/shot.png.\nframe_%d.png", into: &mentions)
        XCTAssertEqual(mentions.map(\.text), ["image", "art/table.png", "see", "my", "my file.png", "file.png", "and", "docs/shot.png", "frame_*.png"])
        XCTAssertEqual(mentions.first { $0.text == "docs/shot.png" }?.line, 2)
    }

    func testInterfaceFile() {
        var reading = FileReading()
        Readers.markup("""
            <imageView image="Rack" id="a"/>
            <imageView image="star.fill" catalog="system" id="b"/>
            <namedColor name="Felt &amp; Co"/>
            """, interface: true, into: &reading)
        let lookups = Dictionary(reading.mentions.map { ($0.text, $0.lookup) }, uniquingKeysWith: { first, _ in first })
        XCTAssertEqual(lookups["Rack"], .image)
        XCTAssertEqual(lookups["star.fill"], .some(nil))
        XCTAssertEqual(lookups["Felt & Co"], .color)
    }

    func testSpriteSheetNames() {
        XCTAssertEqual(Readers.packedNames(["frames": ["b.png": [:], "a.png": [:]], "metadata": [:]]), ["a.png", "b.png"])
        XCTAssertEqual(Readers.packedNames(["frames": [["filename": "x.png"], ["filename": "y.png"]], "meta": [:]]), ["x.png", "y.png"])
        XCTAssertEqual(Readers.packedNames(["frames": ["a": 1]]), [])
        XCTAssertEqual(Readers.packedNames(atlas: "\nskeleton.png\nsize: 64,64\nfilter: Linear,Linear\nhead\n  rotate: false\n  xy: 2, 2\narm\n  rotate: true\n"), ["arm", "head"])
    }

    func testNamesAndKinds() {
        XCTAssertEqual(Kinds.baseName(ofImage: "hero@2x"), "hero")
        XCTAssertEqual(Kinds.baseName(ofImage: "hero@3x~ipad"), "hero")
        XCTAssertEqual(Kinds.baseName(ofImage: "mail@home"), "mail@home")
        XCTAssertEqual(Kinds.kind(ofFile: "table.pvr.ccz"), .image)
        XCTAssertEqual(Kinds.assetStem("table.pvr.ccz"), "table")
        XCTAssertEqual(Kinds.kind(ofFile: "notes.gz"), .data)
        XCTAssertNil(Kinds.kind(ofFile: "main.swift"))
        XCTAssertNotNil(Kinds.convention(for: "Info.plist"))
        XCTAssertNotNil(Kinds.convention(for: "Default-568h@2x.png"))
        XCTAssertNil(Kinds.convention(for: "DefaultAvatar.png"))
        // Every extension belongs to one kind only.
        let all = Kinds.extensions.values.flatMap { $0 }
        XCTAssertEqual(all.count, Set(all).count)
    }

    func testGlob() throws {
        XCTAssertTrue(try Glob("Generated").matches(path: "App/Generated/a.png"))
        XCTAssertTrue(try Glob("*.png").matches(path: "App/a.png"))
        XCTAssertTrue(try Glob("App/**").matches(path: "App/x/a.png"))
        XCTAssertTrue(try Glob("App/Art").matches(path: "App/Art/a.png"))
        XCTAssertFalse(try Glob("App/*.png").matches(path: "App/x/a.png"))
        XCTAssertTrue(try Glob("remote_*").matches(name: "remote_banner"))
        XCTAssertFalse(try Glob("remote_*").matches(name: "a_remote_banner"))
        XCTAssertThrowsError(try Glob(""))
    }

    func testFits() {
        XCTAssertTrue(Analysis.fits("level_12", ["level_", ""]) == (true, true))
        XCTAssertTrue(Analysis.fits("level_final", ["level_", ""]) == (true, false))
        XCTAssertTrue(Analysis.fits("a_1_b_2.png", ["a_", "_b_", ".png"]) == (true, true))
        XCTAssertFalse(Analysis.fits("other", ["level_", ""]).fits)
        XCTAssertFalse(Analysis.fits("ab", ["ab", "b"]).fits)
    }

    func testSizesReadTheSameEverywhere() {
        XCTAssertEqual(readableBytes(0), "0 B")
        XCTAssertEqual(readableBytes(999), "999 B")
        XCTAssertEqual(readableBytes(1000), "1.0 kB")
        XCTAssertEqual(readableBytes(3_250_000), "3.2 MB")
    }
}

final class AnalysisTests: FolderTestCase {
    func testUnusedFollowsReferencesFromTheCodeOutwards() throws {
        try write("main.swift", #"let level = "level1.json""#)
        try write("level1.json", #"{"picture": "rock.png", "next": "level2.json"}"#)
        try write("level2.json", #"{"picture": "tree.png"}"#)
        try write("rock.png", "r")
        try write("tree.png", "t")
        // Two files that name each other, and that nothing else names.
        try write("old_a.json", #"{"next": "old_b.json", "picture": "moss.png"}"#)
        try write("old_b.json", #"{"next": "old_a.json"}"#)
        try write("moss.png", "m")
        let analysis = try scan()
        XCTAssertEqual(ids(analysis, .unused), ["unused:moss.png", "unused:old_a.json", "unused:old_b.json"])
        XCTAssertEqual(try status(analysis, "tree.png"), .used)
        let moss = try XCTUnwrap(analysis.findings(strategies: [.unused]).first { $0.path == "moss.png" })
        XCTAssertEqual(moss.message, "only unused assets refer to it: old_a.json")
        XCTAssertEqual(moss.evidence.first?.fromUnused, true)
        XCTAssertEqual(moss.evidence.first?.line, 1)
    }

    func testCommentedCodeIsNotAReference() throws {
        try write("a.swift", "// let image = UIImage(named: \"gone\")\nlet x = \"kept\"")
        try write("b.m", "/* [UIImage imageNamed:@\"gone\"]; */")
        try write("gone.png", "g")
        try write("kept.png", "k")
        XCTAssertEqual(ids(try scan(), .unused), ["unused:gone.png"])
    }

    func testObjectiveCAndCPlusPlusProject() throws {
        try write("View.m", #"UIImage *a = [UIImage imageNamed:@"cue"]; NSString *s = [NSString stringWithFormat:@"pocket_%d", i];"#)
        try write("Engine.mm", #"auto atlas = [SKTextureAtlas atlasNamed:@"Sparks"]; std::string shader = "shaders/felt.fsh";"#)
        try write("Audio.cpp", #"void go() { play("sounds/" "break.wav"); Texture::load(R"(art\table.pvr.ccz)"); }"#)
        try write("Names.hpp", "#define kMusic \"theme\"\n#include \"unused.ogg\"")
        for file in ["cue.png", "cue@2x.png", "pocket_1.png", "pocket_2.png", "Sparks.atlas/s1.png", "shaders/felt.fsh", "sounds/break.wav",
                     "art/table.pvr.ccz", "theme.mp3", "unused.ogg", "idle.wav"] {
            try write(file, file)
        }
        let analysis = try scan()
        XCTAssertEqual(ids(analysis, .unused), ["unused:idle.wav", "unused:unused.ogg"])
        XCTAssertEqual(try status(analysis, "pocket_1.png"), .likelyUsed)
        XCTAssertEqual(try status(analysis, "Sparks.atlas/s1.png"), .likelyUsed)
        XCTAssertEqual(try status(analysis, "art/table.pvr.ccz"), .used)
        // The two scales of the cue are one asset.
        let cue = try XCTUnwrap(analysis.assets.first { $0.asset.name == "cue" })
        XCTAssertEqual(cue.asset.files, ["cue.png", "cue@2x.png"])
        XCTAssertEqual(ids(analysis, .unused, strict: true), ["unused:Sparks.atlas/s1.png", "unused:idle.wav", "unused:pocket_1.png", "unused:pocket_2.png", "unused:unused.ogg"])
    }

    func testNamesPutTogetherWhenTheProgramRunsAreGuesses() throws {
        try write("a.swift", """
            enum Sound: String { case click, pop = "pop_loud"; case swoosh(Int) }
            switch x { case .other: break; case let y: break }
            let icon = UIImage(named: "icon_" + name)
            let state = name + "_selected"
            let music = "music/" + track
            let picture = Asset.heroBanner.image
            """)
        try write("b.m", #"NSString *n = [@"tile-" stringByAppendingString:kind];"#)
        for file in ["click.wav", "pop.wav", "pop_loud.wav", "swoosh.wav", "other.wav", "y.wav", "icon_home.png", "button_selected.png", "music/theme.mp3",
                     "tile-grass.png", "hero_banner.png", "idle.png"] {
            try write(file, file)
        }
        let analysis = try scan()
        XCTAssertEqual(ids(analysis, .unused), ["unused:idle.png", "unused:other.wav", "unused:pop.wav", "unused:y.wav"])
        func kind(_ path: String) throws -> String? {
            XCTAssertEqual(try status(analysis, path), .likelyUsed, path)
            return analysis.assets.first { $0.asset.path == path }?.evidence.first?.kind
        }
        XCTAssertEqual(try kind("click.wav"), "enum")
        XCTAssertEqual(try kind("swoosh.wav"), "enum")
        XCTAssertEqual(try kind("icon_home.png"), "pattern")
        XCTAssertEqual(try kind("button_selected.png"), "pattern")
        XCTAssertEqual(try kind("music/theme.mp3"), "pattern")
        XCTAssertEqual(try kind("tile-grass.png"), "pattern")
        XCTAssertEqual(try kind("hero_banner.png"), "symbol")
        XCTAssertEqual(try status(analysis, "pop_loud.wav"), .used)
    }

    func testWithoutAProjectTheIconIsNotHeldAgainstTheFolder() throws {
        try write("A.xcassets/AppIcon.appiconset/Contents.json", "{}")
        try colorSet("A.xcassets/AccentColor.colorset")
        try colorSet("A.xcassets/Other.colorset")
        XCTAssertEqual(ids(try scan(), .unused), ["unused:A.xcassets/Other.colorset"])
        // With a project that names no icon, the icon is unused.
        let example = try copyOfExample()
        let project = example.appendingPathComponent("Game.xcodeproj/project.pbxproj")
        try String(contentsOf: project, encoding: .utf8).replacingOccurrences(of: "ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon;", with: "")
            .write(to: project, atomically: true, encoding: .utf8)
        XCTAssertTrue(try Analysis(folder: example.path).findings(strategies: [.unused]).contains { $0.path == "Game/Assets.xcassets/AppIcon.appiconset" })
    }

    func testAPictureOfADocumentIsNotMissedInTheApp() throws {
        let example = try copyOfExample()
        try Data("# Game\n\n![The table](Design/mockup.png)\n".utf8).write(to: example.appendingPathComponent("README.md"))
        let found = try Analysis(folder: example.path).findings(strategies: [.unused, .unbundled]).map(\.id)
        XCTAssertFalse(found.contains("unused:Design/mockup.png"))
        XCTAssertFalse(found.contains("unbundled:Design/mockup.png"))
        XCTAssertTrue(found.contains("unbundled:Game/Resources/sounds/unused_jingle.mp3"))
    }

    func testManyAssetsAndManyPatternsAreStillQuick() throws {
        for number in 0..<3000 { try write("art/sprite_\(number % 50)_\(number).png", "\(number)") }
        var code = ""
        for number in 0..<400 { code += "let a\(number) = \"sprite_\(number % 50)_\\(n)\"; let b\(number) = \"\\(n)_frame\(number).png\"\n" }
        for file in 0..<40 { try write("Sources/File\(file).swift", code) }
        let start = Date()
        let analysis = try scan()
        XCTAssertEqual(analysis.assets.count, 3000)
        XCTAssertEqual(analysis.findings(strategies: [.unused]).count, 0)
        XCTAssertLessThan(Date().timeIntervalSince(start), 20)
    }

    func testCatalogNamesNamespacesAndSymbols() throws {
        try write("A.xcassets/Contents.json", "{}")
        try write("A.xcassets/Icons/Contents.json", #"{"properties":{"provides-namespace":true}}"#)
        try imageSet("A.xcassets/Icons/home.imageset")
        try imageSet("A.xcassets/Plain/away.imageset")
        try imageSet("A.xcassets/hero-banner.imageset")
        try imageSet("A.xcassets/title.imageset")
        try imageSet("A.xcassets/idle.imageset")
        try imageSet("A.xcassets/cushion_top.imageset")
        try colorSet("A.xcassets/AccentColor.colorset")
        try colorSet("A.xcassets/Felt.colorset")
        try write("a.swift", """
            Image("Icons/home"); Image("away"); Image(.heroBanner); Color(.accent)
            label.font = .title
            """)
        try write("b.m", "UIImage *x = [UIImage imageNamed:ACImageNameCushionTop];")
        let analysis = try scan()
        XCTAssertEqual(analysis.assets.first { $0.asset.type == "imageset" && $0.asset.name.hasSuffix("home") }?.asset.name, "Icons/home")
        XCTAssertEqual(ids(analysis, .unused), ["unused:A.xcassets/Felt.colorset", "unused:A.xcassets/idle.imageset"])
        // `.title` could be the image, and could be a font: a guess.
        XCTAssertEqual(try status(analysis, "A.xcassets/title.imageset"), .likelyUsed)
        XCTAssertEqual(try status(analysis, "A.xcassets/hero-banner.imageset"), .used)
        XCTAssertEqual(try status(analysis, "A.xcassets/AccentColor.colorset"), .used)
        XCTAssertEqual(try status(analysis, "A.xcassets/cushion_top.imageset"), .used)
    }

    func testAScaledFileNameAndAnExtensionNameTheAsset() throws {
        try write("a.swift", #"let a = "hero@3x.png"; let b = "banner.png"; let c = "art/My%20File.png""#)
        try write("hero.png", "h")
        try imageSet("A.xcassets/banner.imageset")
        try write("My File.png", "m")
        XCTAssertEqual(ids(try scan(), .unused), [])
    }

    func testModelsFontsAndConventions() throws {
        try write("a.swift", #"let model = try Classifier(configuration: .init()); let font = UIFont(name: "Menlo-Bold", size: 12)"#)
        try write("Classifier.mlmodel", "m")
        try write("Other.mlmodel", "o")
        try write("Info.plist", "<plist><dict><key>CFBundleIdentifier</key><string>a</string></dict></plist>")
        try write("Custom.plist", "<plist><dict><key>CFBundleExecutable</key><string>a</string></dict></plist>")
        try write("LICENSE.txt", "MIT")
        let system = URL(fileURLWithPath: "/System/Library/Fonts/Menlo.ttc")
        let hasFont = FileManager.default.fileExists(atPath: system.path)
        if hasFont { try writeData("Code.ttc", Data(contentsOf: system)) }
        let analysis = try scan()
        XCTAssertEqual(ids(analysis, .unused), ["unused:Other.mlmodel"])
        if hasFont {
            let evidence = try XCTUnwrap(analysis.assets.first { $0.asset.path == "Code.ttc" }).evidence
            XCTAssertEqual(evidence.first?.text, "Menlo-Bold")
        }
    }

    func testCatalogProblems() throws {
        try imageSet("A.xcassets/ok.imageset")
        try write("A.xcassets/ok.imageset/extra.png", "x")
        try write("A.xcassets/ghost.imageset/Contents.json", #"{"images":[{"filename":"ghost.png"}]}"#)
        try write("A.xcassets/empty.imageset/Contents.json", #"{"images":[{"idiom":"universal"}]}"#)
        try write("A.xcassets/bad.imageset/Contents.json", "{")
        try write("A.xcassets/none.imageset/a.png", "a")
        try colorSet("A.xcassets/c.colorset")
        let analysis = try scan()
        XCTAssertEqual(ids(analysis, .stray), ["stray:A.xcassets/ok.imageset/extra.png"])
        let broken = analysis.findings(strategies: [.broken])
        XCTAssertEqual(broken.map(\.id), ["broken:A.xcassets/bad.imageset", "broken:A.xcassets/empty.imageset", "broken:A.xcassets/ghost.imageset", "broken:A.xcassets/none.imageset"])
        XCTAssertEqual(broken.map(\.message), ["its Contents.json is not valid JSON", "it names no file: there is nothing in it to show",
                                               "its Contents.json names ghost.png, which is not there", "it has no Contents.json"])
    }

    func testDuplicatesCollisionsAndLarge() throws {
        try write("a/one.png", "same bytes")
        try write("b/two.png", "same bytes")
        try write("c/three.png", "other bytes")
        try imageSet("A.xcassets/logo.imageset", bytes: "same bytes")
        try imageSet("B.xcassets/logo.imageset", bytes: "b")
        try writeData("big.mp4", Data(count: 5000))
        var options = Options()
        options.largeBytes = 4000
        let analysis = try scan(options)
        let duplicates = analysis.findings(strategies: [.duplicates])
        XCTAssertEqual(duplicates.map(\.id), ["duplicates:A.xcassets/logo.imageset/a.png"])
        XCTAssertEqual(duplicates.first?.related, ["a/one.png", "b/two.png"])
        XCTAssertEqual(duplicates.first?.bytes, 20)
        let collisions = analysis.findings(strategies: [.collisions])
        XCTAssertEqual(collisions.map(\.id), ["collisions:image:logo"])
        XCTAssertEqual(collisions.first?.related, ["B.xcassets/logo.imageset"])
        XCTAssertEqual(ids(analysis, .large), ["large:big.mp4"])
        // large runs only when it is asked for.
        XCTAssertFalse(analysis.report().findings.contains { $0.strategy == .large })
    }

    func testMissing() throws {
        try write("a.swift", """
            Image("there"); Image("Gone"); Color("tint"); Color("nope")
            Bundle.main.url(forResource: "movie", withExtension: "mp4")
            Bundle.main.url(forResource: "Model", withExtension: "momd")
            Image("made_\\(up)")
            UIImage(named: "frame.png")
            """)
        try write("b.mm", #"Sprite::create("THERE.png"); Sprite::create("packed.png");"#)
        try write("there.png", "t")
        try write("sheet.json", #"{"frames": {"packed.png": {}, "idle.png": {}}, "meta": {"image": "there.png"}}"#)
        try colorSet("A.xcassets/tint.colorset")
        let analysis = try scan()
        let missing = analysis.findings(strategies: [.missing])
        XCTAssertEqual(missing.map(\.id), ["missing:a.swift:1:Gone", "missing:a.swift:1:nope", "missing:a.swift:2:movie", "missing:a.swift:5:frame.png", "missing:b.mm:1:THERE.png"])
        XCTAssertEqual(missing.map(\.kind), [.image, .color, .video, .image, .image])
        XCTAssertTrue(try XCTUnwrap(missing.last).message.contains("'there.png' differs only in capitals"))
        XCTAssertEqual(missing[2].name, "movie.mp4")
        // The sheet is not loaded by anything here, so it is unused, and its frames are not counted against it twice.
        XCTAssertEqual(ids(analysis, .packed), [])
        try write("c.cpp", #"cache->addSpriteFramesWithFile("sheet.json");"#)
        let packed = try scan().findings(strategies: [.packed])
        XCTAssertEqual(packed.map(\.id), ["packed:sheet.json"])
        XCTAssertEqual(packed.first?.related, ["idle.png"])
    }

    func testConfigurationAndOptions() throws {
        try write("a.png", "a")
        try write("remote_b.png", "b")
        try write("Generated/c.png", "c")
        try write("Pods/d.png", "d")
        try write(".hidden/e.png", "e")
        XCTAssertEqual(ids(try scan(), .unused), ["unused:Generated/c.png", "unused:a.png", "unused:remote_b.png"])
        try write(Configuration.fileName, #"{"exclude": ["Generated"], "keep": ["remote_*"], "strategies": ["unused", "large"], "largeBytes": 1}"#)
        let analysis = try scan()
        XCTAssertEqual(analysis.report().findings.map(\.id), ["unused:a.png", "large:a.png", "large:remote_b.png"])
        XCTAssertEqual(analysis.assets.first { $0.asset.path == "remote_b.png" }?.evidence.first?.kind, "keep")
        var options = Options()
        options.keep = ["a.png"]
        options.strategies = [.unused]
        XCTAssertEqual(try scan(options).report().findings.map(\.id), [])
        try write(Configuration.fileName, #"{"keeps": []}"#)
        XCTAssertThrowsError(try scan()) { XCTAssertTrue("\($0)".contains("unknown key keeps")) }
        try write(Configuration.fileName, "[")
        XCTAssertThrowsError(try scan())
        XCTAssertThrowsError(try Analysis(folder: folder.path + "/nothing"))
    }

    func testDataFilesCountOnlyWhereSomethingShipsThem() throws {
        let example = try copyOfExample()
        try Data("{}".utf8).write(to: example.appendingPathComponent("package.json"))
        try Data("{}".utf8).write(to: example.appendingPathComponent("tool-settings.json"))
        let paths = try Analysis(folder: example.path).assets.map(\.asset.path)
        XCTAssertFalse(paths.contains("tool-settings.json"))
        XCTAssertTrue(paths.contains("Game/Resources/levels.json"))
        // In a Swift package there is no list of members: what is in the package counts.
        try write("Pack/Package.swift", "// swift-tools-version: 5.10")
        try write("Pack/Sources/Pack/Resources/data.json", "{}")
        XCTAssertTrue(try scan().assets.map(\.asset.path).contains("Pack/Sources/Pack/Resources/data.json"))
    }

    func testFilesThatGoTogetherAreUsedTogether() throws {
        try write("a.m", #"""
            id menu = [reader nodeGraphFromFile:@"Menu.ccbi" owner:self];
            UIImage *sheet = [UIImage imageNamed:@"hud.png"];
            NSData *config = [self load:@"config.json"];
            """#)
        try write("config.json", #"{"header": "Season_7Header.ccbi", "sprite": "prize.png"}"#)
        // What the game loads, and what it is published from, which names the pictures.
        try write("ccb/Menu.ccbi", "binary")
        try write("ccb/Menu.ccb", "<plist><string>Spine/hero.json</string><string>button.png</string></plist>")
        try write("ccb/Old.ccbi", "binary")
        try write("ccb/Old.ccb", "<plist><string>old_button.png</string></plist>")
        // Published only when the app is built: the name with `.ccbi` is the file with `.ccb`.
        try write("ccb/Season_7Header.ccb", "<plist/>")
        // A Spine skeleton is named as `.json` and exported as `.skel`; its atlas and picture come with it.
        let atlas = { (name: String) in "\n\(name).png\nsize: 64,64\nformat: RGBA8888\nfilter: Linear,Linear\nrepeat: none\narm\n  rotate: false\n  xy: 2, 2\n" }
        for name in ["hero", "ghost"] {
            try write("Spine/\(name).skel", name)
            try write("Spine/\(name).atlas", atlas(name))
            try write("art/spine/\(name).png", name)
        }
        // A sheet packed from a folder when the app is built, and a name the program adds an ending to.
        for file in ["art/button.png", "art/old_button.png", "art/hud/coin.png", "art/prize_01.png", "art/prize_gold.png"] { try write(file, file) }
        let analysis = try scan()
        XCTAssertEqual(ids(analysis, .unused), ["unused:Spine/ghost.atlas", "unused:Spine/ghost.skel", "unused:art/hud/coin.png", "unused:art/old_button.png",
                                                "unused:art/spine/ghost.png", "unused:ccb/Old.ccb", "unused:ccb/Old.ccbi"])
        for path in ["ccb/Menu.ccb", "ccb/Menu.ccbi", "ccb/Season_7Header.ccb", "Spine/hero.skel", "Spine/hero.atlas", "art/spine/hero.png", "art/button.png"] {
            XCTAssertEqual(try status(analysis, path), .used, path)
        }
        XCTAssertEqual(try status(analysis, "art/prize_01.png"), .likelyUsed)
        XCTAssertEqual(try status(analysis, "art/prize_gold.png"), .likelyUsed)
        // `hud.png` is not missing: there is a folder `hud` to pack it from. The regions of a Spine atlas are named by its skeleton.
        XCTAssertEqual(ids(analysis, .missing), [])
        XCTAssertEqual(ids(analysis, .packed), [])
    }

    func testWhatBelongsToOthersIsNotJudged() throws {
        // A bundle that comes with a library, and the project of another platform.
        for file in ["libs/Ads.bundle/close.png", "libs/Ads.bundle/Assets.car", "android/build.gradle", "android/res/drawable/icon.png", "loose.png"] {
            try write(file, file)
        }
        try write("android/src/Main.java", #"String name = "loose.png";"#)
        let analysis = try scan()
        XCTAssertEqual(analysis.assets.map(\.asset.path), ["libs/Ads.bundle/Assets.car", "libs/Ads.bundle/close.png", "loose.png"])
        XCTAssertEqual(analysis.findings(strategies: [.unused, .packed]).map(\.id), [])
        XCTAssertEqual(try status(analysis, "loose.png"), .used)
        XCTAssertEqual(analysis.notes, ["android is an Android project: its files are read for references, and its own assets are not judged"])
    }

    func testASubmoduleIsARepositoryOfItsOwn() throws {
        try write(".gitmodules", """
            [submodule "Shared"]
            \tpath = Shared
            \turl = ssh://example/shared.git
            [submodule "Engine"]
            \tpath = Engine
            """)
        try write("Shared/.git", "gitdir: ../.git/modules/Shared")
        try write("a.swift", #"let a = UIImage(named: "used")"#)
        for file in ["own.png", "Shared/used.png", "Shared/ghost.png"] { try write(file, file) }
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("Engine"), withIntermediateDirectories: true)

        let analysis = try scan()
        let report = analysis.report(strategies: [.unused])
        XCTAssertEqual(report.findings.map(\.id), ["unused:Shared/ghost.png", "unused:own.png"])
        XCTAssertEqual(report.findings.map(\.repository), ["Shared", nil])
        XCTAssertEqual(report.repositories, [
            Repository(path: ".", checkedOut: true, assets: 1, bytes: 7, findings: 1, deletableBytes: 7),
            Repository(path: "Engine", checkedOut: false),
            Repository(path: "Shared", checkedOut: true, assets: 2, bytes: 31, findings: 1, deletableBytes: 16),
        ])
        XCTAssertEqual(analysis.missingSubmodules, ["Engine"])
        XCTAssertTrue(analysis.notes.contains { $0.hasPrefix("the submodule Engine is not checked out") })

        var only = Options()
        only.repositories = ["Shared"]
        XCTAssertEqual(try scan(only).findings(strategies: [.unused]).map(\.id), ["unused:Shared/ghost.png"])
        only.repositories = ["."]
        XCTAssertEqual(try scan(only).findings(strategies: [.unused]).map(\.id), ["unused:own.png"])
        only.repositories = ["Nope"]
        XCTAssertThrowsError(try scan(only)) { XCTAssertTrue("\($0)".contains("they are ., Engine, Shared"), "\($0)") }

        // A submodule that is not checked out may hold the code that names an asset: nothing is deleted until that is settled.
        var request = DeleteRequest()
        request.strategies = [.unused]
        XCTAssertThrowsError(try analysis.delete(request)) { XCTAssertTrue("\($0)".contains("the submodule Engine is not checked out"), "\($0)") }
        request.dryRun = true
        XCTAssertTrue(try analysis.delete(request).notes.contains { $0.contains("a real delete is refused") })
        // The files of a submodule are another repository's: they stay unless that is asked for.
        request.dryRun = false
        request.allowMissingSubmodules = true
        var done = try scan().delete(request)
        XCTAssertEqual(done.removed.map(\.id), ["unused:own.png"])
        XCTAssertEqual(done.skipped.map(\.id), ["unused:Shared/ghost.png"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("Shared/ghost.png").path))
        request.submodules = true
        done = try scan().delete(request)
        XCTAssertEqual(done.removed, [Removal(id: "unused:Shared/ghost.png", files: ["Shared/ghost.png"], bytes: 16, repository: "Shared")])
        XCTAssertTrue(done.notes.contains { $0.contains("from the submodule Shared: commit there first") })
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("Shared/ghost.png").path))
        // Left out on purpose, a submodule is not missed.
        var without = Options()
        without.exclude = ["Engine"]
        XCTAssertEqual(try scan(without).missingSubmodules, [])
    }

    func testWhatAManagerFetchedIsReadAndNotJudged() throws {
        try write("Package.swift", #"let package = Package(dependencies: [.package(path: "../Kit"), .package(path: "Local")])"#)
        try write("Podfile", "pod 'Ads'\npod 'Shared', :path => '../Shared' # ours\npod 'Inner', path: 'Inner'\n# pod 'Old', :path => '../Old'\n")
        try write("Podfile.lock", "PODS:")
        try write("Sources/a.m", #"UIImage *a = [UIImage imageNamed:@"ads_close"]; UIImage *b = [UIImage imageNamed:@"nowhere"];"#)
        // A pod, a checkout of a Swift package, a checkout of Carthage: each with a picture nothing names, and code that names one of ours.
        try write("Pods/Ads/Ads.m", #"UIImage *a = [UIImage imageNamed:@"ours_for_ads"]; UIImage *b = [UIImage imageNamed:@"gone"];"#)
        try write("Pods/Ads/ads_close.png", "1")
        try write("Pods/Ads/ads_close copy.png", "1")
        try write("Pods/Pods.xcodeproj/project.pbxproj", "not a project")
        try write(".build/checkouts/Charts/Sources/Charts/axis.png", "22")
        try write(".build/debug/built.png", "never seen")
        try write("Carthage/Checkouts/Lottie/spinner.json.png", "333")
        try write("Carthage/Build/iOS/left.png", "never seen")
        for file in ["Sources/ours_for_ads.png", "Sources/idle.png"] { try write(file, file) }
        try write("other/Podfile.lock", "PODS:")

        let analysis = try scan()
        let report = analysis.report(strategies: Strategy.allCases)
        XCTAssertEqual(report.findings.map(\.id), ["unused:Sources/idle.png", "missing:Sources/a.m:1:nowhere"])
        XCTAssertEqual(try status(analysis, "Sources/ours_for_ads.png"), .used)
        XCTAssertEqual(report.projects, [])
        XCTAssertEqual(report.dependencies, [
            Dependency(name: "Charts", manager: "Swift packages", path: ".build/checkouts/Charts", assets: 1, bytes: 2),
            Dependency(name: "Lottie", manager: "Carthage", path: "Carthage/Checkouts/Lottie", assets: 1, bytes: 3),
            Dependency(name: "Ads", manager: "CocoaPods", path: "Pods/Ads", assets: 2, bytes: 2),
        ])
        XCTAssertEqual(analysis.notes, [
            "other/Podfile.lock is there and other/Pods is not: the pods are not installed, so their assets and code were not seen (pod install)",
            "Package.swift names ../Kit, outside the scanned folder: its code was not read, and what only it refers to looks unused; scan a folder that holds both",
            "Podfile names ../Shared, outside the scanned folder: its code was not read, and what only it refers to looks unused; scan a folder that holds both",
        ])
        var request = DeleteRequest()
        request.strategies = [.unused, .stray]
        XCTAssertEqual(try analysis.delete(request).removed.map(\.id), ["unused:Sources/idle.png"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("Pods/Ads/ads_close copy.png").path))
        // Left out by the configuration, the pods are not walked at all.
        var without = Options()
        without.exclude = ["Pods"]
        XCTAssertEqual(try scan(without).report().dependencies?.map(\.name), ["Charts", "Lottie"])
    }

    func testCompiledCodeSpeaksForAnAsset() throws {
        // A library without its source names two files, a name through a format, and a method called like a picture.
        var bytes = Data([0xCF, 0xFA, 0xED, 0xFE, 0x0C, 0x00, 0x00, 0x01])
        for text in ["engine_default.png", "fonts/hud.fnt", "level_%02d.tmx", "close", "notAnAsset", "%@_%@.%@"] { bytes.append(Data(text.utf8) + [0]) }
        let library = folder.deletingLastPathComponent().appendingPathComponent(folder.lastPathComponent + "-built/Game.app")
        try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: library.deletingLastPathComponent()) }
        try bytes.write(to: library.appendingPathComponent("Game"))
        try Data("engine_gone.png".utf8).write(to: library.appendingPathComponent("notes.txt"))
        for file in ["engine_default.png", "engine_gone.png", "hud.fnt", "level_01.tmx", "close.png", "idle.png"] { try write(file, file) }

        XCTAssertEqual(ids(try scan(), .unused).count, 6)
        var options = Options()
        options.apps = [library.path]
        let analysis = try scan(options)
        XCTAssertEqual(ids(analysis, .unused), ["unused:engine_gone.png", "unused:idle.png"])
        XCTAssertEqual(try status(analysis, "engine_default.png"), .used)
        XCTAssertEqual(try status(analysis, "hud.fnt"), .used)
        XCTAssertEqual(try status(analysis, "level_01.tmx"), .likelyUsed)
        XCTAssertEqual(try status(analysis, "close.png"), .likelyUsed)
        let evidence = try XCTUnwrap(analysis.assets.first { $0.asset.path == "engine_default.png" }?.evidence.first)
        XCTAssertEqual([evidence.file, evidence.kind, evidence.strength], ["Game.app/Game", "binary", "strong"])
        XCTAssertEqual(analysis.notes, ["compiled code read as well: 1 file, 3 names of assets in it"])
        // What the findings take in the built app: the file, its other sizes, and nothing for what is not there.
        try Data(count: 10).write(to: library.appendingPathComponent("idle.png"))
        try Data(count: 30).write(to: library.appendingPathComponent("idle-hd.png"))
        try Data(count: 99).write(to: library.appendingPathComponent("idler.png"))
        let report = try scan(options).report(strategies: [.unused])
        XCTAssertEqual(report.findings.map(\.shippedBytes), [0, 40])
        XCTAssertEqual(report.summary.shippedBytes, 40)
        XCTAssertNil(try scan().report(strategies: [.unused]).summary.shippedBytes)
        options.apps = [folder.path + "/idle.png"]
        XCTAssertThrowsError(try scan(options))
    }

    func testWhatGitIgnoresIsWhatABuildMakes() throws {
        // A cache a build wrote lists every file by name, and holds a copy of each: neither is evidence, neither is an asset.
        try write(".gitignore", "# made by the build\nBuildCache\n*.generated.swift\n/out/\n!keep.generated.swift\ndocs/*.png\n")
        try write("BuildCache/checksums.plist", "<plist><string>idle.png</string><string>used.png</string></plist>")
        try write("BuildCache/idle.png", "copy")
        try write("Sources/Assets.generated.swift", #"let all = ["idle.png"]"#)
        try write("Sources/keep.generated.swift", #"let one = "kept.png""#)
        try write("Sources/a.swift", #"let a = UIImage(named: "used.png")"#)
        try write("out/idle.png", "copy")
        try write("Sources/out/deep.png", "not at the top, so not ignored")
        for file in ["idle.png", "used.png", "kept.png", "docs/shot.png", "docs/more/shot2.png"] { try write(file, file) }
        // A repository inside has rules of its own.
        try write("Inner/.git", "gitdir: x")
        try write("Inner/.gitignore", "tmp\n")
        try write("Inner/tmp/t.png", "t")
        try write("Inner/BuildCache/real.png", "the rule above does not reach in")

        let analysis = try scan()
        XCTAssertEqual(ids(analysis, .unused), ["unused:Inner/BuildCache/real.png", "unused:Sources/out/deep.png", "unused:docs/more/shot2.png", "unused:idle.png"])
        XCTAssertEqual(try status(analysis, "kept.png"), .used)
        XCTAssertEqual(analysis.notes, ["5 paths that git ignores were left out, as what a build makes: BuildCache, Inner/tmp, Sources/Assets.generated.swift, docs/shot.png, out (--include-ignored reads them)"])
        var options = Options()
        options.includeIgnored = true
        let all = try scan(options)
        XCTAssertEqual(try status(all, "idle.png"), .used)
        XCTAssertEqual(all.notes, [])
    }

    func testAUnityProjectIsLeftToUnity() throws {
        for file in ["Game/Assets/ball.png", "Game/Assets/ball.png.meta", "Game/Library/cache.png", "Game/ProjectSettings/ProjectVersion.txt", "Game/loose.png"] {
            try write(file, file)
        }
        let analysis = try scan()
        XCTAssertEqual(analysis.assets.map(\.asset.path), ["Game/Assets/ball.png", "Game/loose.png"])
        XCTAssertEqual(ids(analysis, .unused), ["unused:Game/loose.png"])
        XCTAssertEqual(analysis.notes.count, 1)
        XCTAssertTrue(analysis.notes[0].hasPrefix("Game is a Unity project"))
    }

    func testLinksAreNotFollowed() throws {
        let outside = FileManager.default.temporaryDirectory.appendingPathComponent("xcode-assets-outside-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: outside) }
        try Data("x".utf8).write(to: outside.appendingPathComponent("far.png"))
        try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("link"), withDestinationURL: outside)
        try write("near.png", "n")
        XCTAssertEqual(try scan().assets.map(\.asset.path), ["near.png"])
    }
}
