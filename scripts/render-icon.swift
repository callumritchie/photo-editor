// Render an SVG to a transparent 1024 px PNG with AppKit (Quick Look thumbnails flatten onto white).
// Usage: swift scripts/render-icon.swift in.svg out.png
import AppKit
let src = URL(fileURLWithPath: CommandLine.arguments[1]), out = URL(fileURLWithPath: CommandLine.arguments[2])
guard let img = NSImage(contentsOf: src) else { fatalError("cannot load svg") }
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1024, pixelsHigh: 1024, bitsPerSample: 8, samplesPerPixel: 4,
                           hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
NSColor.clear.set(); NSRect(x: 0, y: 0, width: 1024, height: 1024).fill(using: .copy)
img.draw(in: NSRect(x: 0, y: 0, width: 1024, height: 1024))
NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: out)
print("corner alpha", rep.colorAt(x: 2, y: 2)!.alphaComponent, "centre alpha", rep.colorAt(x: 512, y: 512)!.alphaComponent)
