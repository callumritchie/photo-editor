// On-photo tools: the white-balance picker, targeted adjustment (colour mixer, black-and-white mix and
// point curve), the pixel readout and the clipping overlay. State lives on DevelopModel; this file holds
// the types and the gesture logic. Feel (DESIGN.md "On-photo tools"): a drag engages after 3 pt, then
// tracks 1:1 with no easing; 0.5 units per pt, a quarter with Option; Esc mid-drag restores the values
// from mouse-down and makes no history step; one history step per gesture.

import AppKit
import SwiftUI

/// High-frequency on-photo state (see DevelopModel.onPhoto).
@MainActor
final class OnPhotoState: ObservableObject {
    @Published var hud: OnPhotoHUD?
    @Published var readout: PixelReadout?
    @Published var hoverPoint: CGPoint?
    @Published var wbHover: (temperature: Double, tint: Double)?
    @Published var analysis: DisplayAnalysis?
}

/// Pixel readout under the pointer (inspector, under the histogram).
struct ReadoutRow: View {
    @ObservedObject var live: OnPhotoState

    var body: some View {
        HStack {
            Text(live.readout?.rgbText ?? "R \u{2014} G \u{2014} B \u{2014}")
            Spacer(minLength: 8)
            Text(live.readout?.lchText ?? "L \u{2014} C \u{2014} h \u{2014}")
        }
        .font(FX.T.value)
        .lineLimit(1)
        .foregroundStyle(live.readout == nil ? FX.C.textTertiary : FX.C.textPrimary)
        .help("Pixel under the pointer: red, green and blue in percent (sRGB), then OKLCh lightness, chroma and hue")
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Pixel under the pointer, RGB percent and OKLCh")
    }
}

/// The histogram with the readout's ticks.
struct LiveHistogram: View {
    @ObservedObject var live: OnPhotoState
    let image: NSImage?
    let exif: [String]
    let clipping: Binding<Bool>

    var body: some View {
        HistogramView(image: image, exif: exif, marker: live.readout?.rgb, clipping: clipping)
    }
}

enum OnPhotoTool: Equatable {
    case none, whiteBalance, targeted
}

/// What a targeted drag changes.
enum TargetKind: Equatable {
    case curve
    case hsl(String)  // "hue" | "saturation" | "luminance"
    case bwMix

    var title: String {
        switch self {
        case .curve: return "Tone curve"
        case .hsl(let f): return f.prefix(1).uppercased() + f.dropFirst()
        case .bwMix: return "B&W mix"
        }
    }

    /// Settings key of band `i`, or nil for the curve.
    func key(_ i: Int) -> String? {
        switch self {
        case .curve: return nil
        case .hsl(let f): return "hsl.\(f).\(i)"
        case .bwMix: return "bwMix.\(i)"
        }
    }
}

/// The two mixer bands a point belongs to and the weight of the second.
struct BandHighlight: Equatable {
    let a: Int
    let b: Int
    let t: Double

    func weight(_ i: Int) -> Double { (i == a ? 1 - t : 0) + (i == b ? t : 0) }
}

struct OnPhotoHUD: Equatable {
    enum Kind { case info, warning }
    var title: String
    var value = ""
    var hint = ""
    var kind = Kind.info
    /// Where the gesture started, in the surface's points (top-left origin).
    var anchor: CGPoint
    /// Stays up for a moment after release (results and warnings).
    var lingers = false
    let id = UUID()
}

/// One targeted drag, from mouse-down to mouse-up.
struct TargetDrag {
    let kind: TargetKind
    let start: DevelopSettings
    let anchor: CGPoint
    var sample: PixelSample?
    /// Travel (already scaled by gain) that arrived before the core's sample did.
    var pending = 0.0
    var moved = 0.0
    var engaged = false
    var fine = false
    // Unrounded values, so small moves add up and a limit never leaves a dead zone on the way back.
    var va = 0.0
    var vb = 0.0
    var pointIndex: Int?
    var y = 0.0
}

