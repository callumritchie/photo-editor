// Photo analysis: an on-device Vision pass per photo (faces and eyes, focus, aesthetics, scene labels,
// recognised text, horizon, saliency, a feature print for finding similar shots). Results go to the
// catalog (crates/catalog/src/analysis.rs), which derives culling badges, rules and burst groups.
// Nothing here changes a photo; it only describes it.

import AppKit
import CPeFFI
import Foundation
import Vision

/// Culling badges the core attaches to each image row once it has been analysed.
struct AnalysisBadges: Codable, Hashable {
    var faces: Int64
    var eyesClosed: Bool
    var softFocus: Bool
    var aesthetics: Double?
    var utility: Bool
    var best: Bool
}

struct SimilarGroup: Codable, Hashable, Identifiable {
    let imageIds: [Int64]
    let best: Int64
    let spanSeconds: Double
    var id: Int64 { best }
}

struct AnalysisProgressInfo: Decodable { var done: Int; var total: Int }
private struct PendingPhoto: Decodable { let id: Int64; let path: String; let orientation: Int }
private struct AnalysisErrorBox: Decodable { let error: String }

/// What the analyser found; mirrors `pe_catalog::Analysis`.
struct PhotoAnalysis: Encodable {
    struct Face: Encodable { var x, y, w, h: Double; var eyesOpen: Double?; var focus: Double? }
    struct Label: Encodable { var name: String; var confidence: Double }
    var version: UInt32
    var faces: [Face] = []
    var focus: Double?
    var aesthetics: Double?
    var utility = false
    var horizon: Double?
    var saliency: [Double]?
    var labels: [Label] = []
    var text: String?
    var featurePrint: [Float]?
}

extension Core {
    /// Run an analysis command (see pe_catalog::AnalysisCommand) given as JSON text.
    func analysisRaw<T: Decodable>(_ json: String, as: T.Type = T.self) throws -> T {
        guard let p = pe_catalog_analysis_json(handlePointer, json) else { throw CoreError.message("no response from core") }
        defer { pe_string_free(p) }
        let data = Data(bytes: p, count: strlen(p))
        if let e = try? JSONDecoder().decode(AnalysisErrorBox.self, from: data) { throw CoreError.message(e.error) }
        return try JSONDecoder().decode(T.self, from: data)
    }

    func analysis<T: Decodable>(_ command: [String: Any], as: T.Type = T.self) throws -> T {
        let json = String(data: try JSONSerialization.data(withJSONObject: command), encoding: .utf8)!
        return try analysisRaw(json)
    }

    func saveAnalysis(_ id: Int64, _ a: PhotoAnalysis) throws {
        let body = String(data: try JSONEncoder().encode(a), encoding: .utf8)!
        let _: JSONValue = try analysisRaw(#"{"command":"save","imageId":\#(id),"analysis":\#(body)}"#)
    }

    func similarGroups(_ ids: [Int64]?) throws -> [SimilarGroup] {
        var cmd: [String: Any] = ["command": "similarGroups"]
        if let ids { cmd["imageIds"] = ids }
        return try analysis(cmd)
    }
}

/// Runs the Vision requests for one photo. Synchronous and self-contained, so it can run on any thread.
struct PhotoAnalyser {
    static let version: UInt32 = 1

    func analyse(path: String, orientation: Int) async -> PhotoAnalysis? {
        guard let ns = Core.quickImage(path: path, orientation: orientation, longEdge: 1024),
              let cg = ns.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        var out = PhotoAnalysis(version: Self.version)

        let faces = VNDetectFaceLandmarksRequest()
        let print = VNGenerateImageFeaturePrintRequest()
        let classify = VNClassifyImageRequest()
        let text = VNRecognizeTextRequest()
        text.recognitionLevel = .fast
        text.usesLanguageCorrection = false
        let horizon = VNDetectHorizonRequest()
        let saliency = VNGenerateAttentionBasedSaliencyImageRequest()
        let handler = VNImageRequestHandler(cgImage: cg, options: [:])
        try? handler.perform([faces, print, classify, text, horizon, saliency])
        if Task.isCancelled { return nil }

        // Vision boxes are normalised with the origin at the bottom left; ours are top left.
        func topLeft(_ r: CGRect) -> CGRect { CGRect(x: r.minX, y: 1 - r.maxY, width: r.width, height: r.height) }

        for f in faces.results ?? [] {
            let box = topLeft(f.boundingBox)
            let open = [f.landmarks?.leftEye, f.landmarks?.rightEye].compactMap { $0.flatMap(Self.eyeOpenness) }
            out.faces.append(.init(x: box.minX, y: box.minY, w: box.width, h: box.height,
                                   eyesOpen: open.isEmpty ? nil : open.reduce(0, +) / Double(open.count),
                                   focus: Self.focus(cg, box)))
        }
        let salient = (saliency.results?.first?.salientObjects?.first).map { topLeft($0.boundingBox) }
        if let s = salient { out.saliency = [s.minX, s.minY, s.width, s.height] }
        // The sharpest face decides; without faces, the salient region (or the centre).
        out.focus = out.faces.compactMap(\.focus).max()
            ?? Self.focus(cg, salient ?? CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5))

        out.labels = (classify.results ?? [])
            .filter { $0.confidence > 0.35 }
            .prefix(10)
            .map { .init(name: $0.identifier.replacingOccurrences(of: "_", with: " "), confidence: Double($0.confidence)) }
        let words = (text.results ?? []).compactMap { $0.topCandidates(1).first?.string }
        if !words.isEmpty { out.text = String(words.joined(separator: " ").prefix(500)) }
        if let h = horizon.results?.first { out.horizon = Double(h.angle) * 180 / .pi }
        if let fp = print.results?.first, fp.elementType == .float {
            out.featurePrint = fp.data.withUnsafeBytes { Array($0.bindMemory(to: Float.self).prefix(fp.elementCount)) }
        }

