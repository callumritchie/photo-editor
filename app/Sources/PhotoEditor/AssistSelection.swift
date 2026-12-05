// Ask about a selection (Assist v2, stage 4). Drag a box on the photo: the click-to-mask model (SAM)
// snaps it to the object inside (⌥-drag keeps the box as drawn). A popover grows from the selection with
// an "Ask about this…" field and chips; Whole · Part · Detail ([ and ]) picks how much of the object, a
// click inside narrows to the part under the pointer, ⇧-click adds and ⌥-click subtracts. With faces in
// the photo, Face, Eyes and Lips select those directly.
//
// Claude can then answer with a mask on the selection, a mask on everything else, and a crop, shown in
// "Also changes" with their own ticks. The selection's mask image is kept in memory and only saved to the
// catalog on Apply, so a discarded selection leaves nothing behind.

import AppKit
import SwiftUI

struct AssistSelection {
    /// Bounds in fractions of the shown image (the preview Claude sees).
    var viewBox: CGRect
    /// Bounds in fractions of the uncropped frame (masks live there).
    var frameBox: CGRect
    /// SAM's nested masks, whole to detail; empty for a plain box.
    var levels: [GreyRaster] = []
    var level = 0
    /// A named part (Face, Eyes, Lips) rather than SAM's levels.
    var part: String?
    /// Prompts so far (frame fractions; labels 1 include, 0 exclude, 2/3 box corners).
    var prompts: [(point: CGPoint, label: Int32)] = []
    /// The outline, in fractions of the shown image, for drawing.
    var outline: [CGPoint] = []
    /// The raster's id in the preview (temporary until Apply saves it).
    var rasterId: String?

    var plain: Bool { levels.isEmpty }
    var raster: GreyRaster? { levels.isEmpty ? nil : levels[min(level, levels.count - 1)] }
    var label: String {
        if let part { return part }
        if plain { return "Box" }
        return ["Object", "Part", "Detail"][min(level, 2)]
    }
}

/// The box being dragged and whether the popover is open; apart from `DevelopModel` so a drag doesn't
/// re-evaluate the inspector.
@MainActor
final class SelectionLive: ObservableObject {
    /// Fractions of the shown image.
    @Published var draft: CGRect?
    @Published var popoverOpen = false
}

extension DevelopModel {
    // MARK: Gestures

    func selectionDragChanged(start: CGPoint, current: CGPoint) {
        selectionLive.draft = Self.rect(start, current)
        selectionLive.popoverOpen = false
    }

    func selectionDragEnded(start: CGPoint, end: CGPoint, plain: Bool) {
        selectionLive.draft = nil
        let r = Self.rect(start, end)
        guard r.width * r.height >= 0.004 else { error = "Select a larger area: drag across what you want to change."; return }
        let frame = frameRect(r)
        var sel = AssistSelection(viewBox: r, frameBox: frame)
        sel.outline = Self.boxOutline(r)
        guard !plain else { setSelection(sel); return }
        guard ModelStore.isReady(ModelStore.sam) else {
            setSelection(sel)
            error = "Using the box as drawn: download the click-to-mask model in Settings › AI to snap to objects."
            return
        }
        sel.prompts = [(CGPoint(x: frame.minX, y: frame.minY), 2), (CGPoint(x: frame.maxX, y: frame.maxY), 3)]
        setSelection(sel)  // the box shows while the object is found
        segmentSelection(level: 0)
    }

    /// A click on the photo. Returns false when it isn't about the selection (the photo zooms instead).
    func selectionClick(at p: CGPoint, add: Bool, subtract: Bool) -> Bool {
        guard var sel = selection, !sel.plain, sel.part == nil else { return false }
        let f = toFrame(p)
        if add || subtract {
            sel.prompts.append((f, add ? 1 : 0))
            selection = sel
            segmentSelection(level: sel.level)
            return true
        }
        guard sel.viewBox.insetBy(dx: -0.01, dy: -0.01).contains(p) else { return false }
        // Narrow to the part under the pointer: a point prompt, keeping the box.
        sel.prompts = sel.prompts.filter { $0.label >= 2 } + [(f, 1)]
        selection = sel
        segmentSelection(level: 1)
        return true
    }

    func setSelectionLevel(_ l: Int) {
        guard var sel = selection, !sel.levels.isEmpty else { return }
        sel.level = min(max(l, 0), sel.levels.count - 1)
        sel.part = nil
        selection = sel
        refreshSelectionRaster()
    }