extension DevelopModel {
    static let engageDistance = 3.0
    static let dragGain = 0.5
    static let fineFactor = 0.25

    /// The image on screen: the rendered region when zoomed in far enough for one, else the fitted preview.
    var shownImage: NSImage? { regionShown ? zoomImage : image }

    /// True when the zoomed view shows a full-resolution region rather than the fitted preview.
    var regionShown: Bool { zoomed && zoom.level >= ZoomMath.regionMinLevel && zoomImage != nil }

    /// False when the clipping overlay (analysed from `shownImage`) would not line up with what is on
    /// screen: zoomed out on a large photo, where the preview is wider than the visible part.
    var clippingAligned: Bool {
        !zoomed || regionShown || visibleRect.size == fullSize
    }

    /// Mixer targets follow the treatment: a black-and-white photo has a B&W mix, not a colour mixer.
    var activeTarget: TargetKind {
        switch target {
        case .hsl where settings.treatment == "monochrome": return .bwMix
        case .bwMix where settings.treatment != "monochrome": return .hsl("saturation")
        default: return target
        }
    }

    func setTool(_ t: OnPhotoTool) {
        tool = tool == t ? .none : t
        resetToolFeedback()
    }

    /// Target `k` from a section header: turns the targeted tool on, or off if it is already on `k`.
    func setTarget(_ k: TargetKind) {
        if tool == .targeted && activeTarget == k { tool = .none } else { target = k; tool = .targeted }
        resetToolFeedback()
    }

    private func resetToolFeedback() {
        hud = nil
        targetHighlight = nil
        hoverSample = nil
        wbHover = nil
    }

    // MARK: Analysis of the image on screen (readout, clipping)

    /// Re-analyse the shown image. Waits for renders to settle unless clipping is visible, so slider
    /// drags do not pay for it; the latest request wins.
    func requestAnalysis(now: Bool = false) {
        analysisTask?.cancel()
        guard let cg = shownImage?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { analysis = nil; return }
        let wait = !(now || showClipping)
        analysisTask = Task {
            if wait { try? await Task.sleep(for: .milliseconds(80)) }
            guard !Task.isCancelled else { return }
            let a = await Task.detached(priority: .utility) { DisplayAnalysis.compute(cg) }.value
            guard !Task.isCancelled else { return }
            analysis = a
        }
    }

    // MARK: Coordinates

    /// Fractions of the shown image → fractions of the full output (after crop and geometry).
    private func outputPoint(_ f: CGPoint) -> CGPoint {
        guard zoomed, fullSize.width > 0, fullSize.height > 0 else { return f }
        let r = visibleRect
        return CGPoint(x: (r.minX + f.x * r.width) / fullSize.width,
                       y: (r.minY + f.y * r.height) / fullSize.height)
    }

    /// Fractions of the shown image → fractions of the oriented, uncropped frame (what the core samples).
    private func framePoint(_ f: CGPoint) -> CGPoint {
        preview?.mapPoints(settings, toFrame: true, [outputPoint(f)]).first ?? f
    }

    // MARK: Hover

    func hoverOnPhoto(_ f: CGPoint?) {
        hoverPoint = f
        guard let f else {
            readout = nil
            wbHover = nil
            if targetDrag == nil { targetHighlight = nil; hoverSample = nil }
            return
        }
        if let a = analysis { readout = PixelReadout(rgb: a.rgb(at: f)) }
        switch tool {
        case .whiteBalance:
            wbHover = preview?.neutralWhiteBalance(settings, frame: framePoint(f))
        case .targeted where targetDrag == nil:
            requestHoverSample(f)
        default: break
        }
    }

