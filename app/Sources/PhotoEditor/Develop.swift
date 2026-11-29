import AppKit
import SwiftUI

/// Editing session for one photo: working settings, the committed develop state, and a live preview.
@MainActor
final class DevelopModel: ObservableObject {
    let item: ImageItem
    let core: Core
    private let onCommitted: (Int64) -> Void

    @Published var settings = DevelopSettings()
    @Published private(set) var state: DevelopState?
    @Published private(set) var image: NSImage?
    @Published private(set) var loading = true
    @Published private(set) var lastRenderMs: Int?
    /// Crop tool active: render the whole frame and show the crop overlay.
    // Development aid for UI snapshots: PE_START_CROP=1 opens the crop tool.
    @Published var cropping = ProcessInfo.processInfo.environment["PE_START_CROP"] != nil {
        didSet { if cropping != oldValue { requestRender() } }
    }
    @Published var cropAspect = CropAspect.presets[0]

    // Masking: the selected mask (and component) is edited on the uncropped frame with an overlay.
    @Published var selectedMask: Int? { didSet { if selectedMask != oldValue { requestRender() } } }
    @Published var activeComponent = 0
    @Published var showOverlay = true { didSet { requestRender() } }
    @Published private(set) var maskOverlay: NSImage?
    @Published var brushSize = 0.03
    @Published var brushFeather = 0.5
    @Published var brushFlow = 1.0
    @Published var brushErase = false
    @Published var pickingColor = false
    @Published var busy: String?
    var maskEditing: Bool { selectedMask != nil }

    // 1:1 zoom: centre in fractions of the full-resolution output; viewport in device pixels.
    @Published var zoomed = false
    @Published var zoomCenter = CGPoint(x: 0.5, y: 0.5)
    @Published var zoomImage: NSImage?
    @Published private(set) var fullSize = CGSize.zero
    var viewport = CGSize(width: 1600, height: 1000)
    private var zoomRendering = false
    private var zoomPending = false

    /// Render the visible 1:1 rectangle, coalescing bursts (drags, slider moves).
    func requestZoomRender() {
        guard zoomed, let preview else { return }
        if zoomRendering { zoomPending = true; return }
        zoomRendering = true
        let s = settings
        let vp = viewport
        let centre = zoomCenter
        Task {
            let (size, img, rect) = await Task.detached(priority: .userInitiated) { () -> (CGSize, NSImage?, CGRect) in
                let full = preview.outputSize(s)
                let w = min(vp.width.rounded(), full.width), h = min(vp.height.rounded(), full.height)
                let x = min(max(centre.x * full.width - w / 2, 0), full.width - w).rounded()
                let y = min(max(centre.y * full.height - h / 2, 0), full.height - h).rounded()
                let r = CGRect(x: x, y: y, width: w, height: h)
                return (full, preview.renderRegion(s, r), r)
            }.value
            fullSize = size
            // Keep the centre where the rectangle actually is (after clamping at the edges).
            if size.width > 0, size.height > 0, !zoomPending {
                zoomCenter = CGPoint(x: rect.midX / size.width, y: rect.midY / size.height)
            }
            if let img { zoomImage = img }
            zoomRendering = false
            if zoomPending { zoomPending = false; requestZoomRender() }
        }
    }
    @Published var error: String?

    /// Settings shown instead of the photo's own while hovering a preset.
    private var presetPreview: DevelopSettings?
    private(set) var preview: PreviewImage?
    private var rendering = false
    private var pending = false

    var asShotTemperature: Double { preview?.asShotTemperature ?? 5500 }
    var asShotTint: Double { preview?.asShotTint ?? 0 }
    /// Width / height of the corrected (oriented, uncropped) frame.
    var frameAspect: Double {
        guard let p = preview else { return 1.5 }
        let swap = (5...8).contains(item.orientation) && settings.value[["applyOrientation"][...]] != .bool(false)
        return swap ? Double(p.height) / Double(p.width) : Double(p.width) / Double(p.height)
    }

    /// Straighten: set the angle and re-fit the crop to the largest rectangle inside the rotated frame.
    func setAngle(_ angle: Double) {
        settings.cropAngle = angle
        let k = straightenFit(aspect: frameAspect, angle: angle)
        let m = (1 - k) / 2
        settings.crop = CropRect(left: m, top: m, right: 1 - m, bottom: 1 - m)
        requestRender()
    }

