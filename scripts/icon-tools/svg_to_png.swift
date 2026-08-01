#!/usr/bin/env swift
import Cocoa

let args = CommandLine.arguments
guard args.count == 4 else {
    FileHandle.standardError.write("usage: svg_to_png <in.svg> <out.png> <#hexfill>\n".data(using: .utf8)!)
    exit(1)
}
let inPath = args[1], outPath = args[2], fillHex = args[3]

guard var svgText = try? String(contentsOfFile: inPath, encoding: .utf8) else {
    FileHandle.standardError.write("failed to read \(inPath)\n".data(using: .utf8)!)
    exit(1)
}
// simple-icons SVGs ship with no explicit fill (defaults to black) — force
// the brand color so the glyph is both on-brand and visible against the
// Touch Bar's black background.
svgText = svgText.replacingOccurrences(of: "<svg ", with: "<svg fill=\"\(fillHex)\" ")

let tmpSvg = NSTemporaryDirectory().appending("tmp_\(UUID().uuidString).svg")
try svgText.write(toFile: tmpSvg, atomically: true, encoding: .utf8)
defer { try? FileManager.default.removeItem(atPath: tmpSvg) }

guard let image = NSImage(contentsOfFile: tmpSvg) else {
    FileHandle.standardError.write("failed to render svg \(inPath)\n".data(using: .utf8)!)
    exit(1)
}

let outPixels = 44
// Small margin so the glyph doesn't touch the button edge, consistent with
// the app-icon trim (~8%) used for the other favapps icons.
let margin: CGFloat = 0.0
let drawSize = CGFloat(outPixels) * (1 - margin * 2)
let origin = (CGFloat(outPixels) - drawSize) / 2

let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: outPixels, pixelsHigh: outPixels,
                            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
NSGraphicsContext.current?.imageInterpolation = .high
image.draw(in: NSRect(x: origin, y: origin, width: drawSize, height: drawSize),
           from: .zero, operation: .sourceOver, fraction: 1.0)
NSGraphicsContext.restoreGraphicsState()

guard let pngData = rep.representation(using: .png, properties: [:]) else {
    FileHandle.standardError.write("png encode failed for \(inPath)\n".data(using: .utf8)!)
    exit(1)
}
try pngData.write(to: URL(fileURLWithPath: outPath))
print("rendered \(inPath) -> \(outPath) (\(outPixels)x\(outPixels))")
