// AI masks (M11 stage 6): Distance Range (Depth Anything V2 Small), Object masks (SAM 2.1 Small, click to
// add, ⌥-click to remove) and people parts (Face, Eyes, Lips from Apple Vision face landmarks). Every one
// produces an ordinary raster mask component, so the rest of the mask engine is unchanged.
//
// Models are downloaded on demand from Apple's Core ML conversions on Hugging Face (Apache-2.0), pinned
// to a commit, compiled once and kept in ~/Library/Application Support/Fixtone/Models. They run on the CPU
// and GPU: on the Neural Engine this SAM conversion took minutes to prepare and returned unusable scores
// (measured 2026-11-30), while CPU+GPU encodes in about 5 s and decodes a click in about 0.4 s.

import AppKit
import CoreML
import Foundation
import Vision

// MARK: - Model store

struct ModelInfo: Identifiable, Sendable {
    let id: String
    let name: String
    let purpose: String
    let licence: String
    let size: String
    let repo: String
    let commit: String
    let packages: [String]
}

@MainActor
final class ModelStore: ObservableObject {
    static let shared = ModelStore()

    enum State: Equatable { case notDownloaded, downloading(Double), ready, failed(String) }

    nonisolated static let depth = ModelInfo(id: "depth", name: "Depth", purpose: "Distance-range masks",
                                 licence: "Depth Anything V2 Small, Apache-2.0", size: "50 MB",
                                 repo: "apple/coreml-depth-anything-v2-small",
                                 commit: "cfef6f6f2a70783dedc0bfae40cecbc2052285d3",
                                 packages: ["DepthAnythingV2SmallF16"])
    nonisolated static let sam = ModelInfo(id: "sam", name: "Click-to-mask", purpose: "Select any object with a click",
                               licence: "SAM 2.1 Small, Apache-2.0", size: "94 MB",
                               repo: "apple/coreml-sam2.1-small",
                               commit: "883f5787eb0be35ce6965907a8bc1f5320a5a02e",
                               packages: ["SAM2_1SmallImageEncoderFLOAT16", "SAM2_1SmallPromptEncoderFLOAT16",
                                          "SAM2_1SmallMaskDecoderFLOAT16"])
    nonisolated static let all = [sam, depth]

    @Published private(set) var states: [String: State] = [:]

    nonisolated static var root: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("\(BrandMigration.newName)/Models", isDirectory: true)
    }

    nonisolated static func compiled(_ info: ModelInfo, _ package: String) -> URL {
        root.appendingPathComponent(info.id).appendingPathComponent("\(package).mlmodelc")
    }

    nonisolated static func isReady(_ info: ModelInfo) -> Bool {
        info.packages.allSatisfy { FileManager.default.fileExists(atPath: compiled(info, $0).path) }
    }

    init() {
        for m in Self.all { states[m.id] = Self.isReady(m) ? .ready : .notDownloaded }
    }

    func state(_ info: ModelInfo) -> State { states[info.id] ?? .notDownloaded }

    /// Download (pinned to the commit), compile, and keep the compiled model. Safe to call again.
    func download(_ info: ModelInfo) async {
        if case .downloading = state(info) { return }
        states[info.id] = .downloading(0)
        do {
            let files = ["Manifest.json", "Data/com.apple.CoreML/model.mlmodel", "Data/com.apple.CoreML/weights/weight.bin"]
            let work = Self.root.appendingPathComponent(info.id).appendingPathComponent("download", isDirectory: true)
            try? FileManager.default.removeItem(at: work)
            let jobs = info.packages.flatMap { p in files.map { (p, $0) } }
            for (n, (package, file)) in jobs.enumerated() {
                let rel = "\(package).mlpackage/\(file)"
                guard let url = URL(string: "https://huggingface.co/\(info.repo)/resolve/\(info.commit)/\(rel)") else { continue }
                let (tmp, response) = try await URLSession.shared.download(from: url)
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw CoreError.message("download failed (\(rel))") }
                let dest = work.appendingPathComponent(rel)
                try FileManager.default.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? FileManager.default.removeItem(at: dest)
                try FileManager.default.moveItem(at: tmp, to: dest)
                states[info.id] = .downloading(Double(n + 1) / Double(jobs.count + 1))
            }
            for package in info.packages {
                let src = work.appendingPathComponent("\(package).mlpackage")
                let out = Self.compiled(info, package)
                let built = try await Task.detached { try MLModel.compileModel(at: src) }.value
                try? FileManager.default.removeItem(at: out)
                try FileManager.default.moveItem(at: built, to: out)
            }
            try? FileManager.default.removeItem(at: work)
            states[info.id] = .ready
        } catch {
            states[info.id] = .failed(error.localizedDescription)
        }
    }

    func remove(_ info: ModelInfo) {
        try? FileManager.default.removeItem(at: Self.root.appendingPathComponent(info.id))
        states[info.id] = .notDownloaded
    }

    nonisolated static func load(_ info: ModelInfo, _ package: String) throws -> MLModel {
        let cfg = MLModelConfiguration()
        cfg.computeUnits = .cpuAndGPU
        return try MLModel(contentsOf: compiled(info, package), configuration: cfg)
    }
}