        if #available(macOS 15.0, *) {
            if let a = try? await CalculateImageAestheticsScoresRequest().perform(on: cg) {
                out.aesthetics = Double(a.overallScore)
                out.utility = a.isUtility
            }
        }
        return out
    }

    /// 0 (closed) to 1 (wide open) from the eye contour's height-to-width ratio.
    static func eyeOpenness(_ eye: VNFaceLandmarkRegion2D) -> Double? {
        let pts = eye.normalizedPoints
        guard pts.count >= 4 else { return nil }
        let xs = pts.map(\.x), ys = pts.map(\.y)
        let w = (xs.max()! - xs.min()!), h = (ys.max()! - ys.min()!)
        guard w > 0 else { return nil }
        let ratio = Double(h / w)
        return min(1, max(0, (ratio - 0.08) / (0.3 - 0.08)))
    }

    /// Sharpness of a region (fractions of the frame, top-left origin), resampled to 256 px grey.
    static func focus(_ cg: CGImage, _ r: CGRect) -> Double? {
        let px = CGRect(x: r.minX * CGFloat(cg.width), y: r.minY * CGFloat(cg.height),
                        width: r.width * CGFloat(cg.width), height: r.height * CGFloat(cg.height)).integral
        guard px.width >= 16, px.height >= 16, let crop = cg.cropping(to: px) else { return nil }
        // Shrink large regions to 256 px, but never enlarge a small one: upscaling blurs it and
        // would make a sharp, small face read as soft.
        let scale = min(1, 256 / max(px.width, px.height))
        let w = max(3, Int(px.width * scale)), h = max(3, Int(px.height * scale))
        var grey = [UInt8](repeating: 0, count: w * h)
        let ok = grey.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
            else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(crop, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok else { return nil }
        return grey.withUnsafeBufferPointer { pe_focus_measure($0.baseAddress, UInt32(w), UInt32(h)) }
    }
}

/// Analyses the catalog in the background, a batch at a time, newest imports first. It pauses while
/// a mouse button is down or Develop is rendering (editing stays smooth), and while the user has paused it.
@MainActor
final class AnalysisService: ObservableObject {
    @Published private(set) var progress: AnalysisProgressInfo?
    @Published private(set) var running = false
    @Published var paused = false {
        didSet { UserDefaults.standard.set(paused, forKey: "analysisPaused") }
    }
    @Published var enabled = UserDefaults.standard.object(forKey: "analysisEnabled") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(enabled, forKey: "analysisEnabled")
            if enabled { start() } else { task?.cancel() }
        }
    }
    /// Photos that could not be read this session (offline files), so the queue doesn't spin on them.
    @Published private(set) var unreadable: Set<Int64> = []

    private weak var app: AppState?
    private var task: Task<Void, Never>?
    /// Perf harness (dev only): PE_PERF_ANALYSIS=1 ignores the mouse, so a scripted drag measures the
    /// render-activity pause on its own.
    private let pauseOnMouse = ProcessInfo.processInfo.environment["PE_PERF_ANALYSIS"] == nil
    /// When Develop last asked for a render. Analysis waits until editing has been quiet for a second,
    /// so keyboard nudges, presets and suggestions stay smooth too, not only mouse drags.
    private static var lastActivity = Date.distantPast
    static func noteActivity() { lastActivity = Date() }
    private var busy: Bool {
        (pauseOnMouse && NSEvent.pressedMouseButtons != 0) || Date().timeIntervalSince(Self.lastActivity) < 1
    }

    init() { paused = UserDefaults.standard.bool(forKey: "analysisPaused") }

    func attach(_ app: AppState) {
        self.app = app
        if ProcessInfo.processInfo.environment["PE_NO_ANALYSIS"] == nil { start() }
    }

    func start() {
        guard enabled, task == nil || task!.isCancelled, let core = app?.core else { return }
        generation += 1
        let g = generation
        task = Task { [weak self] in await self?.run(core, generation: g) }
    }

    func stop() { task?.cancel(); task = nil; running = false }

    /// Bumped per start, so a cancelled run finishing late can't clear its successor's state.
    private var generation = 0

    private func run(_ core: Core, generation g: Int) async {
        running = true
        defer { if g == generation { running = false; task = nil } }
        let analyser = PhotoAnalyser()
        // Progress first, so the pill can show while the first batch is still being analysed.
        progress = try? core.analysis(["command": "progress", "version": PhotoAnalyser.version])
        while !Task.isCancelled {
            if paused || busy {
                try? await Task.sleep(for: .milliseconds(300))
                continue
            }
            let batch: [PendingPhoto] = (try? core.analysis(["command": "pending", "version": PhotoAnalyser.version, "limit": 24])) ?? []
            let todo = batch.filter { !unreadable.contains($0.id) }
            if todo.isEmpty { break }
            var done: [Int64] = []
            for p in todo {
                if Task.isCancelled { return }
                while (paused || busy) && !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(300))
                }
                let result = await Task.detached(priority: .utility) {
                    await analyser.analyse(path: p.path, orientation: p.orientation)
                }.value
                if let result {
                    try? core.saveAnalysis(p.id, result)
                    done.append(p.id)
                    if let pr = progress { progress = AnalysisProgressInfo(done: pr.done + 1, total: pr.total) }
                } else {
                    unreadable.insert(p.id)
                }
            }
            progress = try? core.analysis(["command": "progress", "version": PhotoAnalyser.version])
            app?.applyAnalysisBadges(done)
        }
        progress = try? core.analysis(["command": "progress", "version": PhotoAnalyser.version])
    }
}
