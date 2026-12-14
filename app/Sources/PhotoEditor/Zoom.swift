import AppKit
import CPeFFI
import SwiftUI

extension PreviewImage {
    /// Full-resolution output size (after crop and geometry).
    func outputSize(_ settings: DevelopSettings) -> CGSize {
        var w: UInt32 = 0, h: UInt32 = 0
        _ = pe_image_output_size(handlePointer, settings.json, &w, &h)
        return CGSize(width: Int(w), height: Int(h))
    }

    /// The photo's recorded lens and its matched profile, if any.
    func lensProfile() -> (lens: String?, profile: String?) {
        struct Info: Decodable { let lens: String?; let profile: String? }
        guard let p = pe_image_lens_profile(handlePointer) else { return (nil, nil) }
        defer { pe_string_free(p) }
        let info = try? JSONDecoder().decode(Info.self, from: Data(bytes: p, count: strlen(p)))
        return (info?.lens, info?.profile)
    }

    /// The full-resolution output rectangle at 1:1.
    func renderRegion(_ settings: DevelopSettings, _ r: CGRect) -> NSImage? {
        var w: UInt32 = 0, h: UInt32 = 0
        guard let p = pe_image_render_region(handlePointer, settings.json, UInt32(r.minX), UInt32(r.minY),
                                             UInt32(r.width), UInt32(r.height), &w, &h) else { return nil }
        defer { pe_bytes_free(p, Int(w) * Int(h) * 4) }
        return Core.imageFromRGBA(p, Int(w), Int(h))
    }
}

// MARK: - Maths

/// The zoom arithmetic, kept free of views so it can be tested. A level is device pixels per photo
/// pixel, so 1 is 100% (one photo pixel per screen pixel); the centre is a point in fractions of the
/// full-resolution output; the viewport is the photo area in device pixels.
enum ZoomMath {
    static let maxLevel: CGFloat = 8
    /// Below this the fitted preview is shown scaled: a region this wide would be most of the photo.
    static let regionMinLevel: CGFloat = 0.5
    /// The menu levels and the Zoom In / Zoom Out steps (Fit sits below them).
    static let steps: [CGFloat] = [0.5, 1, 2, 4, 8]
    /// Clear space around a fitted photo, in points (the same as the fitted view's padding).
    static let fitInset: CGFloat = 16

    /// The level at which the whole photo fits the viewport (inside `inset` device pixels of margin).
    static func fitLevel(full: CGSize, viewport: CGSize, inset: CGFloat) -> CGFloat {
        guard full.width > 0, full.height > 0 else { return 1 }
        return max(0.001, min((viewport.width - 2 * inset) / full.width, (viewport.height - 2 * inset) / full.height))
    }

    /// The part of the photo the viewport shows, in photo pixels (never more than the photo).
    static func visibleSize(full: CGSize, viewport: CGSize, level: CGFloat) -> CGSize {
        CGSize(width: min(viewport.width / level, full.width), height: min(viewport.height / level, full.height))
    }

    /// `center` pulled back so the viewport stays inside the photo (centred on any axis where the whole
    /// photo fits).
    static func clampedCenter(full: CGSize, viewport: CGSize, level: CGFloat, center: CGPoint) -> CGPoint {
        let v = visibleSize(full: full, viewport: viewport, level: level)
        func axis(_ c: CGFloat, _ vis: CGFloat, _ total: CGFloat) -> CGFloat {
            guard total > 0, vis < total else { return 0.5 }
            let half = vis / 2 / total
            return min(max(c, half), 1 - half)
        }
        return CGPoint(x: axis(center.x, v.width, full.width), y: axis(center.y, v.height, full.height))
    }

    /// The visible rectangle in photo pixels.
    static func visibleRect(full: CGSize, viewport: CGSize, level: CGFloat, center: CGPoint) -> CGRect {
        let c = clampedCenter(full: full, viewport: viewport, level: level, center: center)
        let v = visibleSize(full: full, viewport: viewport, level: level)
        return CGRect(x: c.x * full.width - v.width / 2, y: c.y * full.height - v.height / 2,
                      width: v.width, height: v.height)
    }

