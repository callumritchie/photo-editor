import SwiftUI

enum MaskKind: String, CaseIterable, Identifiable {
    case linear = "Linear Gradient", radial = "Radial Gradient", brush = "Brush"
    case luminance = "Luminance Range", color = "Colour Range", subject = "Select Subject", sky = "Select Sky"
    case object = "Select Object", depth = "Depth Range", face = "Face", eyes = "Eyes", lips = "Lips"
    var id: String { rawValue }
}

struct ObjectPoint: Hashable {
    let point: CGPoint
    let include: Bool
}

// MARK: - Model actions

extension DevelopModel {
    private func editMasks(_ label: String, commitNow: Bool = true, _ f: (inout [MaskModel]) -> Void) {
        var m = settings.masks
        f(&m)
        settings.masks = m
        requestRender()
        if commitNow { commit(label: label) }
    }

    /// Shape for a new component of `kind` (subject / sky are made asynchronously).
    private func shape(for kind: MaskKind) -> ShapeModel? {
        switch kind {
        case .linear: return .linear(x0: 0.5, y0: 0.05, x1: 0.5, y1: 0.5)
        case .radial: return .radial(cx: 0.5, cy: 0.5, rx: 0.25, ry: 0.25, angle: 0, feather: 0.5)
        case .brush: return .brush(strokes: [])
        case .luminance: return .luminance(lo: 0.6, hi: 1, smoothness: 0.5)
        case .color: return .color(colors: [], tolerance: 40)
        case .subject, .sky, .object, .depth, .face, .eyes, .lips: return nil
        }
    }

    /// Add a new mask, or (with `to`) a component of `mode` to an existing mask.
    func addMask(_ kind: MaskKind, to index: Int? = nil, mode: String = "add") {
        if let s = shape(for: kind) {
            insert(ComponentModel(mode: mode, invert: false, shape: s), kind: kind, to: index)
            return
        }
        guard let preview else { return }
        switch kind {
        case .depth: addDepthMask(to: index, mode: mode); return
        case .object: addObjectMask(to: index, mode: mode); return
        case .face, .eyes, .lips: addPeopleMask(kind, to: index, mode: mode); return
        default: break
        }
        busy = kind == .subject ? "Finding the subject…" : "Finding the sky…"
        let s = settings
        Task {
            let raster = await Task.detached(priority: .userInitiated) {
                kind == .subject ? preview.selectSubject(s) : preview.selectSky()
            }.value
            busy = nil
            guard let raster else {
                error = kind == .subject ? "No subject was found in this photo." : "No sky was found in this photo."
                return
            }
            do {
                let id = try core.saveRaster(imageId: item.id, raster)
                preview.addRaster(id: id, raster)
                insert(ComponentModel(mode: mode, invert: false,
                                      shape: .raster(rasterId: id, label: kind == .subject ? "Subject" : "Sky")),
                       kind: kind, to: index)
            } catch { self.error = error.localizedDescription }
        }
    }

    // MARK: AI masks

    private func saveAndInsert(_ raster: GreyRaster, label: String, kind: MaskKind, to index: Int?, mode: String) {
        guard let preview else { return }
        do {
            let id = try core.saveRaster(imageId: item.id, raster)
            preview.addRaster(id: id, raster)
            insert(ComponentModel(mode: mode, invert: false, shape: .raster(rasterId: id, label: label)), kind: kind, to: index)
        } catch { self.error = error.localizedDescription }
    }

    /// Replace the selected raster component's pixels (Select Object points, Depth band), one history step.
    func replaceRaster(_ raster: GreyRaster, label: String, history: String) {
        guard let preview else { return }
        do {
            let id = try core.saveRaster(imageId: item.id, raster)
            preview.addRaster(id: id, raster)
            updateShape(commitNow: false) { $0 = .raster(rasterId: id, label: label) }
            commit(label: history)
        } catch { self.error = error.localizedDescription }
    }

