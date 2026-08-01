#!/usr/bin/env swift
import Cocoa

let args = CommandLine.arguments
guard args.count == 4 else {
    FileHandle.standardError.write("usage: badge_icon <in.png> <out.png> <badgeText>\n".data(using: .utf8)!)
    exit(1)
}
let inPath = args[1], outPath = args[2], badgeText = args[3]

guard let base = NSImage(contentsOfFile: inPath) else { exit(1) }
let size = 44
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
                            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
NSGraphicsContext.current?.imageInterpolation = .high
let ctx = NSGraphicsContext.current!.cgContext
ctx.clear(CGRect(x: 0, y: 0, width: size, height: size))
base.draw(in: CGRect(x: 0, y: 0, width: size, height: size))

// Small filled badge circle, bottom-right, with the profile number.
let badgeD: CGFloat = 18
let badgeRect = CGRect(x: CGFloat(size) - badgeD - 1, y: 1, width: badgeD, height: badgeD)
ctx.setFillColor(NSColor.white.cgColor)
ctx.fillEllipse(in: badgeRect)
ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.6).cgColor)
ctx.setLineWidth(1.2)
ctx.strokeEllipse(in: badgeRect)

let paragraph = NSMutableParagraphStyle()
paragraph.alignment = .center
let attrs: [NSAttributedString.Key: Any] = [
    .font: NSFont.boldSystemFont(ofSize: 12),
    .foregroundColor: NSColor.black,
    .paragraphStyle: paragraph,
]
let attrStr = NSAttributedString(string: badgeText, attributes: attrs)
let textSize = attrStr.size()
let textRect = CGRect(x: badgeRect.midX - textSize.width / 2,
                       y: badgeRect.midY - textSize.height / 2 + 1,
                       width: textSize.width, height: textSize.height)
NSGraphicsContext.current?.saveGraphicsState()
attrStr.draw(in: textRect)
NSGraphicsContext.current?.restoreGraphicsState()

NSGraphicsContext.restoreGraphicsState()

guard let pngData = rep.representation(using: .png, properties: [:]) else { exit(1) }
try pngData.write(to: URL(fileURLWithPath: outPath))
print("badged \(inPath) -> \(outPath)")
