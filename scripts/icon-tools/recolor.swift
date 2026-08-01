#!/usr/bin/env swift
import Cocoa
let args = CommandLine.arguments
guard args.count == 4 else {
    FileHandle.standardError.write("usage: recolor <in.png> <out.png> <outSizePx>\n".data(using: .utf8)!)
    exit(1)
}
let inPath = args[1], outPath = args[2]
let outSize = Int(args[3]) ?? 44

guard let img = NSImage(contentsOfFile: inPath), let tiff = img.tiffRepresentation,
      let srcBmp = NSBitmapImageRep(data: tiff) else { exit(1) }

// First recolor the source (at native resolution) to solid white, alpha
// preserved per-pixel — no CoreGraphics mask trickery, so no risk of
// colorspace blending tinting the result.
let srcW = srcBmp.pixelsWide, srcH = srcBmp.pixelsHigh
let whiteRep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: srcW, pixelsHigh: srcH,
                                 bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                 colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
for y in 0..<srcH {
    for x in 0..<srcW {
        let a = srcBmp.colorAt(x: x, y: y)?.alphaComponent ?? 0
        whiteRep.setColor(NSColor(deviceRed: 1, green: 1, blue: 1, alpha: a), atX: x, y: y)
    }
}

guard let whiteCg = whiteRep.cgImage else { exit(1) }
let outRep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: outSize, pixelsHigh: outSize,
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
// Match the ~8% margin the app-icon trim (trim_icon.swift) leaves around
// its content — this source fills its whole canvas edge-to-edge with no
// inset, which is why it read as visually bigger than the other icons.
let margin: CGFloat = 0.0
let drawSize = CGFloat(outSize) * (1 - margin * 2)
let origin = (CGFloat(outSize) - drawSize) / 2

NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: outRep)
NSGraphicsContext.current?.imageInterpolation = .high
let ctx = NSGraphicsContext.current!.cgContext
ctx.clear(CGRect(x: 0, y: 0, width: outSize, height: outSize))
ctx.draw(whiteCg, in: CGRect(x: origin, y: origin, width: drawSize, height: drawSize))
NSGraphicsContext.restoreGraphicsState()

let pngData = outRep.representation(using: .png, properties: [:])!
try pngData.write(to: URL(fileURLWithPath: outPath))
print("recolored \(inPath) (\(srcW)x\(srcH)) -> \(outPath) (\(outSize)x\(outSize), white)")