    /// Sample under the pointer for the targeted tool's preview highlight. The core sample runs the scene
    /// stage, so it is off the main actor with one request in flight and only the newest one queued.
    private func requestHoverSample(_ f: CGPoint) {
        hoverWanted = framePoint(f)
        guard hoverSampleTask == nil, let preview else { return }
        hoverSampleTask = Task {
            while let frame = hoverWanted {
                hoverWanted = nil
                let s = settings
                let smp = await Task.detached(priority: .userInitiated) { preview.sample(s, frame: frame) }.value
                guard tool == .targeted, targetDrag == nil, hoverPoint != nil else { continue }
                if hoverSample != smp { hoverSample = smp }
                let h = highlight(for: smp)
                if targetHighlight != h { targetHighlight = h }
            }
            hoverSampleTask = nil
        }
    }

    private func highlight(for smp: PixelSample?) -> BandHighlight? {
        guard let smp, activeTarget != .curve, !smp.isNeutral else { return nil }
        return BandHighlight(a: smp.bandA, b: smp.bandB, t: smp.bandT)
    }

    // MARK: Press, drag, release

    func pressOnPhoto(_ f: CGPoint, at anchor: CGPoint, option: Bool) {
        guard let preview else { return }
        let frame = framePoint(f)
        switch tool {
        case .whiteBalance:
            keepPicker = option
            guard let wb = preview.neutralWhiteBalance(settings, frame: frame) else {
                hud = OnPhotoHUD(title: "Can't use this area", hint: "Pick a neutral area with detail, not a highlight or deep shadow",
                                 kind: .warning, anchor: anchor, lingers: true)
                return
            }
            settings.whiteBalance = WhiteBalance(mode: "custom", temperature: wb.temperature.rounded(), tint: wb.tint.rounded())
            requestRender()
            commit()
            wbPicked = true
            hud = OnPhotoHUD(title: "White balance", value: Self.wbText(wb.temperature, wb.tint),
                             hint: option ? "\u{2325} keeps the picker" : "", anchor: anchor, lingers: true)
        case .targeted:
            let kind = activeTarget
            targetDrag = TargetDrag(kind: kind, start: settings, anchor: anchor)
            hud = OnPhotoHUD(title: kind.title, hint: "Drag up or down", anchor: anchor)
            // The drag starts tracking at once; travel before the sample lands is applied when it does.
            let s = settings
            Task {
                let smp = await Task.detached(priority: .userInitiated) { preview.sample(s, frame: frame) }.value
                receiveSample(smp)
            }
        case .none:
            break
        }
    }

    private func receiveSample(_ smp: PixelSample?) {
        guard var d = targetDrag, d.sample == nil else { return }
        guard let smp else { targetDrag = nil; hud = nil; return }
        if d.kind != .curve && smp.isNeutral {
            targetDrag = nil
            hud = OnPhotoHUD(title: "Neutral", hint: "No colour here to target", kind: .warning, anchor: d.anchor, lingers: true)
            return
        }
        d.sample = smp
        if d.kind == .curve {
            var pts = ToneCurveShape.clean(settings.toneCurve)
            if pts.count < 2 { pts = [[0, 0], [255, 255]] }
            let x = smp.curveInput.rounded()
            if let i = pts.firstIndex(where: { abs($0[0] - x) <= 8 }) {
                d.pointIndex = i
            } else {
                let y = ToneCurveShape(pts)(x).rounded()
                pts.append([x, y])
                pts.sort { $0[0] < $1[0] }
                d.pointIndex = pts.firstIndex { $0[0] == x }
            }
            d.y = pts[d.pointIndex!][1]
            settings.toneCurve = pts
            curveActivePoint = d.pointIndex
        } else {
            d.va = settings.number(d.kind.key(smp.bandA)!) ?? 0
            d.vb = settings.number(d.kind.key(smp.bandB)!) ?? 0
            targetHighlight = highlight(for: smp)
        }
        targetDrag = d
        let early = d.pending
        targetDrag?.pending = 0
        if early != 0 { apply(early) }
        refreshDragHUD()
    }