    private func addPeopleMask(_ kind: MaskKind, to index: Int?, mode: String) {
        guard let preview else { return }
        let part: PeopleParts.Part = kind == .face ? .face : kind == .eyes ? .eyes : .lips
        busy = "Finding faces…"
        let s = settings
        Task {
            let raster = await Task.detached(priority: .userInitiated) { () -> GreyRaster? in
                guard let img = preview.render(s.withoutGeometry), let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
                return PeopleParts.mask(cg, part)
            }.value
            busy = nil
            guard let raster else { error = "No faces were found in this photo."; return }
            saveAndInsert(raster, label: part.rawValue, kind: kind, to: index, mode: mode)
        }
    }

    private func addDepthMask(to index: Int?, mode: String) {
        guard let preview else { return }
        guard ModelStore.isReady(ModelStore.depth) else {
            error = "Depth Range needs the Depth model (50 MB). Download it in Settings › AI › On-device models."
            return
        }
        busy = "Measuring depth…"
        let s = settings
        Task {
            let result = await Task.detached(priority: .userInitiated) { () -> Result<DepthMap, Error> in
                guard let img = preview.render(s.withoutGeometry), let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil)
                else { return .failure(CoreError.message("couldn't render the photo")) }
                return Result { try DepthMap.estimate(cg) }
            }.value
            busy = nil
            switch result {
            case .success(let map):
                depthMap = map
                saveAndInsert(map.band(near: 0.5, far: 1), label: Self.depthLabel(0.5, 1), kind: .depth, to: index, mode: mode)
            case .failure(let e): error = "Depth couldn't be measured: \(e.localizedDescription)"
            }
        }
    }

    nonisolated static func depthLabel(_ a: Double, _ b: Double) -> String { "Depth \(Int((a * 100).rounded()))–\(Int((b * 100).rounded()))%" }

    /// The band of a depth label ("Depth 50–100%"), as fractions.
    nonisolated static func depthBand(_ label: String) -> (Double, Double)? {
        let nums = label.split(whereSeparator: { !$0.isNumber }).compactMap { Double($0) }
        return nums.count == 2 ? (nums[0] / 100, nums[1] / 100) : nil
    }

    /// Move the depth band of the selected Depth Range component (0 = farthest, 1 = nearest).
    func setDepthBand(_ a: Double, _ b: Double) {
        guard let map = depthMap else {
            error = "Add the Depth Range again to change it: depth is measured once per editing session."
            return
        }
        replaceRaster(map.band(near: a, far: b), label: Self.depthLabel(a, b), history: "Depth Range")
    }

    private func addObjectMask(to index: Int?, mode: String) {
        guard let preview else { return }
        guard ModelStore.isReady(ModelStore.sam) else {
            error = "Select Object needs the click-to-mask model (94 MB). Download it in Settings › AI › On-device models."
            return
        }
        busy = "Preparing click-to-mask…"
        let s = settings
        Task {
            let result = await Task.detached(priority: .userInitiated) { () -> Result<ObjectSelector, Error> in
                guard let img = preview.render(s.withoutGeometry), let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil)
                else { return .failure(CoreError.message("couldn't render the photo")) }
                return Result { try ObjectSelector(cg) }
            }.value
            busy = nil
            switch result {
            case .success(let sel):
                objectSelector = sel
                objectPoints = []
                saveAndInsert(GreyRaster(width: 4, height: 4, bytes: [UInt8](repeating: 0, count: 16)), label: "Object",
                              kind: .object, to: index, mode: mode)
                placingPoints = true
                // PE_OBJECT_POINTS="x,y[;x,y]" (view fractions): simulated clicks for smoke tests.
                if let pts = ProcessInfo.processInfo.environment["PE_OBJECT_POINTS"] {
                    for p in pts.split(separator: ";") {
                        let v = p.split(separator: ",").compactMap { Double($0) }
                        if v.count == 2 { objectClick(CGPoint(x: v[0], y: v[1]), exclude: false) }
                    }
                }
            case .failure(let e): error = "Click-to-mask couldn't start: \(e.localizedDescription)"
            }
        }
    }

    /// A click on the photo while placing points: add (⌥: exclude) and re-segment.
    func objectClick(_ viewPoint: CGPoint, exclude: Bool) {
        guard let sel = objectSelector else { return }
        objectPoints.append(ObjectPoint(point: toFrame(viewPoint), include: !exclude))
        let pts = objectPoints.map { (point: $0.point, include: $0.include) }
        Task {
            let raster = await Task.detached(priority: .userInitiated) { try? sel.mask(pts) }.value
            guard let raster else { return }
            replaceRaster(raster, label: "Object", history: exclude ? "Remove from Object" : "Add to Object")
        }
    }

    // MARK: adaptive presets

    /// Labels of masks that can be recomputed for any photo (an "adaptive" preset carries them).
    nonisolated static func adapts(_ label: String) -> Bool {
        ["Subject", "Sky", "Face", "Eyes", "Lips"].contains(label) || depthBand(label) != nil
    }

    /// Recompute masks whose raster was made for another photo (copied in by a preset, paste or sync):
    /// Subject, Sky, Face, Eyes, Lips and Depth Range are found again in this photo, as one history step.
    /// Select Object can't be (it needs your clicks), so it is reported instead.
    func adaptMasks() {
        guard let preview else { return }
        struct Foreign: Decodable { let rasterId: String; let label: String }
        guard let foreign: [Foreign] = try? core.analysis(["command": "foreignRasters", "imageId": item.id]),
              !foreign.isEmpty else { return }
        let s = settings
        let wantsDepth = foreign.contains { Self.depthBand($0.label) != nil } && ModelStore.isReady(ModelStore.depth)
        busy = "Adapting masks to this photo…"
        Task {
            let made: [(String, String, GreyRaster)] = await Task.detached(priority: .userInitiated) {
                guard let img = preview.render(s.withoutGeometry), let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return [] }
                let depth = wantsDepth ? try? DepthMap.estimate(cg) : nil
                var out: [(String, String, GreyRaster)] = []
                for f in foreign {
                    let r: GreyRaster?
                    switch f.label {
                    case "Subject": r = preview.selectSubject(s)
                    case "Sky": r = preview.selectSky()
                    case "Face": r = PeopleParts.mask(cg, .face)
                    case "Eyes": r = PeopleParts.mask(cg, .eyes)
                    case "Lips": r = PeopleParts.mask(cg, .lips)
                    default:
                        if let (a, b) = DevelopModel.depthBand(f.label), let depth { r = depth.band(near: a, far: b) } else { r = nil }
                    }
                    if let r { out.append((f.rasterId, f.label, r)) }
                }
                return out
            }.value
            busy = nil
            var ids: [String: String] = [:]
            for (old, _, raster) in made {
                guard let id = try? core.saveRaster(imageId: item.id, raster) else { continue }
                preview.addRaster(id: id, raster)
                ids[old] = id
            }
            if !ids.isEmpty {
                var masks = settings.masks
                for m in masks.indices {
                    for c in masks[m].components.indices {
                        if case .raster(let rid, let label) = masks[m].components[c].shape, let new = ids[rid] {
                            masks[m].components[c].shape = .raster(rasterId: new, label: label)
                        }
                    }
                }
                settings.masks = masks
                requestRender()
                commit(label: "Adapt Masks")
            }
            let missed = foreign.count - ids.count
            if missed > 0 {
                error = missed == 1 ? "One mask couldn't be found in this photo (Select Object masks need new clicks)."
                                    : "\(missed) masks couldn't be found in this photo (Select Object masks need new clicks)."
            }
        }
    }

    func clearObjectPoints() {
        objectPoints = []
        replaceRaster(GreyRaster(width: 4, height: 4, bytes: [UInt8](repeating: 0, count: 16)), label: "Object", history: "Clear Object")
    }

    private func insert(_ c: ComponentModel, kind: MaskKind, to index: Int?) {
        var newIndex = 0
        editMasks(index == nil ? "Add \(kind.rawValue)" : "Add to Mask") { masks in
            if let i = index, masks.indices.contains(i) {
                masks[i].components.append(c)
                newIndex = i
            } else {
                masks.append(MaskModel(name: "Mask \(masks.count + 1)", components: [c]))
                newIndex = masks.count - 1
            }
        }
        selectedMask = newIndex
        activeComponent = settings.masks[newIndex].components.count - 1
        pickingColor = kind == .color
    }

    func deleteMask(_ i: Int) {
        editMasks("Delete Mask") { $0.remove(at: i) }
        selectedMask = nil
    }

    func setMask(_ i: Int, label: String, commitNow: Bool = true, _ f: (inout MaskModel) -> Void) {
        editMasks(label, commitNow: commitNow) { masks in
            guard masks.indices.contains(i) else { return }
            f(&masks[i])
        }
    }

    func removeComponent(_ i: Int, _ k: Int) {
        setMask(i, label: "Remove from Mask") { m in
            m.components.remove(at: k)
            if !m.components.isEmpty { m.components[0].mode = "add" }
        }
        if settings.masks[safe: i]?.components.isEmpty ?? false { deleteMask(i) }
        activeComponent = max(0, min(activeComponent, (settings.masks[safe: i]?.components.count ?? 1) - 1))
    }

    /// Update the active component's shape (drags call this live, then commit at the end).
    func updateShape(commitNow: Bool, _ f: (inout ShapeModel) -> Void) {
        guard let i = selectedMask else { return }
        let k = activeComponent
        setMask(i, label: "Edit Mask", commitNow: commitNow) { m in
            guard m.components.indices.contains(k) else { return }
            f(&m.components[k].shape)
        }
    }

    var activeShape: ShapeModel? {
        guard let i = selectedMask, let m = settings.masks[safe: i] else { return nil }
        return m.components[safe: activeComponent]?.shape
    }

    /// View (output) fractions to mask (frame) fractions, and back.
    func toFrame(_ p: CGPoint) -> CGPoint { preview?.mapPoints(settings, toFrame: true, [p]).first ?? p }
    func toView(_ pts: [CGPoint]) -> [CGPoint] { preview?.mapPoints(settings, toFrame: false, pts) ?? pts }

    // Brush painting; points arrive in view fractions.
    func beginStroke(_ viewPoint: CGPoint) {
        let p = toFrame(viewPoint)
        let s = StrokeModel(points: [[p.x, p.y]], size: brushSize, feather: brushFeather, flow: brushFlow, erase: brushErase)
        updateShape(commitNow: false) { shape in
            if case .brush(var strokes) = shape { strokes.append(s); shape = .brush(strokes: strokes) }
        }
    }

    func extendStroke(_ viewPoint: CGPoint) {
        let p = toFrame(viewPoint)
        updateShape(commitNow: false) { shape in
            if case .brush(var strokes) = shape, !strokes.isEmpty {
                let last = strokes[strokes.count - 1].points.last ?? [p.x, p.y]
                // Skip points closer than a quarter of the brush radius.
                if hypot(last[0] - p.x, last[1] - p.y) > brushSize * 0.25 {
                    strokes[strokes.count - 1].points.append([p.x, p.y])
                    shape = .brush(strokes: strokes)
                }
            }
        }
    }

    func pickColor(at viewPoint: CGPoint) {
        let p = toFrame(viewPoint)
        guard let preview, let lab = preview.pickColor(settings, fx: p.x, fy: p.y) else { return }
        updateShape(commitNow: true) { shape in
            if case .color(var colors, let tol) = shape { colors.append(lab); shape = .color(colors: colors, tolerance: tol) }
        }
    }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}