    /// The centre that keeps the photo point under `anchor` (device pixels from the viewport centre)
    /// where it is while the level changes from `old` to `new`.
    static func zoomedCenter(center: CGPoint, from old: CGFloat, to new: CGFloat, anchor: CGSize,
                             full: CGSize, viewport: CGSize) -> CGPoint {
        guard full.width > 0, full.height > 0 else { return center }
        let c = clampedCenter(full: full, viewport: viewport, level: old, center: center)
        let moved = CGPoint(x: (c.x * full.width + anchor.width * (1 / old - 1 / new)) / full.width,
                            y: (c.y * full.height + anchor.height * (1 / old - 1 / new)) / full.height)
        return clampedCenter(full: full, viewport: viewport, level: new, center: moved)
    }

    /// The next menu level above or below `level`; nil means Fit.
    static func step(from level: CGFloat, fit: CGFloat, direction: Int) -> CGFloat? {
        if direction > 0 { return steps.first { $0 > level * 1.001 } ?? maxLevel }
        guard let below = steps.last(where: { $0 < level / 1.001 && $0 > fit * 1.001 }) else { return nil }
        return below
    }
}

/// Level and centre change on every pinch, scroll or drag event, so only the zoom views observe them
/// (publishing them on `DevelopModel` would re-evaluate the inspector per event).
@MainActor
final class ZoomState: ObservableObject {
    @Published var level: CGFloat = 1
    @Published var center = CGPoint(x: 0.5, y: 0.5)
}

// MARK: - View

/// The zoomed photo. The fitted preview sits underneath and the sharp region on top, both placed from
/// the current level and centre, so a pinch or pan scales and moves what is already drawn at once and
/// the region catches up when the motion pauses. Nothing here animates: the photo follows the hand.
struct ZoomView: View {
    @ObservedObject var model: DevelopModel
    @ObservedObject var zoom: ZoomState
    @State private var dragStart: CGPoint?
    @State private var moved = false

    var body: some View {
        GeometryReader { geo in
            let b = model.backing
            let full = model.fullSize
            let vp = CGSize(width: geo.size.width * b, height: geo.size.height * b)
            let vis = ZoomMath.visibleRect(full: full, viewport: vp, level: zoom.level, center: zoom.center)
            let k = zoom.level / b  // points per photo pixel
            // Photo pixel (x, y) is drawn at this point.
            let originX = (geo.size.width - vis.width * k) / 2 - vis.minX * k
            let originY = (geo.size.height - vis.height * k) / 2 - vis.minY * k
            let sharp = zoom.level >= 2 ? Image.Interpolation.none : .medium
            ZStack(alignment: .topLeading) {
                FX.C.canvas
                if full.width > 0, let base = model.image {
                    Image(nsImage: base).resizable().interpolation(.medium)
                        .frame(width: full.width * k, height: full.height * k)
                        .offset(x: originX, y: originY)
                }
                if model.regionShown, let img = model.zoomImage {
                    let r = model.zoomRect
                    Image(nsImage: img).resizable().interpolation(sharp)
                        .frame(width: r.width * k, height: r.height * k)
                        .offset(x: originX + r.minX * k, y: originY + r.minY * k)
                }
                if let shown = model.regionShown ? model.zoomImage : model.image {
                    OnPhotoOverlay(model: model, image: shown)
                        .frame(width: vis.width * k, height: vis.height * k)
                        .offset(x: (geo.size.width - vis.width * k) / 2, y: (geo.size.height - vis.height * k) / 2)
                }
                if model.image == nil { ProgressView().frame(width: geo.size.width, height: geo.size.height) }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            .clipped()
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { g in
                    let start = dragStart ?? zoom.center
                    if dragStart == nil { dragStart = start; moved = false }
                    if abs(g.translation.width) + abs(g.translation.height) > 3 { moved = true }
                    guard model.fullSize.width > 0, model.fullSize.height > 0 else { return }
                    model.setCenter(CGPoint(x: start.x - g.translation.width * b / (zoom.level * model.fullSize.width),
                                            y: start.y - g.translation.height * b / (zoom.level * model.fullSize.height)))
                }
                .onEnded { _ in
                    dragStart = nil
                    if !moved { model.zoomTo(nil) }
                })
        }
    }
}

// MARK: - Model

