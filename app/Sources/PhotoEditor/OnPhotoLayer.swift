// On-photo tools: the layer over the shown photo (clipping overlay, pointer surface, magnifier and HUD).

import AppKit
import SwiftUI

/// Everything the on-photo tools draw over the shown image. Lay it out exactly over that image.
struct OnPhotoOverlay: View {
    /// Not observed: a slider tick must not redraw the overlay (drag perf budget). What the overlay
    /// shows comes in as values, plus the high-frequency `OnPhotoState`.
    let model: DevelopModel
    let tool: OnPhotoTool
    let showClipping: Bool
    @ObservedObject private var live: OnPhotoState
    let image: NSImage
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(model: DevelopModel, image: NSImage) {
        self.model = model
        tool = model.tool
        showClipping = model.showClipping && model.clippingAligned
        _live = ObservedObject(wrappedValue: model.onPhoto)
        self.image = image
    }

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .topLeading) {
                // Clipping is a toggle: it appears and disappears instantly.
                if showClipping, let clip = live.analysis?.clipping {
                    Image(decorative: clip, scale: 1)
                        .resizable()
                        .interpolation(.none)
                        .frame(width: g.size.width, height: g.size.height)
                        .allowsHitTesting(false)
                }
                OnPhotoSurface(model: model, tool: tool)
                    .frame(width: g.size.width, height: g.size.height)
                    .accessibilityLabel("Photo")
                    .accessibilityHint(tool == .whiteBalance ? "Click something that should be neutral grey"
                                       : tool == .targeted ? "Drag up or down on a colour or tone" : "")
                if tool == .whiteBalance, live.hud == nil, let p = live.hoverPoint {
                    WhiteBalanceMagnifier(model: model, image: image, point: p, size: g.size)
                        .allowsHitTesting(false)
                }
                if let hud = live.hud {
                    // Flip to the left of the press when a full-width HUD would not fit on the right.
                    let flip = hud.anchor.x > g.size.width - (HUDChip.maxWidth + 40)
                    HUDChip(hud: hud)
                        .fixedSize()
                        .frame(width: g.size.width, height: g.size.height, alignment: flip ? .topTrailing : .topLeading)
                        .offset(x: flip ? -(g.size.width - hud.anchor.x + 16) : hud.anchor.x + 16,
                                y: hud.anchor.y < 48 ? hud.anchor.y + 20 : hud.anchor.y - 40)
                        .allowsHitTesting(false)
                        // Appears instantly on the press; leaves with a short fade so it does not blink.
                        .transition(.asymmetric(insertion: .identity, removal: .opacity))
                }
            }
            .animation(reduceMotion ? nil : FX.M.hudExit, value: live.hud == nil)
        }
    }
}

/// The on-photo HUD (design system: solid bg-surface-4 float, never glass over the photo).
struct HUDChip: View {
    let hud: OnPhotoHUD
    /// Widest a HUD gets: a long hint wraps under the title instead of running off a narrow photo.
    static let maxWidth: CGFloat = 300

    /// Long content (a warning's advice) goes on two lines; short chips stay on one.
    private var stacked: Bool { hud.title.count + hud.value.count + hud.hint.count > 48 }

    var body: some View {
        Group {
            if stacked {
                VStack(alignment: .leading, spacing: 3) {
                    titleRow
                    // A fixed width, so the chip measures the wrapped height (a max width measures one line).
                    hint.frame(width: Self.maxWidth - 20, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                }
            } else {
                HStack(spacing: 8) { titleRow; hint }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: FX.R.md).fill(FX.C.surface4))
        .overlay(RoundedRectangle(cornerRadius: FX.R.md).strokeBorder(FX.C.glassControl))
        .shadow(color: FX.C.photoShadow, radius: 12, y: 8)
        .accessibilityElement(children: .combine)
    }

    private var titleRow: some View {
        HStack(spacing: 8) {
            if hud.kind == .warning {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(FX.C.warning).font(.system(size: 11))
            }
            Text(hud.title).font(.system(size: 12, weight: .semibold)).foregroundStyle(FX.C.textPrimary)
            if !hud.value.isEmpty { Text(hud.value).font(FX.T.value).foregroundStyle(FX.C.textPrimary) }
        }
    }

    @ViewBuilder private var hint: some View {
        if !hud.hint.isEmpty { Text(hud.hint).font(FX.T.caption).foregroundStyle(FX.C.textSecondary) }
    }
}

/// 8x magnifier above the white-balance picker, with the averaged area marked. The ring turns warning
/// yellow where the core cannot use the area (clipped or too dark), before you click.
struct WhiteBalanceMagnifier: View {
    let model: DevelopModel
    let image: NSImage
    let point: CGPoint
    let size: CGSize
    private let d: CGFloat = 112
    private let zoom: CGFloat = 8