// MARK: - Panel

struct MaskPanel: View {
    @ObservedObject var model: DevelopModel
    private let schema = DevelopSchema.shared

    var body: some View {
        let masks = model.settings.masks
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Menu {
                    ForEach(MaskKind.allCases) { k in Button(k.rawValue) { model.addMask(k) } }
                } label: { Label("Add Mask", systemImage: "plus") }
                    .fixedSize()
                Spacer()
                if model.selectedMask != nil {
                    Button("Done") { model.selectedMask = nil; model.pickingColor = false }
                }
            }
            .controlSize(.small)
            if let b = model.busy {
                HStack { ProgressView().controlSize(.small); Text(b).font(FX.T.caption).foregroundStyle(FX.C.textSecondary) }
            }
            if masks.isEmpty {
                Text("Masks apply adjustments to part of the photo.").font(FX.T.caption).foregroundStyle(FX.C.textSecondary)
            }
            ForEach(Array(masks.enumerated()), id: \.element.id) { i, m in
                HStack {
                    Button { model.setMask(i, label: m.enabled ? "Hide Mask" : "Show Mask") { $0.enabled.toggle() } } label: {
                        Image(systemName: m.enabled ? "eye" : "eye.slash")
                    }
                    .buttonStyle(.plain)
                    Image(systemName: m.components.first?.shape.icon ?? "circle")
                    Text(m.name.isEmpty ? "Mask \(i + 1)" : m.name)
                    Spacer()
                    Button { model.deleteMask(i) } label: { Image(systemName: "trash") }.buttonStyle(.plain)
                }
                .padding(4)
                .background(RoundedRectangle(cornerRadius: 5).fill(model.selectedMask == i ? FX.C.accentSubtle : .clear))
                .contentShape(Rectangle())
                .onTapGesture { model.selectedMask = model.selectedMask == i ? nil : i; model.activeComponent = 0 }
            }
            if let i = model.selectedMask, let m = masks[safe: i] {
                Divider()
                selected(i, m)
            }
        }
    }

    @ViewBuilder private func selected(_ i: Int, _ m: MaskModel) -> some View {
        Toggle("Show overlay", isOn: $model.showOverlay).controlSize(.small)
        ParamSlider(
            spec: ParamSpec(key: "amount", label: "Amount", group: "masks", min: 0, max: 100, step: 1, default: 100, precision: 0),
            value: Binding(get: { m.amount }, set: { v in model.setMask(i, label: "Mask Amount", commitNow: false) { $0.amount = v } }),
            onCommit: { model.commit(label: "Mask Amount") })
        Text("Components").font(.subheadline.bold())
        ForEach(Array(m.components.enumerated()), id: \.offset) { k, c in
            HStack(spacing: 6) {
                Image(systemName: c.shape.icon)
                Text(c.shape.title).lineLimit(1)
                Spacer()
                if k > 0 {
                    Picker("", selection: Binding(get: { c.mode }, set: { v in model.setMask(i, label: "Mask Mode") { $0.components[k].mode = v } })) {
                        Text("Add").tag("add")
                        Text("Subtract").tag("subtract")
                        Text("Intersect").tag("intersect")
                    }
                    .labelsHidden().fixedSize()
                }
                Toggle("Invert", isOn: Binding(get: { c.invert }, set: { v in model.setMask(i, label: "Invert Mask") { $0.components[k].invert = v } }))
                    .toggleStyle(.button)
                Button { model.removeComponent(i, k) } label: { Image(systemName: "minus.circle") }.buttonStyle(.plain)
            }
            .controlSize(.small)
            .padding(3)
            .background(RoundedRectangle(cornerRadius: 4).stroke(model.activeComponent == k ? FX.C.accent : .clear))
            .contentShape(Rectangle())
            .onTapGesture { model.activeComponent = k }
            if model.activeComponent == k { shapeControls(i, k, c.shape) }
        }
        Menu("Add to Mask") {
            ForEach(["add", "subtract", "intersect"], id: \.self) { mode in
                Menu(mode.capitalized) {
                    ForEach(MaskKind.allCases) { kind in Button(kind.rawValue) { model.addMask(kind, to: i, mode: mode) } }
                }
            }
        }
        .controlSize(.small).fixedSize()
        Divider()
        Text("Adjustments").font(.subheadline.bold())
        ForEach(schema.maskParams, id: \.key) { p in
            ParamSlider(spec: p, value: Binding(
                get: { model.settings.number("masks.\(i).adjust.\(p.key)") ?? 0 },
                set: { model.settings.setNumber("masks.\(i).adjust.\(p.key)", $0); model.requestRender() }),
                onCommit: { model.commit(label: "Mask \(p.label)") })
        }
    }

    @ViewBuilder private func shapeControls(_ i: Int, _ k: Int, _ shape: ShapeModel) -> some View {
        let spec = { (label: String, min: Double, max: Double, step: Double, def: Double, prec: Int) in
            ParamSpec(key: label, label: label, group: "masks", min: min, max: max, step: step, default: def, precision: prec)
        }
        switch shape {
        case .radial(_, _, _, _, _, let feather):
            ParamSlider(spec: spec("Feather", 0, 100, 1, 50, 0), value: Binding(
                get: { feather * 100 },
                set: { v in model.updateShape(commitNow: false) { if case .radial(let a, let b, let c, let d, let e, _) = $0 { $0 = .radial(cx: a, cy: b, rx: c, ry: d, angle: e, feather: v / 100) } } }),
                onCommit: { model.commit(label: "Edit Mask") })
        case .luminance(let lo, let hi, let sm):
            ParamSlider(spec: spec("Lowest", 0, 100, 1, 60, 0), value: Binding(
                get: { lo * 100 }, set: { v in model.updateShape(commitNow: false) { $0 = .luminance(lo: v / 100, hi: hi, smoothness: sm) } }),
                onCommit: { model.commit(label: "Edit Mask") })
            ParamSlider(spec: spec("Highest", 0, 100, 1, 100, 0), value: Binding(
                get: { hi * 100 }, set: { v in model.updateShape(commitNow: false) { $0 = .luminance(lo: lo, hi: v / 100, smoothness: sm) } }),
                onCommit: { model.commit(label: "Edit Mask") })
            ParamSlider(spec: spec("Smoothness", 0, 100, 1, 50, 0), value: Binding(
                get: { sm * 100 }, set: { v in model.updateShape(commitNow: false) { $0 = .luminance(lo: lo, hi: hi, smoothness: v / 100) } }),
                onCommit: { model.commit(label: "Edit Mask") })
        case .color(let colors, let tol):
            HStack {
                Toggle(isOn: $model.pickingColor) { Label("Pick Colour", systemImage: "eyedropper") }.toggleStyle(.button)
                Text("\(colors.count) colour\(colors.count == 1 ? "" : "s")").font(FX.T.caption).foregroundStyle(FX.C.textSecondary)
                if !colors.isEmpty {
                    Button("Clear") { model.updateShape(commitNow: true) { $0 = .color(colors: [], tolerance: tol) } }
                }
            }
            .controlSize(.small)
            ParamSlider(spec: spec("Tolerance", 0, 100, 1, 40, 0), value: Binding(
                get: { tol }, set: { v in model.updateShape(commitNow: false) { $0 = .color(colors: colors, tolerance: v) } }),
                onCommit: { model.commit(label: "Edit Mask") })
        case .brush:
            ParamSlider(spec: spec("Size", 0.5, 20, 0.5, 3, 1), value: Binding(get: { model.brushSize * 100 }, set: { model.brushSize = $0 / 100 }), onCommit: {})
            ParamSlider(spec: spec("Feather", 0, 100, 1, 50, 0), value: Binding(get: { model.brushFeather * 100 }, set: { model.brushFeather = $0 / 100 }), onCommit: {})
            ParamSlider(spec: spec("Flow", 1, 100, 1, 100, 0), value: Binding(get: { model.brushFlow * 100 }, set: { model.brushFlow = $0 / 100 }), onCommit: {})
            Toggle("Erase (or hold ⌥)", isOn: $model.brushErase).controlSize(.small)
            Text("Paint on the photo.").font(FX.T.caption).foregroundStyle(FX.C.textSecondary)
        case .linear:
            Text("Drag the two points on the photo: full effect at the first, none at the second.")
                .font(FX.T.caption).foregroundStyle(FX.C.textSecondary)
        case .raster(_, let label):
            if label == "Object" {
                HStack {
                    Toggle(isOn: $model.placingPoints) { Label("Add Points", systemImage: "hand.point.up.left") }.toggleStyle(.button)
                    Text("\(model.objectPoints.count) point\(model.objectPoints.count == 1 ? "" : "s")").font(FX.T.caption).foregroundStyle(FX.C.textSecondary)
                    if !model.objectPoints.isEmpty { Button("Clear") { model.clearObjectPoints() } }
                }
                .controlSize(.small)
                Text("Click the photo to add to the object; ⌥-click to remove.").font(FX.T.caption).foregroundStyle(FX.C.textSecondary)
            } else if let (a, b) = DevelopModel.depthBand(label) {
                DepthBandControl(near: a, far: b, spec: spec) { na, nb in model.setDepthBand(na, nb) }
            } else {
                EmptyView()
            }
        }
    }
}

