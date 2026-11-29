// On-photo tools: core sampling wrappers and the analysis of the image on screen (readout, clipping).

import AppKit
import CPeFFI
import Foundation

/// What the core reports about one point of the picture (`pe_image_sample_json`).
struct PixelSample: Decodable, Equatable {
    /// OKLab after the tone stage, before the colour stage (what the mixer's hue bands see).
    let oklab: [Double]
    /// Lightness, chroma, hue in degrees.
    let oklch: [Double]
    /// The two mixer bands around the hue and the weight of the second: [a, b, t].
    let bands: [Double]
    /// The value the point curve sees (0...255).
    let curveInput: Double
    let displaySrgb: [Double]

    var bandA: Int { Int(bands[0]) }
    var bandB: Int { Int(bands[1]) }
    var bandT: Double { bands[2] }
    /// Below this chroma a pixel has no meaningful hue, so the mixer has nothing to target.
    var isNeutral: Bool { oklch[1] < 0.02 }
}

extension PreviewImage {
    /// Sample at frame fractions (oriented, uncropped). Runs the scene stage: call it off the main actor.
    func sample(_ settings: DevelopSettings, frame p: CGPoint) -> PixelSample? {
        guard let s = pe_image_sample_json(handlePointer, settings.json, Float(p.x), Float(p.y)) else { return nil }
        defer { pe_string_free(s) }
        return try? JSONDecoder().decode(PixelSample.self, from: Data(bytes: s, count: strlen(s)))
    }

    /// Temperature and tint that make the area at frame fractions neutral; nil when clipped or too dark.
    /// Cheap (reads the prepared preview only), so it is fine on the main actor.
    func neutralWhiteBalance(_ settings: DevelopSettings, frame p: CGPoint) -> (temperature: Double, tint: Double)? {
        var t: Float = 0, k: Float = 0
        guard pe_image_neutral_wb(handlePointer, settings.json, Float(p.x), Float(p.y), &t, &k) else { return nil }
        return (Double(t), Double(k))
    }
}

/// The image on screen as 8-bit sRGB, for the pixel readout, plus its clipping overlay.
struct DisplayAnalysis: @unchecked Sendable {
    let width: Int
    let height: Int
    /// RGBA, row-major, top row first.
    let srgb: [UInt8]
    /// Highlights (any channel at 254+) in clip-high and shadows (all channels at 1 or below) in
    /// clip-shadow, at the analysis size. Nil when nothing clips.
    let clipping: CGImage?

    /// Pixel values (0...1 sRGB) at fractions of the image.
    func rgb(at f: CGPoint) -> [Double] {
        let x = min(width - 1, max(0, Int(f.x * Double(width))))
        let y = min(height - 1, max(0, Int(f.y * Double(height))))
        let i = (y * width + x) * 4
        return [Double(srgb[i]) / 255, Double(srgb[i + 1]) / 255, Double(srgb[i + 2]) / 255]
    }

    nonisolated static func compute(_ cg: CGImage) -> DisplayAnalysis? {
        // At most 1024 px on the long edge: plenty for a readout and an overlay, a quarter of the work.
        guard cg.width > 0, cg.height > 0 else { return nil }
        let scale = min(1, 1024 / Double(max(cg.width, cg.height)))
        let (w, h) = (max(1, Int(Double(cg.width) * scale)), max(1, Int(Double(cg.height) * scale)))
        var px = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.interpolationQuality = .low
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        // clip-high #FF3B6B and clip-shadow #3D7BFF, premultiplied at 92%.
        let hi: [UInt8] = [235, 54, 99, 235], lo: [UInt8] = [56, 113, 235, 235]
        var overlay = [UInt8](repeating: 0, count: w * h * 4)
        var any = false
        for i in stride(from: 0, to: w * h * 4, by: 4) {
            let (r, g, b) = (px[i], px[i + 1], px[i + 2])
            if r >= 254 || g >= 254 || b >= 254 {
                overlay.replaceSubrange(i..<i + 4, with: hi); any = true
            } else if r <= 1 && g <= 1 && b <= 1 {
                overlay.replaceSubrange(i..<i + 4, with: lo); any = true
            }
        }
        var clip: CGImage?
        if any {
            clip = overlay.withUnsafeMutableBytes { buf in
                CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                          space: CGColorSpace(name: CGColorSpace.sRGB)!,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage()
            }
        }
        return DisplayAnalysis(width: w, height: h, srgb: px, clipping: clip)
    }
}

/// The readout under the pointer: sRGB values of the pixel on screen and its OKLCh.
struct PixelReadout: Equatable {
    let rgb: [Double]
    let lch: [Double]

    init(rgb: [Double]) {
        self.rgb = rgb
        lch = OKLab.lch(srgb: rgb)
    }