    var body: some View {
        let usable = model.wbHover != nil
        let ring = usable ? FX.C.textPrimary : FX.C.warning
        // The core averages 5x5 preview pixels around the point.
        let px = size.width / max(1, image.size.width) * zoom
        let mark = max(8, 5 * px)
        let above = point.y * size.height > d + 40
        VStack(spacing: 6) {
            ZStack {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.none)
                    .frame(width: size.width * zoom, height: size.height * zoom)
                    .offset(x: d / 2 - point.x * size.width * zoom + size.width * zoom / 2 - d / 2,
                            y: d / 2 - point.y * size.height * zoom + size.height * zoom / 2 - d / 2)
                    .frame(width: d, height: d)
                    .clipShape(Circle())
                Rectangle().strokeBorder(ring, lineWidth: 1.5).frame(width: mark, height: mark)
            }
            .overlay(Circle().strokeBorder(ring.opacity(usable ? 0.35 : 1), lineWidth: usable ? 1 : 2))
            .shadow(color: FX.C.photoShadow, radius: 12, y: 8)
            Text(model.wbHover.map { DevelopModel.wbText($0.temperature, $0.tint) } ?? "Clipped or too dark")
                .font(FX.T.value)
                .foregroundStyle(FX.C.textPrimary)
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(Capsule().fill(FX.C.surface4))
        }
        .fixedSize()
        .position(x: point.x * size.width, y: point.y * size.height + (above ? -(d / 2 + 28) : d / 2 + 40))
    }
}

// MARK: - Pointer surface

/// AppKit view for the tools: hover, press, drag deltas (with the cursor hidden and held still during a
/// targeted drag, like a scrubby slider), Option for fine control and Esc to cancel. With no tool active
/// it lets clicks through to the layers below (click to zoom, panning) and only tracks hover.
struct OnPhotoSurface: NSViewRepresentable {
    let model: DevelopModel
    let tool: OnPhotoTool

    func makeNSView(context: Context) -> OnPhotoNSView {
        let v = OnPhotoNSView()
        v.model = model
        return v
    }

    func updateNSView(_ v: OnPhotoNSView, context: Context) {
        v.model = model
        v.tool = tool
    }

    static func dismantleNSView(_ v: OnPhotoNSView, coordinator: ()) { v.endGesture() }
}

final class OnPhotoNSView: NSView {
    weak var model: DevelopModel?
    var tool: OnPhotoTool = .none {
        didSet { if tool != oldValue { window?.invalidateCursorRects(for: self); cursor?.set() } }
    }
    private var tracking: NSTrackingArea?
    private var pressed = false
    private var cursorHeld = false
    private var keyMonitor: Any?

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { tool == .none ? nil : super.hitTest(point) }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let t = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .cursorUpdate,
                                                      .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(t)
        tracking = t
    }

    private var cursor: NSCursor? {
        switch tool {
        case .whiteBalance: return .fxEyedropper
        case .targeted: return .fxTarget
        case .none: return nil
        }
    }

    override func resetCursorRects() {
        if let cursor { addCursorRect(bounds, cursor: cursor) }
    }

    override func cursorUpdate(with event: NSEvent) {
        if let cursor { cursor.set() } else { super.cursorUpdate(with: event) }
    }

    private func local(_ e: NSEvent) -> CGPoint { convert(e.locationInWindow, from: nil) }

    private func fraction(_ p: CGPoint) -> CGPoint {
        CGPoint(x: min(1, max(0, p.x / max(1, bounds.width))), y: min(1, max(0, p.y / max(1, bounds.height))))
    }

    override func mouseMoved(with e: NSEvent) {
        guard !pressed else { return }
        MainActor.assumeIsolated { model?.hoverOnPhoto(fraction(local(e))) }
    }

    override func mouseExited(with e: NSEvent) {
        guard !pressed else { return }
        MainActor.assumeIsolated { model?.hoverOnPhoto(nil) }
    }

    override func mouseDown(with e: NSEvent) {
        guard tool != .none else { return super.mouseDown(with: e) }
        pressed = true
        let p = local(e)
        MainActor.assumeIsolated {
            model?.pressOnPhoto(fraction(p), at: p, option: e.modifierFlags.contains(.option))
            if model?.targetDrag != nil { holdCursor() }
        }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] ev in
            guard ev.keyCode == 53 else { return ev }  // Esc
            self?.cancelGesture()
            return nil
        }
    }

    override func mouseDragged(with e: NSEvent) {
        guard pressed else { return }
        // deltaY is positive downwards; up means more.
        MainActor.assumeIsolated { model?.dragOnPhoto(-Double(e.deltaY), fine: e.modifierFlags.contains(.option)) }
    }

    override func mouseUp(with e: NSEvent) {
        guard pressed else { return }
        endGesture()
        MainActor.assumeIsolated { model?.releaseOnPhoto() }
    }

    private func cancelGesture() {
        endGesture()
        MainActor.assumeIsolated { model?.cancelOnPhoto() }
    }

    /// Hide the cursor and stop it moving, so a long drag never runs out of screen; it reappears where
    /// the press was.
    private func holdCursor() {
        guard !cursorHeld else { return }
        CGAssociateMouseAndMouseCursorPosition(0)
        NSCursor.hide()
        cursorHeld = true
    }

    func endGesture() {
        pressed = false
        if cursorHeld {
            CGAssociateMouseAndMouseCursorPosition(1)
            NSCursor.unhide()
            cursorHeld = false
        }
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil { endGesture() }
        super.viewWillMove(toWindow: newWindow)
    }
}
