// Render an SVG to a transparent PNG with AppKit (Quick Look thumbnails flatten onto white, and on GitHub
// an SVG's live text falls back to the viewer's fonts; rendering here bakes in SF Pro).
// Usage: swift scripts/render-icon.swift in.svg out.png [width height]   (default 1024 1024)
import AppKit
let args = CommandLine.arguments
let src = URL(fileURLWithPath: args[1]), out = URL(fileURLWithPath: args[2])
let w = args.count > 4 ? Int(args[3])! : 1024, h = args.count > 4 ? Int(args[4])! : 1024
guard let img = NSImage(contentsOf: src) else { fatalError("cannot load svg") }
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4,
                           hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
NSColor.clear.set(); NSRect(x: 0, y: 0, width: w, height: h).fill(using: .copy)
img.draw(in: NSRect(x: 0, y: 0, width: w, height: h))
NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: out)
print("corner alpha", rep.colorAt(x: 1, y: 1)!.alphaComponent, "size", w, "x", h)