    func clearSelection() {
        selection = nil
        selectionLive.popoverOpen = false
        selectionLive.draft = nil
    }

    /// Face, Eyes or Lips of the people in the photo, from on-device face landmarks.
    func selectPeoplePart(_ part: PeopleParts.Part) {
        guard let preview, var sel = selection else { return }
        let s = settings
        busy = "Finding faces…"
        Task {
            let raster = await Task.detached(priority: .userInitiated) { () -> GreyRaster? in
                guard let img = preview.render(s.withoutGeometry), let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
                return PeopleParts.mask(cg, part)
            }.value
            busy = nil
            guard let raster else { error = "No faces were found in this photo."; return }
            sel.levels = [raster]
            sel.level = 0
            sel.part = part.rawValue
            selection = sel
            refreshSelectionRaster()
        }
    }

    // MARK: Internals

    private static func rect(_ a: CGPoint, _ b: CGPoint) -> CGRect {
        let x0 = min(max(min(a.x, b.x), 0), 1), y0 = min(max(min(a.y, b.y), 0), 1)
        let x1 = min(max(max(a.x, b.x), 0), 1), y1 = min(max(max(a.y, b.y), 0), 1)
        return CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    }

    private static func boxOutline(_ r: CGRect) -> [CGPoint] {
        [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY)]
    }

    /// The frame-fraction bounds of a rectangle on the shown image.
    private func frameRect(_ r: CGRect) -> CGRect {
        let pts = preview?.mapPoints(settings, toFrame: true, Self.boxOutline(r)) ?? Self.boxOutline(r)
        let xs = pts.map(\.x), ys = pts.map(\.y)
        return CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
    }

    private func setSelection(_ sel: AssistSelection) {
        selection = sel
        selectionLive.popoverOpen = true
        if !sel.plain { refreshSelectionRaster() }
    }

    /// Run SAM on the selection's prompts (the photo is encoded once per session).
    private func segmentSelection(level: Int) {
        guard let preview, let prompts = selection?.prompts, !prompts.isEmpty else { return }
        let s = settings
        let existing = objectSelector
        if existing == nil { busy = "Finding the object…" }
        Task {
            let result = await Task.detached(priority: .userInitiated) { () -> (ObjectSelector?, [GreyRaster]) in
                var sel = existing
                if sel == nil, let img = preview.render(s.withoutGeometry), let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                    sel = try? ObjectSelector(cg)
                }
                return (sel, (try? sel?.masks(prompts)) ?? [])
            }.value
            busy = nil
            if objectSelector == nil { objectSelector = result.0 }
            guard var cur = selection, cur.prompts.count == prompts.count else { return }  // superseded
            guard !result.1.isEmpty else { error = "No object was found there; using the box as drawn."; return }
            cur.levels = result.1
            cur.level = min(level, result.1.count - 1)
            cur.part = nil
            selection = cur
            refreshSelectionRaster()
        }
    }

    /// Register the current mask with the preview (a temporary id) and trace its outline for drawing.
    private func refreshSelectionRaster() {
        guard let preview, var sel = selection, let r = sel.raster else { return }
        let id = "assist-selection-\(UUID().uuidString)"
        preview.addRaster(id: id, r)
        sel.rasterId = id
        // Edge pixels of the mask, thinned to at most ~700, mapped from the frame to the shown image.
        var edge: [CGPoint] = []
        let w = r.width, h = r.height
        var minX = 1.0, minY = 1.0, maxX = 0.0, maxY = 0.0
        for y in 1..<(h - 1) {
            for x in 1..<(w - 1) where r.bytes[y * w + x] >= 128 {
                let fx = (Double(x) + 0.5) / Double(w), fy = (Double(y) + 0.5) / Double(h)
                minX = min(minX, fx); maxX = max(maxX, fx); minY = min(minY, fy); maxY = max(maxY, fy)
                if r.bytes[y * w + x - 1] < 128 || r.bytes[y * w + x + 1] < 128 || r.bytes[(y - 1) * w + x] < 128 || r.bytes[(y + 1) * w + x] < 128 {
                    edge.append(CGPoint(x: fx, y: fy))
                }
            }
        }
        let step = max(1, edge.count / 700)
        let thinned = stride(from: 0, to: edge.count, by: step).map { edge[$0] }
        sel.outline = toView(thinned)
        if maxX > minX {
            sel.frameBox = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
            let corners = toView([CGPoint(x: minX, y: minY), CGPoint(x: maxX, y: maxY)])
            sel.viewBox = Self.rect(corners[0], corners[1])
        }
        selection = sel
        if assist.phase == .result { updateAssistPreview() }  // the masks follow the new outline
    }

    // MARK: Request and apply

    /// The selection as Claude sees it: its box on the preview, and its outline drawn on the copy sent.
    var selectionRequest: [String: Any]? {
        guard let sel = selection else { return nil }
        let b = sel.viewBox
        return ["box": ["left": b.minX, "top": b.minY, "right": b.maxX, "bottom": b.maxY], "label": sel.label]
    }

    /// The selection's mask shape: its raster, or a soft ellipse filling the box.
    func selectionShape(rasterId: String? = nil) -> ShapeModel? {
        guard let sel = selection else { return nil }
        if let id = rasterId ?? sel.rasterId, !sel.plain { return .raster(rasterId: id, label: sel.label) }
        let f = sel.frameBox
        return .radial(cx: f.midX, cy: f.midY, rx: f.width / 2, ry: f.height / 2, angle: 0, feather: 0.5)
    }

    /// Masks for the selection's suggestions ("Also changes"), scaled by Amount.
    func selectionMasks(rasterId: String? = nil) -> [MaskModel] {
        guard let p = assist.proposal, let shape = selectionShape(rasterId: rasterId), let sel = selection else { return [] }
        let a = assist.amount
        var out: [MaskModel] = []
        if let local = p.local, !local.isEmpty, !assist.off.contains("mask") {
            out.append(MaskModel(name: "Assist: \(sel.label)", components: [ComponentModel(mode: "add", invert: false, shape: shape)],
                                 adjust: Dictionary(local.map { ($0.key, $0.to * a) }, uniquingKeysWith: { $1 })))
        }
        if let inv = p.inverse, !inv.isEmpty, !assist.off.contains("maskInverse") {
            out.append(MaskModel(name: "Assist: around \(sel.label.lowercased())", components: [ComponentModel(mode: "add", invert: true, shape: shape)],
                                 adjust: Dictionary(inv.map { ($0.key, $0.to * a) }, uniquingKeysWith: { $1 })))
        }
        return out
    }

    /// The suggested crop in frame fractions (composed with the photo's crop), when it's on.
    var proposedCrop: CropRect? {
        guard let c = assist.proposal?.crop, !assist.off.contains("crop") else { return nil }
        let cur = settings.crop
        let w = cur.right - cur.left, h = cur.bottom - cur.top
        return CropRect(left: cur.left + c.left * w, top: cur.top + c.top * h, right: cur.left + c.right * w, bottom: cur.top + c.bottom * h)
    }

    /// On Apply: save the selection's mask image to the catalog and point the masks at it.
    func savedSelectionRasterId() -> String? {
        guard let preview, let sel = selection, let r = sel.raster else { return nil }
        guard let id = try? core.saveRaster(imageId: item.id, r) else { return nil }
        preview.addRaster(id: id, r)
        return id
    }

    /// Snapshot aid (dev only): PE_ASSIST_SELECT=l,t,r,b (fractions of the shown photo) makes a selection
    /// (PE_ASSIST_SELECT_PLAIN=1 keeps the box).
    func applySelectionEnvIfRequested() {
        let env = ProcessInfo.processInfo.environment
        guard let v = env["PE_ASSIST_SELECT"]?.split(separator: ",").compactMap({ Double($0) }), v.count == 4 else { return }
        selectionDragEnded(start: CGPoint(x: v[0], y: v[1]), end: CGPoint(x: v[2], y: v[3]), plain: env["PE_ASSIST_SELECT_PLAIN"] != nil)
    }
}