// MARK: - Inference helpers

private func pixelBuffer(_ cg: CGImage, _ w: Int, _ h: Int) -> CVPixelBuffer? {
    var pb: CVPixelBuffer?
    CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_32BGRA, [kCVPixelBufferCGImageCompatibilityKey: true] as CFDictionary, &pb)
    guard let pb else { return nil }
    CVPixelBufferLockBaseAddress(pb, [])
    defer { CVPixelBufferUnlockBaseAddress(pb, []) }
    guard let ctx = CGContext(data: CVPixelBufferGetBaseAddress(pb), width: w, height: h, bitsPerComponent: 8,
                              bytesPerRow: CVPixelBufferGetBytesPerRow(pb), space: CGColorSpaceCreateDeviceRGB(),
                              bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
    else { return nil }
    ctx.interpolationQuality = .high
    ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
    return pb
}

/// Relative depth of a photo, 0 (far) to 1 (near), at the model's 518 x 392 (stretched over the frame).
struct DepthMap {
    let width: Int
    let height: Int
    let values: [Float]

    static func estimate(_ cg: CGImage) throws -> DepthMap {
        let model = try ModelStore.load(ModelStore.depth, "DepthAnythingV2SmallF16")
        guard let input = pixelBuffer(cg, 518, 392) else { throw CoreError.message("couldn't prepare the photo") }
        let out = try model.prediction(from: MLDictionaryFeatureProvider(dictionary: ["image": MLFeatureValue(pixelBuffer: input)]))
        guard let depth = out.featureValue(for: "depth")?.imageBufferValue else { throw CoreError.message("no depth") }
        CVPixelBufferLockBaseAddress(depth, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(depth, .readOnly) }
        let (w, h) = (CVPixelBufferGetWidth(depth), CVPixelBufferGetHeight(depth))
        let row = CVPixelBufferGetBytesPerRow(depth)
        guard let base = CVPixelBufferGetBaseAddress(depth) else { throw CoreError.message("no depth") }
        var v = [Float](repeating: 0, count: w * h)
        for y in 0..<h {
            let p = base.advanced(by: y * row).assumingMemoryBound(to: Float16.self)
            for x in 0..<w { v[y * w + x] = Float(p[x]) }
        }
        let lo = v.min() ?? 0, hi = v.max() ?? 1
        let span = max(hi - lo, 1e-6)
        return DepthMap(width: w, height: h, values: v.map { ($0 - lo) / span })
    }

    /// A soft band: full between near and far (0 = farthest, 1 = nearest), fading over `soft`.
    func band(near: Double, far: Double, soft: Double = 0.06) -> GreyRaster {
        let (a, b) = (Float(min(near, far)), Float(max(near, far)))
        let s = Float(max(soft, 0.001))
        func ramp(_ x: Float) -> Float { let t = min(max(x, 0), 1); return t * t * (3 - 2 * t) }
        let bytes = values.map { d -> UInt8 in
            let inside = ramp((d - (a - s)) / s) * ramp(((b + s) - d) / s)
            return UInt8(max(0, min(255, inside * 255 + 0.5)))
        }
        return GreyRaster(width: width, height: height, bytes: bytes)
    }
}