// MARK: - Canvas

/// Mask overlay and handles, drawn over the uncropped image while a mask is selected.
struct MaskCanvas: View {
    @ObservedObject var model: DevelopModel
    @State private var dragStart: ShapeModel?
    @State private var painting = false

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            ZStack(alignment: .topLeading) {
                if let overlay = model.maskOverlay {
                    Image(nsImage: overlay).resizable().frame(width: size.width, height: size.height).allowsHitTesting(false)
                }
                interaction(size)
                if let shape = model.activeShape { handles(shape, size) }
            }
        }
    }

    private func frac(_ p: CGPoint, _ size: CGSize) -> CGPoint {
        CGPoint(x: min(max(p.x / size.width, 0), 1), y: min(max(p.y / size.height, 0), 1))
    }

    @ViewBuilder private func interaction(_ size: CGSize) -> some View {
        let shape = model.activeShape
        Rectangle().fill(FX.C.hitTarget)
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { g in
                    let p = frac(g.location, size)
                    if model.pickingColor || model.placingPoints { return }
                    if case .brush = shape {
                        if !painting {
                            painting = true
                            if NSEvent.modifierFlags.contains(.option) { model.brushErase = true }
                            model.beginStroke(p)
                        } else {
                            model.extendStroke(p)
                        }
                    }
                }
                .onEnded { g in
                    if model.pickingColor { model.pickColor(at: frac(g.location, size)); return }
                    if model.placingPoints {
                        model.objectClick(frac(g.location, size), exclude: NSEvent.modifierFlags.contains(.option))
                        return
                    }
                    if painting {
                        painting = false
                        model.commit(label: "Brush")
                        if NSEvent.modifierFlags.contains(.option) { model.brushErase = false }
                    }
                })
    }

    @ViewBuilder private func handles(_ shape: ShapeModel, _ size: CGSize) -> some View {
        // Shapes live in mask (frame) fractions; the view shows the output (cropped, straightened).
        let view = { (pts: [CGPoint]) in model.toView(pts).map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) } }
        let frame = { (p: CGPoint) in model.toFrame(p) }
        switch shape {
        case .linear(let x0, let y0, let x1, let y1):
            let v = view([CGPoint(x: x0, y: y0), CGPoint(x: x1, y: y1)])
            Path { p in p.move(to: v[0]); p.addLine(to: v[1]) }
                .stroke(FX.C.onPhotoLine, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                .allowsHitTesting(false)
            handle(v[0], filled: true) { d in
                let f = frame(d)
                model.updateShape(commitNow: false) { if case .linear(_, _, let a, let b) = $0 { $0 = .linear(x0: f.x, y0: f.y, x1: a, y1: b) } }
            }
            handle(v[1], filled: false) { d in
                let f = frame(d)
                model.updateShape(commitNow: false) { if case .linear(let a, let b, _, _) = $0 { $0 = .linear(x0: a, y0: b, x1: f.x, y1: f.y) } }
            }
        case .radial(let cx, let cy, let rx, let ry, let angle, let feather):
            // Centre, end of the first axis, end of the second axis, and a rotation handle beyond the
            // first, in frame fractions (radii are fractions of the frame's width / height).
            let aspect = model.frameAspect
            let a = angle * .pi / 180
            let c = CGPoint(x: cx, y: cy)
            let pa = CGPoint(x: cx + rx * cos(a), y: cy + rx * aspect * sin(a))
            let pb = CGPoint(x: cx - ry / aspect * sin(a), y: cy + ry * cos(a))
            let pr = CGPoint(x: cx + 1.3 * rx * cos(a), y: cy + 1.3 * rx * aspect * sin(a))
            let v = view([c, pa, pb, pr])
            let la = hypot(v[1].x - v[0].x, v[1].y - v[0].y), lb = hypot(v[2].x - v[0].x, v[2].y - v[0].y)
            let rot = atan2(v[1].y - v[0].y, v[1].x - v[0].x)
            Ellipse()
                .stroke(FX.C.onPhotoLine, lineWidth: 1)
                .frame(width: la * 2, height: lb * 2)
                .rotationEffect(.radians(rot))
                .position(v[0])
                .allowsHitTesting(false)
            Path { p in p.move(to: v[1]); p.addLine(to: v[3]) }
                .stroke(FX.C.onPhotoLineSoft, lineWidth: 1)
                .allowsHitTesting(false)
            // Distances in frame pixels (frame height = 1 unit, width = aspect units).
            let px = { (p: CGPoint) in CGPoint(x: (p.x - cx) * aspect, y: p.y - cy) }
            handle(v[0], filled: true) { d in
                let f = frame(d)
                model.updateShape(commitNow: false) { $0 = .radial(cx: f.x, cy: f.y, rx: rx, ry: ry, angle: angle, feather: feather) }
            }
            handle(v[1], filled: false) { d in
                let q = px(frame(d))
                model.updateShape(commitNow: false) { $0 = .radial(cx: cx, cy: cy, rx: max(0.01, hypot(q.x, q.y) / aspect), ry: ry, angle: angle, feather: feather) }
            }
            handle(v[2], filled: false) { d in
                let q = px(frame(d))
                model.updateShape(commitNow: false) { $0 = .radial(cx: cx, cy: cy, rx: rx, ry: max(0.01, hypot(q.x, q.y)), angle: angle, feather: feather) }
            }
            rotationHandle(v[3]) { d in
                let q = px(frame(d))
                let deg = atan2(q.y, q.x) * 180 / .pi
                model.updateShape(commitNow: false) { $0 = .radial(cx: cx, cy: cy, rx: rx, ry: ry, angle: deg, feather: feather) }
            }
        default:
            EmptyView()
        }
    }

    private func rotationHandle(_ at: CGPoint, onDrag: @escaping (CGPoint) -> Void) -> some View {
        GeometryReader { geo in
            Image(systemName: "arrow.triangle.2.circlepath")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 18, height: 18)
                .background(Circle().fill(FX.C.onPhotoDim))
                .position(at)
                .gesture(DragGesture(coordinateSpace: .named("maskCanvas"))
                    .onChanged { g in
                        let s = geo.size
                        onDrag(CGPoint(x: g.location.x / s.width, y: g.location.y / s.height))
                    }
                    .onEnded { _ in model.commit(label: "Rotate Mask") })
                .help("Drag to rotate")
        }
        .coordinateSpace(name: "maskCanvas")
    }

    private func handle(_ at: CGPoint, filled: Bool, onDrag: @escaping (CGPoint) -> Void) -> some View {
        GeometryReader { geo in
            Circle()
                .fill(filled ? FX.C.onPhotoLine : FX.C.onPhotoDim)
                .overlay(Circle().stroke(FX.C.onPhotoLine, lineWidth: 2))
                .frame(width: 14, height: 14)
                .position(at)
                .gesture(DragGesture(coordinateSpace: .named("maskCanvas"))
                    .onChanged { g in
                        let s = geo.size
                        onDrag(CGPoint(x: min(max(g.location.x / s.width, 0), 1), y: min(max(g.location.y / s.height, 0), 1)))
                    }
                    .onEnded { _ in model.commit(label: "Edit Mask") })
        }
        .coordinateSpace(name: "maskCanvas")
    }
}