extension DevelopModel {
    /// Zoom state is only meaningful while the photo can be shown at a level: not while cropping or
    /// editing a mask, which draw over the fitted photo.
    var canZoom: Bool { !cropping && !maskEditing && image != nil && preview != nil }

    var fitLevel: CGFloat {
        ZoomMath.fitLevel(full: fullSize, viewport: viewport, inset: ZoomMath.fitInset * backing)
    }

    /// The level on screen now (Fit counts as its own level).
    var displayedLevel: CGFloat { zoomed ? zoom.level : fitLevel }

    /// The part of the photo on screen, in photo pixels.
    var visibleRect: CGRect {
        ZoomMath.visibleRect(full: fullSize, viewport: viewport, level: zoom.level, center: zoom.center)
    }

    func refreshFullSize() {
        guard let preview else { return }
        let s = compare == .original ? DevelopSettings() : settings
        let size = preview.outputSize(s)
        if size.width > 0, size.height > 0 { fullSize = size }
    }

    /// The photo area changed size (window resize, inspector toggled).
    func setViewport(points: CGSize, backing scale: CGFloat) {
        backing = scale
        let v = CGSize(width: points.width * scale, height: points.height * scale)
        guard v != viewport else { return }
        viewport = v
        if zoomed {
            zoom.center = ZoomMath.clampedCenter(full: fullSize, viewport: v, level: zoom.level, center: zoom.center)
            scheduleZoomRender(debounce: true)
        }
    }

    /// Zoom to 100% centred on `at` (fractions of the photo), or back to Fit.
    func setZoom(_ on: Bool, at: CGPoint? = nil, level: CGFloat = 1) {
        guard on else { zoomTo(nil); return }
        zoomTo(level)
        if zoomed, let at { setCenter(at) }
    }

    /// Z: toggle Fit and 100%, towards the pointer when it is over the photo.
    func toggleZoom() {
        if zoomed { zoomTo(nil) } else { setZoom(true, at: hoverPoint) }
    }

    /// Set the level (nil is Fit). The photo point under `anchor` (device pixels from the viewport
    /// centre) stays where it is. `debounce` waits for a pause before rendering the sharp region.
    func zoomTo(_ target: CGFloat?, anchor: CGSize = .zero, debounce: Bool = false) {
        guard zoomed || canZoom else { return }
        if fullSize == .zero || !zoomed { refreshFullSize() }
        guard fullSize.width > 0, fullSize.height > 0 else { return }
        let fit = fitLevel
        guard let t = target.map({ min(ZoomMath.maxLevel, $0) }), t > fit * 1.001 else {
            if zoomed {
                zoomed = false
                zoomImage = nil
                zoomDebounce?.cancel()
                requestAnalysis(now: true)  // the readout and clipping follow the fitted view again
            }
            return
        }
        let from = zoomed ? zoom.level : fit
        let c = zoomed ? zoom.center : CGPoint(x: 0.5, y: 0.5)
        zoom.center = ZoomMath.zoomedCenter(center: c, from: from, to: t, anchor: anchor, full: fullSize, viewport: viewport)
        zoom.level = t
        if !zoomed {
            zoomed = true
            if compare == .split { compare = .off }  // the halves would not line up zoomed
        }
        scheduleZoomRender(debounce: debounce)
    }

    /// Multiply the level, about the pointer: a pinch step or a ⌘-scroll tick.
    func zoomBy(_ factor: CGFloat, anchor: CGSize) {
        guard canZoom || zoomed, factor.isFinite, factor > 0 else { return }
        if fullSize == .zero { refreshFullSize() }
        zoomTo(displayedLevel * factor, anchor: anchor, debounce: true)
    }

    /// Zoom In / Zoom Out: the next menu level.
    func zoomStep(_ direction: Int) {
        guard canZoom || zoomed else { return }
        if fullSize == .zero { refreshFullSize() }
        zoomTo(ZoomMath.step(from: displayedLevel, fit: fitLevel, direction: direction))
    }

    /// Double-tap with two fingers: Fit and 100% (or 200% where 100% is not past Fit), under the pointer.
    func smartZoom(anchor: CGSize) {
        if zoomed { zoomTo(nil); return }
        refreshFullSize()
        zoomTo(fitLevel * 1.05 < 1 ? 1 : 2, anchor: anchor)
    }