    /// `dy`: pointer travel in points, up positive.
    func dragOnPhoto(_ dy: Double, fine: Bool) {
        guard var d = targetDrag else { return }
        d.moved += abs(dy)
        d.fine = fine
        if !d.engaged {
            targetDrag = d
            guard d.moved >= Self.engageDistance else { return }
            targetDrag?.engaged = true
            return  // the threshold itself is not travel
        }
        let delta = dy * Self.dragGain * (fine ? Self.fineFactor : 1)
        if d.sample == nil { d.pending += delta; targetDrag = d; return }
        targetDrag = d
        apply(delta)
    }

    private func apply(_ delta: Double) {
        guard var d = targetDrag, let smp = d.sample else { return }
        if d.kind == .curve, let i = d.pointIndex {
            var pts = settings.toneCurve
            guard pts.indices.contains(i) else { return }
            d.y = min(255, max(0, d.y + delta))
            pts[i][1] = d.y.rounded()
            settings.toneCurve = pts
        } else if let ka = d.kind.key(smp.bandA), let kb = d.kind.key(smp.bandB) {
            d.va = min(100, max(-100, d.va + delta * (1 - smp.bandT)))
            d.vb = min(100, max(-100, d.vb + delta * smp.bandT))
            settings.setNumber(ka, d.va.rounded())
            settings.setNumber(kb, d.vb.rounded())
        }
        targetDrag = d
        requestRender()
        refreshDragHUD()
    }

    private func refreshDragHUD() {
        guard let d = targetDrag, let smp = d.sample else { return }
        let hint = d.fine ? "Fine" : (d.engaged ? "Esc cancels" : "Drag up or down")
        if d.kind == .curve, let i = d.pointIndex, settings.toneCurve.indices.contains(i) {
            let p = settings.toneCurve[i]
            hud = OnPhotoHUD(title: d.kind.title, value: "\(Int(p[0])) \u{2192} \(Int(p[1]))", hint: hint, anchor: d.anchor)
            return
        }
        var parts: [String] = []
        if 1 - smp.bandT > 0.12 { parts.append("\(Self.bandName(smp.bandA)) \(Self.signed(d.va.rounded()))") }
        if smp.bandT > 0.12 { parts.append("\(Self.bandName(smp.bandB)) \(Self.signed(d.vb.rounded()))") }
        hud = OnPhotoHUD(title: d.kind.title, value: parts.joined(separator: " \u{00B7} "), hint: hint, anchor: d.anchor)
    }

    func releaseOnPhoto() {
        if let d = targetDrag {
            targetDrag = nil
            if d.engaged && d.sample != nil {
                commit()
            } else if settings != d.start {
                settings = d.start  // a click without a drag changes nothing (not even a curve point)
                requestRender()
            }
            curveActivePoint = nil
            targetHighlight = highlight(for: hoverSample)
        }
        if tool == .whiteBalance && wbPicked && !keepPicker { tool = .none; wbHover = nil }
        wbPicked = false
        dismissHUD()
    }

    /// Esc during a drag: back to the values at mouse-down, instantly (no tween), and no history step.
    func cancelOnPhoto() {
        guard let d = targetDrag else { return }
        targetDrag = nil
        settings = d.start
        requestRender()
        curveActivePoint = nil
        targetHighlight = nil
        hud = nil
    }

    private func dismissHUD() {
        guard let h = hud else { return }
        guard h.lingers else { hud = nil; return }
        Task {
            try? await Task.sleep(for: .milliseconds(1400))
            if hud?.id == h.id { hud = nil }
        }
    }

    // MARK: Formatting

    static func bandName(_ i: Int) -> String {
        DevelopSchema.shared.params.first { $0.key == "hsl.hue.\(i)" }?.label ?? "Band \(i + 1)"
    }

    static func signed(_ v: Double) -> String {
        v > 0 ? "+\(Int(v))" : v < 0 ? "\u{2212}\(Int(-v))" : "0"
    }

    static func wbText(_ t: Double, _ tint: Double) -> String {
        let k = NumberFormatter.localizedString(from: NSNumber(value: Int(t.rounded())), number: .decimal)
        return "\(k)\u{2009}K  \(signed(tint.rounded()))"
    }
}