    /// Percent, one decimal, except a full channel reads "100". No "%" sign: the row must fit the
    /// inspector on one line at a fixed size (the unit is in the tooltip and the spoken label).
    var rgbText: String {
        func pct(_ v: Double) -> String { v >= 0.9995 ? "100" : String(format: "%.1f", v * 100) }
        return "R \(pct(rgb[0])) G \(pct(rgb[1])) B \(pct(rgb[2]))"
    }
    /// Greys have no meaningful hue, so it reads "—" rather than an arbitrary angle.
    var lchText: String {
        let h = lch[1] < 0.005 ? "\u{2014}" : "\(Int(lch[2].rounded()) % 360)°"
        return "L \(Int((lch[0] * 100).rounded())) C \(String(format: "%.2f", lch[1])) h \(h)"
    }
}

/// OKLab (Björn Ottosson, 2020) from encoded sRGB, for the readout only; edits use the core's values.
enum OKLab {
    static func lch(srgb c: [Double]) -> [Double] {
        let lin = c.map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
        let l = cbrt(0.4122214708 * lin[0] + 0.5363325363 * lin[1] + 0.0514459929 * lin[2])
        let m = cbrt(0.2119034982 * lin[0] + 0.6806995451 * lin[1] + 0.1073969566 * lin[2])
        let s = cbrt(0.0883024619 * lin[0] + 0.2817188376 * lin[1] + 0.6299787005 * lin[2])
        let L = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s
        let a = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s
        let b = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
        var h = atan2(b, a) * 180 / .pi
        if h < 0 { h += 360 }
        return [L, (a * a + b * b).squareRoot(), h]
    }
}

/// The point curve as the core evaluates it (monotone cubic, Fritsch-Carlson), for drawing only.
struct ToneCurveShape {
    let points: [CGPoint]  // 0...255, sorted

    init(_ raw: [[Double]]) {
        var p = Self.clean(raw).map { CGPoint(x: $0[0], y: $0[1]) }
        if p.count < 2 { p = [CGPoint(x: 0, y: 0), CGPoint(x: 255, y: 255)] }
        points = p
    }

    /// Sorted by input, keeping the first of any points with the same input, as the core does
    /// (an imported preset can carry duplicates, which would divide by zero).
    static func clean(_ raw: [[Double]]) -> [[Double]] {
        var out: [[Double]] = []
        for p in raw.filter({ $0.count == 2 }).sorted(by: { $0[0] < $1[0] }) {
            if let last = out.last, abs(last[0] - p[0]) < 1e-6 { continue }
            out.append(p)
        }
        return out
    }

    func callAsFunction(_ x: Double) -> Double {
        let n = points.count
        let xs = points.map(\.x), ys = points.map(\.y)
        if x <= xs[0] { return ys[0] }
        if x >= xs[n - 1] { return ys[n - 1] }
        var d = [Double](repeating: 0, count: n - 1)
        for i in 0..<(n - 1) { d[i] = (ys[i + 1] - ys[i]) / max(xs[i + 1] - xs[i], 1e-6) }
        var m = [Double](repeating: 0, count: n)
        m[0] = d[0]; m[n - 1] = d[n - 2]
        if n > 2 { for i in 1..<(n - 1) { m[i] = d[i - 1] * d[i] <= 0 ? 0 : (d[i - 1] + d[i]) / 2 } }
        for i in 0..<(n - 1) {
            if d[i] == 0 { m[i] = 0; m[i + 1] = 0; continue }
            let a = m[i] / d[i], b = m[i + 1] / d[i], s = a * a + b * b
            if s > 9 { let t = 3 / s.squareRoot(); m[i] = t * a * d[i]; m[i + 1] = t * b * d[i] }
        }
        var i = 0
        while x > xs[i + 1] { i += 1 }
        let h = xs[i + 1] - xs[i], t = (x - xs[i]) / h, t2 = t * t, t3 = t2 * t
        return (2 * t3 - 3 * t2 + 1) * ys[i] + (t3 - 2 * t2 + t) * h * m[i] + (-2 * t3 + 3 * t2) * ys[i + 1] + (t3 - t2) * h * m[i + 1]
    }
}

extension DevelopSettings {
    /// The point curve as (input, output) pairs on 0...255; empty means identity.
    var toneCurve: [[Double]] {
        get { curve("toneCurve") }
        set { setCurve("toneCurve", newValue) }
    }

    /// A point curve by settings key (`toneCurve`, `toneCurveRed`, `toneCurveGreen`, `toneCurveBlue`).
    func curve(_ key: String) -> [[Double]] {
        guard case .array(let a)? = value[[Substring(key)][...]] else { return [] }
        return a.compactMap { p -> [Double]? in
            guard case .array(let xy) = p, xy.count == 2, let x = xy[0].double, let y = xy[1].double else { return nil }
            return [x, y]
        }
    }

    mutating func setCurve(_ key: String, _ points: [[Double]]) {
        value[[Substring(key)][...]] = .array(points.map { .array([.number($0[0]), .number($0[1])]) })
    }
}