    /// Move the centre (fractions of the photo), then render the new region.
    func setCenter(_ c: CGPoint) {
        guard zoomed else { return }
        zoom.center = ZoomMath.clampedCenter(full: fullSize, viewport: viewport, level: zoom.level, center: c)
        requestZoomRender()
    }

    /// Scroll the photo with the hand: `d` is how far the content moved, in device pixels.
    func zoomPan(by d: CGSize) {
        guard zoomed, fullSize.width > 0, fullSize.height > 0 else { return }
        setCenter(CGPoint(x: zoom.center.x - d.width / zoom.level / fullSize.width,
                          y: zoom.center.y - d.height / zoom.level / fullSize.height))
    }

    func scheduleZoomRender(debounce: Bool) {
        zoomDebounce?.cancel()
        guard debounce else { requestZoomRender(); return }
        zoomDebounce = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            self?.requestZoomRender()
        }
    }
}

// MARK: - Input

/// Pinch, two-finger scroll, ⌘-scroll and smart zoom over the photo area. It only claims scroll and
/// magnify events (see `hitTest`), so clicks, drags and hover reach the views beneath.
struct ZoomInput: NSViewRepresentable {
    let model: DevelopModel

    func makeNSView(context: Context) -> ZoomInputNSView {
        let v = ZoomInputNSView()
        v.model = model
        return v
    }

    func updateNSView(_ v: ZoomInputNSView, context: Context) { v.model = model }
}

final class ZoomInputNSView: NSView {
    weak var model: DevelopModel?

    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        switch NSApp.currentEvent?.type {
        case .scrollWheel, .magnify, .smartMagnify: return super.hitTest(point)
        default: return nil
        }
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        reportSize()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        reportSize()
    }

    private func reportSize() {
        let size = bounds.size, scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        guard size.width > 0, size.height > 0 else { return }
        Task { @MainActor [weak self] in self?.model?.setViewport(points: size, backing: scale) }
    }

    /// The pointer as device pixels from the centre of the photo area.
    private func anchor(_ e: NSEvent) -> CGSize {
        let p = convert(e.locationInWindow, from: nil)
        let scale = window?.backingScaleFactor ?? 2
        return CGSize(width: (p.x - bounds.midX) * scale, height: (p.y - bounds.midY) * scale)
    }

    override func magnify(with e: NSEvent) {
        MainActor.assumeIsolated { model?.zoomBy(1 + e.magnification, anchor: anchor(e)) }
    }

    override func smartMagnify(with e: NSEvent) {
        MainActor.assumeIsolated { model?.smartZoom(anchor: anchor(e)) }
    }

    override func scrollWheel(with e: NSEvent) {
        MainActor.assumeIsolated {
            guard let model else { return }
            if e.modifierFlags.contains(.command) || e.modifierFlags.contains(.control) {
                // A mouse wheel ticks in lines, a trackpad in points.
                let gain: CGFloat = e.hasPreciseScrollingDeltas ? 0.01 : 0.08
                model.zoomBy(exp(e.scrollingDeltaY * gain), anchor: anchor(e))
            } else if model.zoomed {
                let scale = window?.backingScaleFactor ?? 2
                model.zoomPan(by: CGSize(width: e.scrollingDeltaX * scale, height: e.scrollingDeltaY * scale))
            } else {
                nextResponder?.scrollWheel(with: e)
            }
        }
    }
}

/// The level in the photo bar: "Fit" or a percentage, with the levels in a menu.
struct ZoomPill: View {
    @ObservedObject var model: DevelopModel
    @ObservedObject var zoom: ZoomState

    private var label: String { model.zoomed ? "\(Int((zoom.level * 100).rounded()))%" : "Fit" }

    var body: some View {
        Menu {
            Button("Fit") { model.zoomTo(nil) }
            ForEach(ZoomMath.steps, id: \.self) { level in
                Button("\(Int(level * 100))%") { model.zoomTo(level) }
            }
        } label: {
            Text(label)
                .font(FX.T.value)
                .foregroundStyle(model.zoomed ? FX.C.accent : FX.C.textSecondary)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Zoom (pinch, or ⌘+ ⌘− ⌘0 ⌘1)")
        .accessibilityLabel("Zoom")
        .accessibilityValue(label)
    }
}
