#!/usr/bin/env swift
import Cocoa

let args = CommandLine.arguments
guard args.count == 3 else {
    FileHandle.standardError.write("usage: trim_icon <in.png> <out.png>\n".data(using: .utf8)!)
    exit(1)
}
let inPath = args[1], outPath = args[2]

guard let image = NSImage(contentsOfFile: inPath),
      let tiff = image.tiffRepresentation,
      let bitmap = NSBitmapImageRep(data: tiff) else {
    FileHandle.standardError.write("failed to load \(inPath)\n".data(using: .utf8)!)
    exit(1)
}

let w = bitmap.pixelsWide, h = bitmap.pixelsHigh
var minX = w, maxX = 0, minY = h, maxY = 0
let alphaThreshold: CGFloat = 0.05

for y in 0..<h {
    for x in 0..<w {
        guard let color = bitmap.colorAt(x: x, y: y) else { continue }
        if color.alphaComponent > alphaThreshold {
            if x < minX { minX = x }
            if x > maxX { maxX = x }
            if y < minY { minY = y }
            if y > maxY { maxY = y }
        }
    }
}

guard minX <= maxX, minY <= maxY else {
    FileHandle.standardError.write("no non-transparent pixels found in \(inPath)\n".data(using: .utf8)!)
    exit(1)
}

// Square crop centered on the content bbox, with a small margin so the
// glyph doesn't touch the button edge.
let contentW = maxX - minX + 1
let contentH = maxY - minY + 1
let side = Int(Double(max(contentW, contentH)) * 1.0)
let cx = (minX + maxX) / 2
let cy = (minY + maxY) / 2
var cropX = cx - side / 2
var cropY = cy - side / 2
cropX = max(0, min(cropX, w - side))
cropY = max(0, min(cropY, h - side))
let cropSide = min(side, min(w, h))

let cropRect = NSRect(x: cropX, y: cropY, width: cropSide, height: cropSide)
guard let sub = bitmap.cgImage?.cropping(to: cropRect) else {
    FileHandle.standardError.write("crop failed for \(inPath)\n".data(using: .utf8)!)
    exit(1)
}

let outSize = 44
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: outSize, pixelsHigh: outSize,
                            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
NSGraphicsContext.current?.imageInterpolation = .high
let ctx = NSGraphicsContext.current!.cgContext
ctx.clear(CGRect(x: 0, y: 0, width: outSize, height: outSize))
ctx.draw(sub, in: CGRect(x: 0, y: 0, width: outSize, height: outSize))
NSGraphicsContext.restoreGraphicsState()

guard let pngData = rep.representation(using: .png, properties: [:]) else {
    FileHandle.standardError.write("png encode failed for \(inPath)\n".data(using: .utf8)!)
    exit(1)
}
try pngData.write(to: URL(fileURLWithPath: outPath))
print("trimmed \(inPath): bbox=(\(minX),\(minY))-(\(maxX),\(maxY)) of \(w)x\(h) -> \(outSize)x\(outSize)")