// MARK: - Views

/// The box being dragged, the selection's outline and label, the suggested crop, and the popover.
/// Equatable so slider ticks skip it; `live` (the draft box, the popover) is observed by the child, since an
/// Equatable view that observes an object itself misses the object's updates (see `CompareSplitOverlay`).
struct AssistSelectionOverlay: View, Equatable {
    /// Not observed: the overlay redraws for the values below, not for every slider tick.
    let model: DevelopModel
    let version: Int
    let isResult: Bool
    let thinking: Bool
    let crop: SuggestedCrop?
    let live: SelectionLive

    static func == (a: Self, b: Self) -> Bool {
        a.version == b.version && a.isResult == b.isResult && a.thinking == b.thinking && a.crop == b.crop && a.live === b.live
    }

    var body: some View {
        SelectionContent(model: model, isResult: isResult, thinking: thinking, crop: crop, live: live)
    }
}

private struct SelectionContent: View {
    let model: DevelopModel
    let isResult: Bool
    let thinking: Bool
    let crop: SuggestedCrop?
    @ObservedObject var live: SelectionLive
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { g in
            let size = g.size
            ZStack(alignment: .topLeading) {
                if let crop {
                    cropGhost(CGRect(x: crop.left, y: crop.top, width: crop.right - crop.left, height: crop.bottom - crop.top), size)
                }
                if let d = live.draft {
                    Rectangle()
                        .strokeBorder(FX.C.accent, style: StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
                        .background(Rectangle().fill(FX.C.accentSubtle))
                        .frame(width: d.width * size.width, height: d.height * size.height)
                        .offset(x: d.minX * size.width, y: d.minY * size.height)
                }
                if let sel = model.selection, live.draft == nil {
                    // Equatable: redrawn only when the outline changes, not on every slider tick.
                    SelectionOutline(points: sel.outline, box: sel.viewBox, plain: sel.plain, size: size)
                        .equatable()
                        .opacity(isResult ? 0.45 : 1)
                    label(sel).offset(x: sel.viewBox.minX * size.width, y: max(0, sel.viewBox.minY * size.height - 24))
                    if live.popoverOpen && !thinking {
                        SelectionPopover(model: model, sel: sel, live: live)
                            .modifier(PopoverPlacement(box: sel.viewBox, size: size, reduceMotion: reduceMotion))
                    }
                }
            }
            .allowsHitTesting(live.popoverOpen)
        }
    }

