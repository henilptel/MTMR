#!/usr/bin/env swift
import Cocoa

let args = CommandLine.arguments
guard args.count == 3 else {
    FileHandle.standardError.write("usage: remove_bg <in.png> <out.png>\n".data(using: .utf8)!)
    exit(1)
}
let inPath = args[1], outPath = args[2]

guard let image = NSImage(contentsOfFile: inPath), let tiff = image.tiffRepresentation,
      let bitmap = NSBitmapImageRep(data: tiff) else { exit(1) }
let w = bitmap.pixelsWide, h = bitmap.pixelsHigh

guard let data = bitmap.bitmapData else { exit(1) }
let spp = bitmap.samplesPerPixel
let bpr = bitmap.bytesPerRow

func pixel(_ x: Int, _ y: Int) -> (r: UInt8, g: UInt8, b: UInt8, a: UInt8) {
    let o = y * bpr + x * spp
    return (data[o], data[o+1], data[o+2], spp >= 4 ? data[o+3] : 255)
}
func isWhiteish(_ p: (r: UInt8, g: UInt8, b: UInt8, a: UInt8)) -> Bool {
    return p.a > 200 && p.r > 235 && p.g > 235 && p.b > 235
}

// Find the squircle's content bbox first (non-transparent pixels).
var minX = w, maxX = 0, minY = h, maxY = 0
for y in 0..<h {
    for x in 0..<w {
        if pixel(x, y).a > 10 {
            if x < minX { minX = x }; if x > maxX { maxX = x }
            if y < minY { minY = y }; if y > maxY { maxY = y }
        }
    }
}

// Flood-fill from just inside each corner of that bbox (the background
// card's corners — the lion glyph never reaches into rounded corners) to
// mark only the *contiguous* white background region, leaving isolated
// white highlight details inside the lion mark untouched.
var visited = [Bool](repeating: false, count: w * h)
var stack: [(Int, Int)] = []
// Edge midpoints, not corners — the background card has rounded corners,
// so a corner-adjacent seed can land in the transparent cutout instead of
// on the actual white fill. Midpoints of each edge are always solid.
let inset = 10
let midX = (minX + maxX) / 2, midY = (minY + maxY) / 2
let seeds = [
    (midX, minY + inset), (midX, maxY - inset),
    (minX + inset, midY), (maxX - inset, midY),
]
for s in seeds where pixel(s.0, s.1).a > 10 {
    stack.append(s)
}

while let (x, y) = stack.popLast() {
    guard x >= minX, x <= maxX, y >= minY, y <= maxY else { continue }
    let idx = y * w + x
    if visited[idx] { continue }
    let p = pixel(x, y)
    guard isWhiteish(p) else { continue }
    visited[idx] = true
    stack.append((x+1, y)); stack.append((x-1, y))
    stack.append((x, y+1)); stack.append((x, y-1))
}

let outRep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h,
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
for y in 0..<h {
    for x in 0..<w {
        let p = pixel(x, y)
        let idx = y * w + x
        let alpha: CGFloat = visited[idx] ? 0 : CGFloat(p.a) / 255.0
        outRep.setColor(NSColor(deviceRed: CGFloat(p.r)/255.0, green: CGFloat(p.g)/255.0,
                                 blue: CGFloat(p.b)/255.0, alpha: alpha), atX: x, y: y)
    }
}

guard let pngData = outRep.representation(using: .png, properties: [:]) else { exit(1) }
try pngData.write(to: URL(fileURLWithPath: outPath))
print("removed background: \(inPath) -> \(outPath), bg pixels cleared: \(visited.filter{$0}.count)")