    func applyAspect(_ a: CropAspect) {
        cropAspect = a
        guard let r = a.ratio else { return }
        settings.crop = fitAspect(settings.crop, aspect: r == 0 ? frameAspect : r, frameAspect: frameAspect)
        commit(label: "Crop")
    }

    /// Raw (scene-referred) rather than an already-rendered JPEG.
    var isRaw: Bool { !["jpg", "jpeg"].contains((item.path as NSString).pathExtension.lowercased()) }

    init(item: ImageItem, core: Core, onCommitted: @escaping (Int64) -> Void) {
        self.item = item
        self.core = core
        self.onCommitted = onCommitted
        do {
            let st = try core.developState(item.id)
            state = st
            settings = st.settings
        } catch { self.error = error.localizedDescription }
    }

    /// Decode the photo once for interactive editing, then render.
    func load() async {
        let path = item.path
        preview = await Task.detached(priority: .userInitiated) { PreviewImage(path: path, longEdge: 2048) }.value
        preview?.attachRasters(core: core, imageId: item.id)
        loading = false
        // Development aids for UI snapshots: PE_SELECT_MASK=<index>, PE_ADD_MASK=subject|sky|radial|...
        let env = ProcessInfo.processInfo.environment
        if let i = Int(env["PE_SELECT_MASK"] ?? ""), settings.masks.indices.contains(i) { selectedMask = i }
        // PE_START_ZOOM="x,y" (fractions of the photo): open zoomed to 1:1 there.
        if let z = env["PE_START_ZOOM"]?.split(separator: ",").compactMap({ Double($0) }), z.count == 2 {
            setZoom(true, at: CGPoint(x: z[0], y: z[1]))
        }
        if let k = env["PE_ADD_MASK"], let kind = MaskKind.allCases.first(where: { $0.rawValue.lowercased().contains(k) }) {
            addMask(kind)
        }
        requestRender()
    }

    /// Re-render with the current working settings, coalescing bursts of slider changes.
    func requestRender() {
        guard let preview else { return }
        if rendering { pending = true; return }
        rendering = true
        var s = presetPreview ?? settings
        if cropping { s.crop = .full }
        let overlayIndex = (maskEditing && showOverlay) ? selectedMask : nil
        Task {
            let t0 = Date()
            let (img, overlay) = await Task.detached(priority: .userInitiated) {
                (preview.render(s), overlayIndex.flatMap { preview.maskOverlay(s, index: $0) })
            }.value
            lastRenderMs = Int(Date().timeIntervalSince(t0) * 1000)
            if let img { image = img }
            maskOverlay = overlay
            if zoomed { requestZoomRender() }
            rendering = false
            if pending { pending = false; requestRender() }
        }
    }

    /// Perf harness (dev only): PE_PERF_DRAG=n moves Exposure n times at 120 Hz like a fast drag and writes
    /// main-thread tick lateness (ms) to PE_PERF_OUT. Late ticks mean view updates overran the frame budget.
    func perfDragIfRequested() {
        let env = ProcessInfo.processInfo.environment
        if let dir = env["PE_SNAPSHOT_FRAMES"] { snapshotFrames(to: dir); return }
        guard let n = Int(env["PE_PERF_DRAG"] ?? ""), let out = env["PE_PERF_OUT"] else { return }
        var i = 0, last = Date(), gaps: [Double] = []
        Timer.scheduledTimer(withTimeInterval: 1.0 / 120, repeats: true) { t in
            MainActor.assumeIsolated {
                let now = Date(); gaps.append(now.timeIntervalSince(last) * 1000); last = now
                self.settings.setNumber("exposure", sin(Double(i) / 20) * 2)
                self.requestRender()
                i += 1
                if i >= n {
                    t.invalidate()
                    let g = gaps.dropFirst().sorted()
                    let p = { (q: Double) in g[min(g.count - 1, Int(Double(g.count) * q))] }
                    let line = String(format: "ticks %d mean %.2f p50 %.2f p95 %.2f max %.2f over16.7 %d\n",
                                      g.count, g.reduce(0, +) / Double(g.count), p(0.5), p(0.95), g.last ?? 0, g.filter { $0 > 16.7 }.count)
                    try? line.write(toFile: out, atomically: true, encoding: .utf8)
                }
            }
        }
    }