    private func label(_ sel: AssistSelection) -> some View {
        Text(sel.label)
            .font(FX.T.caption.weight(.semibold))
            .foregroundStyle(FX.C.textOnAccent)
            .padding(.horizontal, 8).frame(height: 20)
            .background(RoundedRectangle(cornerRadius: FX.R.xs).fill(FX.C.accent))
            .allowsHitTesting(false)
    }

    private func cropGhost(_ r: CGRect, _ size: CGSize) -> some View {
        let rect = CGRect(x: r.minX * size.width, y: r.minY * size.height, width: r.width * size.width, height: r.height * size.height)
        return ZStack(alignment: .topLeading) {
            Path { p in p.addRect(CGRect(origin: .zero, size: size)); p.addRect(rect) }
                .fill(FX.C.cropScrim, style: FillStyle(eoFill: true))
            Path(rect).stroke(FX.C.onPhotoLine, style: StrokeStyle(lineWidth: 1.5, dash: [8, 5]))
        }
        .allowsHitTesting(false)
        .transition(.opacity)
    }
}

/// The selection's outline: dots along an object's edge, or a dashed box.
private struct SelectionOutline: View, Equatable {
    let points: [CGPoint]
    let box: CGRect
    let plain: Bool
    let size: CGSize

    static func == (a: Self, b: Self) -> Bool {
        a.box == b.box && a.plain == b.plain && a.size == b.size && a.points.count == b.points.count
            && a.points.first == b.points.first && a.points.last == b.points.last
    }

