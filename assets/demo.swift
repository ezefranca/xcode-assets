// Draws assets/demo.gif: runs the real command on a copy of the example project and
// renders what it printed as a terminal session.
//
//   swift build -c release
//   swift assets/demo.swift "$(swift build -c release --show-bin-path)" Examples/Game assets/demo.gif
//
// The copy is in the temporary folder, so the delete in the picture is a real one and the example stays as it is.

import AppKit
import ImageIO
import UniformTypeIdentifiers

let arguments = CommandLine.arguments
guard arguments.count == 4 else {
    print("usage: swift assets/demo.swift <folder of the built command> <the example project> <output.gif>")
    exit(2)
}
let binFolder = URL(fileURLWithPath: arguments[1]).standardizedFileURL.path
let output = URL(fileURLWithPath: arguments[3])

// A copy to work on, so the examples in the repository stay as they are. It is left in the temporary folder.
let work = FileManager.default.temporaryDirectory.appendingPathComponent("xcode-assets-demo-\(UUID().uuidString)/Game")
try FileManager.default.createDirectory(at: work.deletingLastPathComponent(), withIntermediateDirectories: true)
try FileManager.default.copyItem(at: URL(fileURLWithPath: arguments[2]), to: work)
let workPath = work.resolvingSymlinksInPath().path

func shell(_ command: String) -> [String] {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/bin/sh")
    process.arguments = ["-c", command + " 2>&1"]
    process.currentDirectoryURL = work
    process.environment = ["PATH": "\(binFolder):/usr/bin:/bin"]
    let pipe = Pipe()
    process.standardOutput = pipe
    try! process.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    var text = String(decoding: data, as: UTF8.self)
    for path in [workPath, work.path] { text = text.replacingOccurrences(of: path, with: "~/Game") }
    var lines = text.components(separatedBy: "\n")
    if lines.last == "" { lines.removeLast() }
    return lines
}

let commands = [
    "xcode-assets scan",
    "xcode-assets why table_retro.png",
    "xcode-assets delete --strategy unused --strategy stray",
    "xcode-assets check --strategy unused,stray,unbundled; echo \"exit code $?\"",
]

// MARK: Drawing

let columns = 150, rows = 34
let font = NSFont(name: "Menlo", size: 12) ?? .monospacedSystemFont(ofSize: 12, weight: .regular)
let cell = NSSize(width: ("M" as NSString).size(withAttributes: [.font: font]).width, height: 18)
let padding: CGFloat = 16, titleBar: CGFloat = 30
let size = NSSize(width: (CGFloat(columns) * cell.width + padding * 2).rounded(.up),
                  height: CGFloat(rows) * cell.height + padding * 2 + titleBar)

func colour(_ hex: UInt32) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
}
let background = colour(0x0D1117), bar = colour(0x161B22), plain = colour(0xC9D1D9)
let bright = colour(0xFFFFFF), green = colour(0x3FB950), blue = colour(0x79C0FF)

struct Line {
    var prompt = false
    var text: String
    var heading = false
}

func frame(_ lines: [Line], cursor: Bool) -> CGImage {
    let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8,
                            bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
    background.setFill()
    NSRect(origin: .zero, size: size).fill()
    bar.setFill()
    NSRect(x: 0, y: size.height - titleBar, width: size.width, height: titleBar).fill()
    for (index, dot) in [0xFF5F57, 0xFEBC2E, 0x28C840].enumerated() {
        colour(UInt32(dot)).setFill()
        NSBezierPath(ovalIn: NSRect(x: 14 + CGFloat(index) * 20, y: size.height - titleBar / 2 - 6, width: 12, height: 12)).fill()
    }

    let shown = Array(lines.suffix(rows))
    for (row, line) in shown.enumerated() {
        let y = size.height - titleBar - padding - CGFloat(row + 1) * cell.height + 3
        var x = padding
        if line.prompt {
            ("$ " as NSString).draw(at: NSPoint(x: x, y: y), withAttributes: [.font: font, .foregroundColor: green])
            x += cell.width * 2
        }
        let text = String(line.text.prefix(columns - (line.prompt ? 2 : 0)))
        let ink = line.prompt ? bright : (line.heading ? blue : plain)
        (text as NSString).draw(at: NSPoint(x: x, y: y), withAttributes: [.font: font, .foregroundColor: ink])
        if cursor, row == shown.count - 1 {
            plain.setFill()
            NSRect(x: x + CGFloat(text.count) * cell.width, y: y - 2, width: cell.width, height: cell.height - 2).fill()
        }
    }
    return context.makeImage()!
}

// MARK: The session

var frames: [(image: CGImage, seconds: Double)] = []
var lines: [Line] = []

for command in commands {
    lines.append(Line(prompt: true, text: ""))
    frames.append((frame(lines, cursor: true), 0.5))
    var typed = ""
    for character in command {
        typed.append(character)
        guard typed.count % 3 == 0 || typed.count == command.count else { continue }
        lines[lines.count - 1].text = typed
        frames.append((frame(lines, cursor: true), 0.05))
    }
    frames[frames.count - 1].seconds = 0.5
    let printed = shell(command)
    for text in printed {
        let isHeading = text == text.uppercased() && text.contains("  ") && text.rangeOfCharacter(from: .letters) != nil
        lines.append(Line(text: text, heading: isHeading))
    }
    frames.append((frame(lines, cursor: false), 3))
}
lines.append(Line(prompt: true, text: ""))
frames.append((frame(lines, cursor: true), 4))

let destination = CGImageDestinationCreateWithURL(output as CFURL, UTType.gif.identifier as CFString, frames.count, nil)!
CGImageDestinationSetProperties(destination, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
for item in frames {
    CGImageDestinationAddImage(destination, item.image, [
        kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFUnclampedDelayTime: item.seconds, kCGImagePropertyGIFDelayTime: item.seconds]
    ] as CFDictionary)
}
guard CGImageDestinationFinalize(destination) else {
    print("could not write \(output.path)")
    exit(1)
}
print("\(output.path): \(frames.count) frames, \(Int(size.width))x\(Int(size.height))")
