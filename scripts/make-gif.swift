// Assemble PNG frames into a looping GIF with ImageIO (no ffmpeg or gifski needed).
// Usage: swift scripts/make-gif.swift out.gif width delaySeconds frame1.png frame2.png …
// Frames are scaled to `width` (aspect kept) before encoding.
import AppKit
import ImageIO
import UniformTypeIdentifiers

let args = CommandLine.arguments
guard args.count > 4 else { fatalError("usage: make-gif.swift out.gif width delay frames…") }
let out = URL(fileURLWithPath: args[1]), width = Int(args[2])!, delay = Double(args[3])!
let frames = Array(args.dropFirst(4))
guard let dest = CGImageDestinationCreateWithURL(out as CFURL, UTType.gif.identifier as CFString, frames.count, nil) else {
    fatalError("cannot create \(out.path)")
}
CGImageDestinationSetProperties(dest, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
let frameProps = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: delay,
                                                  kCGImagePropertyGIFUnclampedDelayTime: delay]] as CFDictionary
for path in frames {
    guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
          let full = CGImageSourceCreateImageAtIndex(src, 0, nil) else { fatalError("cannot read \(path)") }
    let height = full.height * width / full.width
    let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    ctx.interpolationQuality = .high
    ctx.draw(full, in: CGRect(x: 0, y: 0, width: width, height: height))
    CGImageDestinationAddImage(dest, ctx.makeImage()!, frameProps)
}
guard CGImageDestinationFinalize(dest) else { fatalError("could not write GIF") }
let bytes = (try? FileManager.default.attributesOfItem(atPath: out.path)[.size] as? Int) ?? 0
print("wrote \(out.lastPathComponent): \(frames.count) frames, \(bytes / 1024) KB")