    var body: some View {
        Canvas { ctx, _ in
            if plain {
                let r = CGRect(x: box.minX * size.width, y: box.minY * size.height, width: box.width * size.width, height: box.height * size.height)
                ctx.stroke(Path(r), with: .color(FX.C.textOnAccent), lineWidth: 3)
                ctx.stroke(Path(r), with: .color(FX.C.accent), style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
            } else {
                // Two passes (dark ring, then amber) as single paths: two fills instead of 1,400.
                var ring = Path(), dot = Path()
                for p in points {
                    let c = CGRect(x: p.x * size.width - 1.5, y: p.y * size.height - 1.5, width: 3, height: 3)
                    ring.addEllipse(in: c.insetBy(dx: -0.75, dy: -0.75))
                    dot.addEllipse(in: c)
                }
                ctx.fill(ring, with: .color(FX.C.textOnAccent))
                ctx.fill(dot, with: .color(FX.C.accent))
            }
        }
        .frame(width: size.width, height: size.height)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Beside the selection on the side with room (else under it); it grows from that edge.
private struct PopoverPlacement: ViewModifier {
    let box: CGRect
    let size: CGSize
    let reduceMotion: Bool
    @State private var shown = false
    private let width: CGFloat = 300

    func body(content: Content) -> some View {
        // The side with room; if neither has all of it, the roomier side, kept inside the photo.
        let rightRoom = (1 - box.maxX) * size.width, leftRoom = box.minX * size.width
        let right = rightRoom >= width + 16 || (leftRoom < width + 16 && rightRoom >= leftRoom)
        let left = !right
        let x: CGFloat = right ? min(box.maxX * size.width + 12, size.width - width - 8)
            : max(box.minX * size.width - 12 - width, 8)
        let y: CGFloat = min(box.minY * size.height, size.height - 220)
        let anchor = UnitPoint(x: left ? 1 : 0, y: 0)
        return content
            .frame(width: width)
            .scaleEffect(shown || reduceMotion ? 1 : 0.96, anchor: anchor)
            .opacity(shown ? 1 : 0)
            .offset(x: x, y: max(8, y))
            .onAppear {
                withAnimation(reduceMotion ? .easeOut(duration: 0.15) : .timingCurve(0.23, 1, 0.32, 1, duration: 0.16)) { shown = true }
            }
    }
}

/// "Ask about this…", how much of it, and starting chips.
private struct SelectionPopover: View {
    let model: DevelopModel
    /// Passed in (not read from the model) so the popover updates when the object is found or narrowed.
    let sel: AssistSelection?
    @ObservedObject var live: SelectionLive
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "sparkle").font(.system(size: 12)).foregroundStyle(FX.C.accent)
                TextField("Ask about this…", text: $text)
                    .textFieldStyle(.plain).font(FX.T.body)
                    .focused($focused)
                    .onSubmit { ask(text) }
                    .onExitCommand { live.popoverOpen = false }
                    .accessibilityLabel("Ask Claude about the selection")
                Text("↩").font(FX.T.value).foregroundStyle(FX.C.textTertiary)
            }
            .padding(.horizontal, 10).frame(height: 32)
            .background(Capsule().fill(FX.C.glassControl))
            .overlay(Capsule().strokeBorder(FX.C.accent.opacity(0.6)))
            if let sel, !sel.plain, sel.levels.count > 1 || sel.part != nil {
                HStack(spacing: 2) {
                    ForEach(0..<min(3, sel.levels.count), id: \.self) { i in
                        let on = sel.part == nil && sel.level == i
                        Button(["Whole", "Part", "Detail"][i]) { model.setSelectionLevel(i) }
                            .buttonStyle(SegmentStyle(on: on))
                            .help(["The whole object", "A part of it", "A small detail"][i] + " ([ narrows, ] widens)")
                    }
                }
                .padding(2)
                .background(Capsule().fill(FX.C.glassControl))
            }
            if (model.item.analysis?.faces ?? 0) > 0 {
                ChipFlow(spacing: 4) {
                    ForEach([PeopleParts.Part.face, .eyes, .lips], id: \.rawValue) { part in
                        PromptChip(part.rawValue) { model.selectPeoplePart(part) }
                            .demoAnchor("sel.\(part.rawValue)")
                    }
                }
            }
            ChipFlow {
                ForEach(["Make this the focus", "Centre the crop on this", "Brighten this"], id: \.self) { c in
                    PromptChip(c) { ask(c) }
                        .demoAnchor("sel.\(c)")
                }
            }
            HStack(spacing: 6) {
                Text(sel?.plain == false ? "Click inside for a part · ⇧ add · ⌥ subtract" : "Using the box as drawn")
                    .font(FX.T.caption).foregroundStyle(FX.C.textSecondary)
                Spacer(minLength: 0)
                Text("esc").font(FX.T.value).foregroundStyle(FX.C.textTertiary)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: FX.R.md).fill(FX.C.surface4))
        .overlay(RoundedRectangle(cornerRadius: FX.R.md).strokeBorder(FX.C.glassEdge))
        .shadow(color: FX.C.photoShadow, radius: 12, y: 8)
        .onAppear { focused = true }
    }

    private func ask(_ t: String) {
        let prompt = t.trimmingCharacters(in: .whitespaces)
        guard !prompt.isEmpty else { return }
        live.popoverOpen = false
        model.ask(prompt)
    }
}

private struct SegmentStyle: ButtonStyle {
    let on: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(FX.T.caption.weight(.medium))
            .foregroundStyle(on ? FX.C.suggestion : FX.C.textSecondary)
            .frame(maxWidth: .infinity).frame(height: 22)
            .background(Capsule().fill(on ? FX.C.accentSubtle : .clear))
            .contentShape(Capsule())
    }
}