    /// README GIF (dev only): PE_SNAPSHOT_FRAMES=<dir> sweeps Exposure from its current value up, down and
    /// back in PE_SNAPSHOT_FRAME_COUNT steps (default 24). Each step waits for its render to land, then
    /// writes <dir>/frame_NNN.png with the window snapshot. Quits when done.
    private func snapshotFrames(to dir: String) {
        let n = Int(ProcessInfo.processInfo.environment["PE_SNAPSHOT_FRAME_COUNT"] ?? "") ?? 24
        let base = settings.number("exposure") ?? 0
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        Task {
            try? await Task.sleep(for: .seconds(2))  // let the first render and the window settle
            for k in 0..<n {
                let t = Double(k) / Double(n)  // one cycle: +1.2 EV, -0.9 EV, back to base
                settings.setNumber("exposure", ((base + sin(t * 2 * .pi) * 1.05 + 0.15 * sin(t * 4 * .pi)) * 100).rounded() / 100)
                requestRender()
                while rendering || pending { try? await Task.sleep(for: .milliseconds(15)) }
                try? await Task.sleep(for: .milliseconds(60))  // histogram and SwiftUI commit
                AppDelegate.snapshot(to: URL(fileURLWithPath: dir).appendingPathComponent(String(format: "frame_%03d.png", k)))
            }
            exit(0)
        }
    }

    /// Commit the working settings as one history step (end of a gesture).
    func commit(label: String? = nil) {
        var cmd: [String: Any] = ["command": "set", "settings": settings.jsonObject]
        if let label { cmd["label"] = label }
        run(cmd)
    }

    func run(_ command: [String: Any]) {
        do {
            if let st = try core.develop([item.id], command).first {
                state = st
                if st.settings != settings { settings = st.settings }
                requestRender()
                onCommitted(item.id)
            }
        } catch { self.error = error.localizedDescription }
    }

    func undo() { run(["command": "undo"]) }
    func redo() { run(["command": "redo"]) }
    func reset() { run(["command": "reset"]) }
    func goTo(_ step: Int64) { run(["command": "goToStep", "stepId": step]) }
    func snapshot(named name: String) { run(["command": "createSnapshot", "name": name]) }
    func applySnapshot(_ id: Int64) { run(["command": "applySnapshot", "snapshotId": id]) }
    func deleteSnapshot(_ id: Int64) { run(["command": "deleteSnapshot", "snapshotId": id]) }
    func applyPreset(_ id: Int64, amount: Double = 1) {
        presetPreview = nil
        run(["command": "applyPreset", "presetId": id, "amount": amount])
    }

    /// Show what a preset would do (on hover) without applying it; `nil` shows the photo again.
    func previewPreset(_ id: Int64?, amount: Double) {
        presetPreview = id.flatMap { try? core.previewPreset(image: item.id, preset: $0, amount: amount) }
        requestRender()
    }

    func setWhiteBalanceMode(_ mode: String) {
        switch mode {
        case "custom":
            settings.whiteBalance = WhiteBalance(mode: "custom",
                                                 temperature: settings.whiteBalance.temperature ?? asShotTemperature.rounded(),
                                                 tint: settings.whiteBalance.tint ?? asShotTint.rounded())
        default:
            settings.whiteBalance = WhiteBalance(mode: mode)
        }
        requestRender()
        commit()
    }
}

// MARK: - Panel

struct DevelopPanel: View {
    @EnvironmentObject var app: AppState
    @ObservedObject var model: DevelopModel
    @State private var showSavePreset = false
    @State private var editingPreset: PresetItem?
    // Development aid for UI snapshots: PE_PANEL_SECTIONS="Color Mixer,Color Grading".
    @State private var expanded: Set<String> = Set(
        ProcessInfo.processInfo.environment["PE_PANEL_SECTIONS"]?.split(separator: ",").map(String.init)
            ?? ["Tone", "Presence"])
    // PE_PANEL_TAB="Geometry=Lens" opens a tab (snapshots).
    @State private var tabs: [String: String] = {
        guard let v = ProcessInfo.processInfo.environment["PE_PANEL_TAB"], let i = v.firstIndex(of: "=") else { return [:] }
        return [String(v[..<i]): String(v[v.index(after: i)...])]
    }()