/// Depth Range: which band of distances the mask covers (0 = farthest, 100 = nearest). The mask is
/// rebuilt when a slider is released.
struct DepthBandControl: View {
    let near: Double
    let far: Double
    let spec: (String, Double, Double, Double, Double, Int) -> ParamSpec
    let onChange: (Double, Double) -> Void
    @State private var lo = 0.0
    @State private var hi = 100.0

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ParamSlider(spec: spec("From (far)", 0, 100, 1, 50, 0), value: $lo, onCommit: { onChange(lo / 100, hi / 100) })
            ParamSlider(spec: spec("To (near)", 0, 100, 1, 100, 0), value: $hi, onCommit: { onChange(lo / 100, hi / 100) })
            Text("0 is the farthest part of the photo, 100 the nearest.").font(FX.T.caption).foregroundStyle(FX.C.textSecondary)
        }
        .onAppear { lo = min(near, far) * 100; hi = max(near, far) * 100 }
        .onChange(of: near) { _, v in lo = min(v, far) * 100 }
        .onChange(of: far) { _, v in hi = max(near, v) * 100 }
    }
}

extension PresetItem {
    /// The preset carries masks that are recomputed for each photo it's applied to.
    var adapts: Bool {
        settings.masks.contains { m in
            m.components.contains { c in
                if case .raster(_, let label) = c.shape { return DevelopModel.adapts(label) }
                return false
            }
        }
    }
}