/// Object masks: the image is encoded once; each set of points is decoded into a mask.
final class ObjectSelector: @unchecked Sendable {
    private let promptEncoder: MLModel
    private let decoder: MLModel
    private let embedding: MLFeatureProvider

    init(_ cg: CGImage) throws {
        let encoder = try ModelStore.load(ModelStore.sam, "SAM2_1SmallImageEncoderFLOAT16")
        promptEncoder = try ModelStore.load(ModelStore.sam, "SAM2_1SmallPromptEncoderFLOAT16")
        decoder = try ModelStore.load(ModelStore.sam, "SAM2_1SmallMaskDecoderFLOAT16")
        guard let input = pixelBuffer(cg, 1024, 1024) else { throw CoreError.message("couldn't prepare the photo") }
        embedding = try encoder.prediction(from: MLDictionaryFeatureProvider(dictionary: ["image": MLFeatureValue(pixelBuffer: input)]))
    }

    /// Points in fractions of the frame; `include` false for ⌥-click (exclude).
    func mask(_ points: [(point: CGPoint, include: Bool)]) throws -> GreyRaster? {
        guard !points.isEmpty,
              let (scores, masks) = try decode(points.map { (point: $0.point, label: $0.include ? 1 : 0) }) else { return nil }
        var best = 0
        for k in 0..<3 where scores[k].floatValue > scores[best].floatValue { best = k }
        return raster(masks, best)
    }

    /// SAM's three nested masks for a prompt, largest first (whole, part, detail). Labels: 1 include,
    /// 0 exclude, 2 and 3 a box's top-left and bottom-right corners. Points in fractions of the frame.
    func masks(_ prompts: [(point: CGPoint, label: Int32)]) throws -> [GreyRaster] {
        guard !prompts.isEmpty, let (_, masks) = try decode(prompts) else { return [] }
        let all = (0..<3).map { raster(masks, $0) }
        let area = { (r: GreyRaster) in r.bytes.reduce(0) { $0 + ($1 >= 128 ? 1 : 0) } }
        return all.map { ($0, area($0)) }.filter { $0.1 > 0 }.sorted { $0.1 > $1.1 }.map(\.0)
    }

    private func decode(_ prompts: [(point: CGPoint, label: Int32)]) throws -> (MLMultiArray, MLMultiArray)? {
        let n = NSNumber(value: prompts.count)
        // Float32 points (in 1024-pixel space) and Int32 labels, as Apple's reference app passes them.
        let pts = try MLMultiArray(shape: [1, n, 2], dataType: .float32)
        let labels = try MLMultiArray(shape: [1, n], dataType: .int32)
        for (i, p) in prompts.enumerated() {
            pts[[0, NSNumber(value: i), 0]] = NSNumber(value: Float(p.point.x * 1024))
            pts[[0, NSNumber(value: i), 1]] = NSNumber(value: Float(p.point.y * 1024))
            labels[[0, NSNumber(value: i)]] = NSNumber(value: p.label)
        }
        let prompt = try promptEncoder.prediction(from: MLDictionaryFeatureProvider(dictionary: ["points": pts, "labels": labels]))
        let out = try decoder.prediction(from: MLDictionaryFeatureProvider(dictionary: [
            "image_embedding": embedding.featureValue(for: "image_embedding")!,
            "feats_s0": embedding.featureValue(for: "feats_s0")!,
            "feats_s1": embedding.featureValue(for: "feats_s1")!,
            "sparse_embedding": prompt.featureValue(for: "sparse_embeddings")!,
            "dense_embedding": prompt.featureValue(for: "dense_embeddings")!]))
        guard let scores = out.featureValue(for: "scores")?.multiArrayValue,
              let masks = out.featureValue(for: "low_res_masks")?.multiArrayValue else { return nil }
        return (scores, masks)
    }