    private let schema = DevelopSchema.shared

    /// Section names in schema order.
    private var sectionNames: [String] {
        var seen: [String] = []
        for p in schema.params where !seen.contains(p.section) { seen.append(p.section) }
        return seen
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    HistogramView(image: model.image, exif: exif)
                    header
                    if model.cropping { cropTool } else { sections }
                }
                .padding(.bottom, FX.S.s3)
            }
            .scrollIndicators(.never)
            // Selecting a mask opens its section and brings it into view (audit 5).
            .onChange(of: model.selectedMask) { _, m in
                guard m != nil else { return }
                expanded.insert("Masks")
                proxy.scrollTo("Masks", anchor: .top)
            }
            .onAppear { if model.selectedMask != nil { expanded.insert("Masks") } }
        }
        .sheet(isPresented: $showSavePreset) { SavePresetSheet(settings: model.settings) }
        .sheet(item: $editingPreset) { SavePresetSheet(settings: model.settings, editing: $0) }
    }

    /// In crop mode the inspector becomes the crop tool (audit 14).
    private var cropTool: some View {
        VStack(alignment: .leading, spacing: FX.S.s3) {
            Rectangle().fill(FX.C.borderSubtle).frame(height: 1)
            Text("Crop").font(FX.T.title).foregroundStyle(FX.C.textPrimary)
            Text("Drag the corners or edges, or choose a ratio. Return applies, Escape leaves crop.")
                .font(FX.T.caption).foregroundStyle(FX.C.textSecondary)
            Text("Aspect ratio").font(FX.T.caption).foregroundStyle(FX.C.textTertiary)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 64), spacing: 6)], alignment: .leading, spacing: 6) {
                ForEach(CropAspect.presets) { a in
                    let on = model.cropAspect == a
                    Button { model.applyAspect(a) } label: {
                        Text(a.label)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(on ? FX.C.textPrimary : FX.C.textSecondary)
                            .frame(maxWidth: .infinity)
                            .frame(height: FX.S.controlSM)
                            .background(RoundedRectangle(cornerRadius: FX.R.sm).fill(on ? FX.C.accentSubtle : .clear))
                            .overlay(RoundedRectangle(cornerRadius: FX.R.sm).strokeBorder(on ? FX.C.accent : FX.C.borderDefault))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            if let angle = schema.params.first(where: { $0.key == "crop.angle" }) {
                ParamSlider(spec: angle, value: binding(angle), onCommit: { model.commit(label: "Straighten") })
            }
            HStack {
                Button("Reset Crop") {
                    model.settings.crop = .full
                    model.settings.cropAngle = 0
                    model.requestRender()
                    model.commit(label: "Reset Crop")
                }
                .buttonStyle(FXButtonStyle(kind: .ghost, small: true))
                .disabled(model.settings.crop == .full && model.settings.cropAngle == 0)
                Spacer()
                Button("Done") { model.cropping = false }
                    .buttonStyle(FXButtonStyle(kind: .primary, small: true))
                    .keyboardShortcut(.return, modifiers: [])
            }
        }
        .padding(.horizontal, FX.S.s4)
        .padding(.bottom, FX.S.s4)
    }

    @ViewBuilder private var sections: some View {
                    collapsible("White Balance", modified: model.settings.whiteBalance.mode != "asShot",
                                onReset: { model.setWhiteBalanceMode("asShot") }) { whiteBalance }
                    collapsible("Masks", modified: !model.settings.masks.isEmpty) { MaskPanel(model: model) }
                        .id("Masks")
                    ForEach(sectionNames, id: \.self) { name in
                        let params = schema.params.filter { $0.section == name }
                        if params.allSatisfy({ $0.when == nil || $0.when == model.settings.treatment }) {
                            collapsible(name, modified: isModified(params), onReset: { reset(name, params) }) {
                                // Skips re-evaluation unless this section's own values change (slider drag perf).
                                Skippable(key: sectionKey(name, params)) { paramSection(name, params) }.equatable()
                            }
                        }
                    }
                    collapsible("Presets") { presets }
                    collapsible("Snapshots") { snapshots }
                    collapsible("History") { history }
    }

    /// ISO · focal length · aperture · shutter, in the value style.
    private var exif: [String] {
        let i = model.item
        var out: [String] = []
        if let iso = i.iso { out.append("ISO \(iso)") }
        if let f = i.focalLength { out.append(String(format: "%.0f\u{2009}mm", f)) }
        if let n = i.fNumber { out.append(String(format: "f/%g", (n * 10).rounded() / 10)) }
        if let t = i.exposureTime { out.append(t >= 1 ? String(format: "%.1f\u{2009}s", t) : "1/\(Int((1 / t).rounded()))\u{2009}s") }
        return out.isEmpty ? ["No EXIF"] : out
    }

    private var header: some View {
        HStack(spacing: 2) {
            FXIconButton(systemImage: "arrow.uturn.backward", label: "Undo", shortcut: "⌘Z", small: true) { model.undo() }
                .disabled(!(model.state?.canUndo ?? false))
            FXIconButton(systemImage: "arrow.uturn.forward", label: "Redo", shortcut: "⇧⌘Z", small: true) { model.redo() }
                .disabled(!(model.state?.canRedo ?? false))
            Spacer()
            Menu {
                Button("Copy Settings") { app.copiedSettings = model.settings }
                Button("Paste Settings") { app.pasteSettings() }.disabled(app.copiedSettings == nil)
                Button("Sync to Selected Photos") { app.syncSettings(from: model.settings) }
                    .disabled(app.selection.count < 2)
            } label: {
                Text("Settings").font(.system(size: 11, weight: .medium)).foregroundStyle(FX.C.textSecondary)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            Button("Reset All") { model.reset() }
                .buttonStyle(FXButtonStyle(kind: .ghost, small: true))
                .disabled(!(model.state?.edited ?? false))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
    }

    /// Everything a parameter section reads, so an unchanged section can skip its body.
    private func sectionKey(_ name: String, _ params: [ParamSpec]) -> [String] {
        var k = params.map { "\($0.key)=\(model.settings.number($0.key) ?? $0.default)" }
        k += schema.choices.filter { $0.section == name }.map { "\($0.key)=\(model.settings.string($0.key) ?? "")" }
        k.append("tab=\(tabs[name] ?? "")")
        k.append("treatment=\(model.settings.treatment)")
        if name == "Geometry" {
            k.append("crop=\(model.cropping)|\(model.cropAspect.label)|\(model.settings.crop == .full)|\(model.settings.cropAngle)")
            k.append("lens=\(model.preview != nil)")
        }
        return k
    }

    private func isModified(_ params: [ParamSpec]) -> Bool {
        params.contains { abs((model.settings.number($0.key) ?? $0.default) - $0.default) > $0.step / 2 }
    }

    private func reset(_ name: String, _ params: [ParamSpec]) {
        for p in params { binding(p).wrappedValue = p.default }
        model.commit(label: "Reset \(displayTitle(name))")
    }

    /// Sentence case and British spelling for schema section names ("Color Mixer" → "Colour mixer").
    private func displayTitle(_ s: String) -> String {
        let words = s.replacingOccurrences(of: "Color", with: "Colour").split(separator: " ")
        return words.enumerated().map { i, w in
            i == 0 || w.allSatisfy(\.isUppercase) ? String(w) : w.lowercased()
        }.joined(separator: " ")
    }

    @ViewBuilder private var whiteBalance: some View {
        Picker("Mode", selection: Binding(
            get: { model.settings.whiteBalance.mode },
            set: { model.setWhiteBalanceMode($0) })) {
            Text("As Shot").tag("asShot")
            Text("Auto").tag("auto")
            Text("Custom").tag("custom")
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        ParamSlider(spec: schema.temperature, value: wbBinding(\.temperature, fallback: model.asShotTemperature),
                    onCommit: { model.commit() })
        ParamSlider(spec: schema.tint, value: wbBinding(\.tint, fallback: model.asShotTint),
                    onCommit: { model.commit() })
    }

    @ViewBuilder private var presets: some View {
        if app.presets.isEmpty {
            Text("No presets yet").font(FX.T.caption).foregroundStyle(FX.C.textTertiary)
        }
        ForEach(app.presets) { p in
            Button { model.applyPreset(p.id, amount: app.presetAmount) } label: {
                HStack {
                    Text(p.name)
                    Spacer()
                    Text("\(p.groups.count) groups").font(FX.T.caption).foregroundStyle(FX.C.textTertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { inside in model.previewPreset(inside ? p.id : nil, amount: app.presetAmount) }
            .help("Click to apply; hover to preview")
            .contextMenu {
                Button("Apply") { model.applyPreset(p.id, amount: app.presetAmount) }
                Button("Update with Current Settings") {
                    app.updatePreset(p.id, name: p.name, groups: p.groups, settings: model.settings)
                }
                Button("Edit…") { editingPreset = p }
                Button("Duplicate") { app.duplicatePreset(p.id) }
                Button("Export…") { app.exportPreset(p) }
                Divider()
                Button("Delete Preset", role: .destructive) { app.deletePreset(p.id) }
            }
        }
        if !app.presets.isEmpty {
            HStack {
                Text("Amount")
                Slider(value: $app.presetAmount, in: 0...2)
                Text("\(Int((app.presetAmount * 100).rounded()))%").monospacedDigit().frame(width: 44, alignment: .trailing)
            }
            .font(FX.T.caption)
            .onTapGesture(count: 2) { app.presetAmount = 1 }
            .help("Strength of the next preset applied (double-click to reset to 100%)")
        }
        HStack {
            Button("Save Preset…") { showSavePreset = true }
            Button("Import…") { app.importPresets() }
        }
        .controlSize(.small)
    }

    @ViewBuilder private var snapshots: some View {
        ForEach(model.state?.snapshots ?? []) { s in
            Button(s.name) { model.applySnapshot(s.id) }
                .buttonStyle(.plain)
                .contextMenu { Button("Delete Snapshot", role: .destructive) { model.deleteSnapshot(s.id) } }
        }
        Button("Create Snapshot") { model.snapshot(named: "Snapshot \((model.state?.snapshots.count ?? 0) + 1)") }
            .controlSize(.small)
    }

    @ViewBuilder private var history: some View {
        let steps = (model.state?.history ?? []).reversed()
        if steps.isEmpty { Text("No edits yet").font(FX.T.caption).foregroundStyle(FX.C.textTertiary) }
        ForEach(Array(steps)) { step in
            Button { model.goTo(step.id) } label: {
                HStack {
                    Text(step.label).lineLimit(1)
                    Spacer()
                    if step.id == model.state?.currentStep { Image(systemName: "checkmark").font(FX.T.caption) }
                }
                .font(FX.T.label)
                .foregroundStyle(step.id == model.state?.currentStep ? FX.C.accent : FX.C.textSecondary)
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder private func cropControls() -> some View {
        HStack {
            Toggle(isOn: $model.cropping) { Label("Crop", systemImage: "crop") }
                .toggleStyle(.button)
                .help("Show the crop overlay (R)")
            Picker("Aspect", selection: Binding(get: { model.cropAspect }, set: { model.applyAspect($0) })) {
                ForEach(CropAspect.presets) { Text($0.label).tag($0) }
            }
            .labelsHidden()
            .fixedSize()
            Spacer()
            Button("Reset") {
                model.settings.crop = .full
                model.settings.cropAngle = 0
                model.requestRender()
                model.commit(label: "Reset Crop")
            }
            .disabled(model.settings.crop == .full && model.settings.cropAngle == 0)
        }
        .controlSize(.small)
    }

    private func choicePicker(_ c: ChoiceSpec) -> some View {
        Picker(c.label, selection: Binding(
            get: { model.settings.string(c.key) ?? c.options.first?.first ?? "" },
            set: { v in model.settings.setString(c.key, v); model.requestRender(); model.commit() })) {
            ForEach(c.options, id: \.self) { o in Text(o.last ?? "").tag(o.first ?? "") }
        }
        .pickerStyle(.segmented)
    }

    @ViewBuilder private func paramSection(_ name: String, _ params: [ParamSpec]) -> some View {
        if name == "Geometry" { cropControls() }
        ForEach(schema.choices.filter { $0.section == name && $0.subsection == nil }, id: \.key) { choicePicker($0) }
        let subs = params.compactMap(\.subsection).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        if !subs.isEmpty {
            let current = tabs[name] ?? subs[0]
            Picker(name, selection: Binding(get: { current }, set: { tabs[name] = $0 })) {
                ForEach(subs, id: \.self) { Text($0).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            if current == "Lens", let info = model.preview?.lensProfile() {
                Text(info.profile.map { "Profile: \($0)" }
                     ?? info.lens.map { "No profile for \($0)" } ?? "Lens not recorded")
                    .font(FX.T.caption)
                    .foregroundStyle(FX.C.textSecondary)
                    .lineLimit(2)
                    .help("Lens profiles come from the Lensfun database (CC BY-SA 3.0)")
            }
            ForEach(schema.choices.filter { $0.section == name && $0.subsection == current }, id: \.key) { choicePicker($0) }
            ForEach(params.filter { $0.subsection == current }, id: \.key) { p in
                ParamSlider(spec: p, value: binding(p), onCommit: { model.commit() })
            }
        }
        ForEach(params.filter { $0.subsection == nil }, id: \.key) { p in
            ParamSlider(spec: p, value: binding(p), onCommit: { model.commit() })
        }
    }

    private func collapsible<C: View>(_ title: String, modified: Bool = false, onReset: (() -> Void)? = nil,
                                      @ViewBuilder content: @escaping () -> C) -> some View {
        PanelSection(title: displayTitle(title),
                     isExpanded: Binding(get: { expanded.contains(title) },
                                         set: { if $0 { expanded.insert(title) } else { expanded.remove(title) } }),
                     isModified: modified, onReset: onReset, content: content)
    }

    private func binding(_ p: ParamSpec) -> Binding<Double> {
        if p.key == "crop.angle" {
            return Binding(get: { model.settings.cropAngle }, set: { model.setAngle($0) })
        }
        return Binding(get: { model.settings.number(p.key) ?? p.default },
                       set: { model.settings.setNumber(p.key, $0); model.requestRender() })
    }

    private func wbBinding(_ field: WritableKeyPath<WhiteBalance, Double?>, fallback: Double) -> Binding<Double> {
        Binding(
            get: { model.settings.whiteBalance[keyPath: field] ?? fallback },
            set: { v in
                if model.settings.whiteBalance.mode != "custom" {
                    model.settings.whiteBalance = WhiteBalance(mode: "custom",
                                                               temperature: model.asShotTemperature.rounded(),
                                                               tint: model.asShotTint.rounded())
                }
                model.settings.whiteBalance[keyPath: field] = v
                model.requestRender()
            })
    }
}

/// Save a new preset from the photo's settings, or edit an existing one (`editing`).
struct SavePresetSheet: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    let settings: DevelopSettings
    var editing: PresetItem? = nil
    @State private var name = ""
    @State private var groups: Set<String> = Set(DevelopSchema.shared.groups.filter(\.look).map(\.id))
    @State private var takeValues = false

    var body: some View {
        Form {
            TextField("Preset name", text: $name)
            if editing != nil {
                Toggle("Update values from this photo", isOn: $takeValues)
            }
            Section("Include") {
                ForEach(DevelopSchema.shared.groups, id: \.id) { g in
                    Toggle(g.label, isOn: Binding(
                        get: { groups.contains(g.id) },
                        set: { if $0 { groups.insert(g.id) } else { groups.remove(g.id) } }))
                }
            }
        }
        .onAppear {
            if let e = editing { name = e.name; groups = Set(e.groups) }
        }
        .formStyle(.grouped)
        .frame(width: 340)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    let ordered = DevelopSchema.shared.groups.map(\.id).filter { groups.contains($0) }
                    if let e = editing {
                        app.updatePreset(e.id, name: name, groups: ordered, settings: takeValues ? settings : nil)
                    } else {
                        app.savePreset(name: name, groups: ordered, settings: settings)
                    }
                    dismiss()
                }
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || groups.isEmpty)
            }
        }
    }
}