    private func raster(_ masks: MLMultiArray, _ k: Int) -> GreyRaster {
        let side = 256
        var bytes = [UInt8](repeating: 0, count: side * side)
        for y in 0..<side {
            for x in 0..<side {
                let logit = masks[[0, NSNumber(value: k), NSNumber(value: y), NSNumber(value: x)]].floatValue
                // A soft edge around logit 0 (the usual cut), so the upscaled mask isn't stair-stepped.
                bytes[y * side + x] = UInt8(max(0, min(255, (0.5 + logit * 0.25) * 255)))
            }
        }
        return GreyRaster(width: side, height: side, bytes: bytes)
    }
}

private func boxBlur(_ src: [UInt8], _ w: Int, _ h: Int) -> [UInt8] {
    var out = src
    for y in 0..<h {
        for x in 0..<w {
            var sum = 0, n = 0
            for dy in -1...1 { for dx in -1...1 {
                let (xx, yy) = (x + dx, y + dy)
                if xx >= 0, xx < w, yy >= 0, yy < h { sum += Int(src[yy * w + xx]); n += 1 }
            } }
            out[y * w + x] = UInt8(sum / n)
        }
    }
    return out
}

/// Face, Eyes or Lips of everyone in the photo, from Vision face landmarks, as a raster.
enum PeopleParts {
    enum Part: String { case face = "Face", eyes = "Eyes", lips = "Lips" }

    static func mask(_ cg: CGImage, _ part: Part) -> GreyRaster? {
        let request = VNDetectFaceLandmarksRequest()
        try? VNImageRequestHandler(cgImage: cg).perform([request])
        guard let faces = request.results, !faces.isEmpty else { return nil }
        let scale = min(1.0, 512.0 / Double(max(cg.width, cg.height)))
        let (w, h) = (max(1, Int(Double(cg.width) * scale)), max(1, Int(Double(cg.height) * scale)))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        ctx.setFillColor(gray: 1, alpha: 1)
        for f in faces {
            guard let lm = f.landmarks else { continue }
            let regions: [VNFaceLandmarkRegion2D?]
            switch part {
            case .face: regions = []  // drawn from the box below
            case .eyes: regions = [lm.leftEye, lm.rightEye]
            case .lips: regions = [lm.outerLips]
            }
            if part == .face {
                // The face box, rounded, is a steadier region than the open jaw contour.
                let b = f.boundingBox
                ctx.addEllipse(in: CGRect(x: b.minX * Double(w), y: b.minY * Double(h), width: b.width * Double(w), height: b.height * 1.1 * Double(h)))
                ctx.fillPath()
                continue
            }
            // Vision traces only the visible opening (a smiling eye is a sliver), so grow the region
            // in proportion to the face: an edit to "the eyes" should take in the eye, not a line.
            let grow = max(2, f.boundingBox.width * Double(w) * (part == .eyes ? 0.07 : 0.03))
            ctx.setStrokeColor(gray: 1, alpha: 1)
            ctx.setLineWidth(grow)
            ctx.setLineJoin(.round)
            for r in regions.compactMap({ $0 }) {
                let pts = r.pointsInImage(imageSize: CGSize(width: w, height: h))
                guard let first = pts.first else { continue }
                ctx.move(to: first)
                for p in pts.dropFirst() { ctx.addLine(to: p) }
                ctx.closePath()
                ctx.drawPath(using: .fillStroke)
            }
        }
        guard let img = ctx.makeImage(), let data = img.dataProvider?.data as Data? else { return nil }
        // Drawing used Vision's bottom-left origin; a bitmap context stores its top row first, which is
        // the raster's (top-down) order.
        var bytes = [UInt8](repeating: 0, count: w * h)
        let row = img.bytesPerRow
        for y in 0..<h { for x in 0..<w { bytes[y * w + x] = data[y * row + x] } }
        // A soft edge (two 3x3 box blurs) so adjustments fade out instead of stopping at a hard line.
        for _ in 0..<2 { bytes = boxBlur(bytes, w, h) }
        return GreyRaster(width: w, height: h, bytes: bytes)
    }
}
