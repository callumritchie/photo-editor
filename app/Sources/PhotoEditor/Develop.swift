import AppKit
import SwiftUI

/// Editing session for one photo: working settings, the committed develop state, and a live preview.
@MainActor
final class DevelopModel: ObservableObject {
    let item: ImageItem
    let core: Core
    private let onCommitted: (Int64) -> Void

    @Published var settings = DevelopSettings() {
        // Showing the original is a look, not a mode: any edit goes back to the photo you're editing.
        didSet { if compare == .original, settings != oldValue { compare = .off } }
    }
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
    // AI masks (MLMasks.swift): kept for this photo's session.
    var depthMap: DepthMap?
    var objectSelector: ObjectSelector?
    /// Object mask points (frame fractions) and whether clicks on the photo add them.
    @Published var objectPoints: [ObjectPoint] = []
    @Published var placingPoints = false
    /// Crop suggestions for this photo, and which one Suggest Crop shows next.
    var cropSuggestions: [CropRect] = []
    var cropSuggestionIndex = 0
    var maskEditing: Bool { selectedMask != nil }

    // Zoom (Zoom.swift): `zoomed` is false at Fit. The level and centre change on every pinch or scroll
    // event, so they live in `zoom` (only the zoom views observe it), not here. `viewport` is the photo
    // area above the status bar in device pixels, `backing` its points-to-pixels scale.
    @Published var zoomed = false
    let zoom = ZoomState()
    @Published var zoomImage: NSImage?
    @Published var fullSize = CGSize.zero
    var viewport = CGSize(width: 1600, height: 1000)
    var backing: CGFloat = NSScreen.main?.backingScaleFactor ?? 2
    var zoomRendering = false
    var zoomPending = false
    var zoomDebounce: Task<Void, Never>?

    /// Render the visible region at 1:1, coalescing bursts (drags, slider moves). Below
    /// `ZoomMath.regionMinLevel` the fitted preview is shown instead (a region that large costs too much).
    func requestZoomRender() {
        guard zoomed, let preview else { return }
        if zoomRendering { zoomPending = true; return }
        zoomRendering = true
        let s = compare == .original ? DevelopSettings() : settings
        let vp = viewport
        let level = zoom.level
        let centre = zoom.center
        Task {
            let (size, img, rect) = await Task.detached(priority: .userInitiated) { () -> (CGSize, NSImage?, CGRect) in
                let full = preview.outputSize(s)
                let r = ZoomMath.visibleRect(full: full, viewport: vp, level: level, center: centre).integral
                guard level >= ZoomMath.regionMinLevel, r.width >= 1, r.height >= 1 else { return (full, nil, r) }
                return (full, preview.renderRegion(s, r), r)
            }.value
            fullSize = size
            // Keep the centre where the rectangle actually is (after clamping at the edges).
            if size.width > 0, size.height > 0, !zoomPending {
                zoom.center = ZoomMath.clampedCenter(full: size, viewport: vp, level: level, center: centre)
            }
            if let img { zoomImage = img; zoomRect = rect; requestAnalysis() }
            else if level < ZoomMath.regionMinLevel { zoomImage = nil; requestAnalysis() }
            zoomRendering = false
            if zoomPending { zoomPending = false; requestZoomRender() }
        }
    }
    @Published var error: String?

    // On-photo tools (OnPhotoTools.swift).
    @Published var tool: OnPhotoTool = .none
    @Published var target: TargetKind = .hsl("saturation")
    @Published var showClipping = false { didSet { if showClipping != oldValue { requestAnalysis(now: true) } } }
    @Published var hoverSample: PixelSample?
    @Published var targetHighlight: BandHighlight?
    @Published var curveActivePoint: Int?
    /// Values that change on every pointer move or render live apart, so the inspector does not
    /// re-evaluate for them (slider-drag perf budget): only the overlay and the readout observe it.
    let onPhoto = OnPhotoState()
    var hud: OnPhotoHUD? { get { onPhoto.hud } set { onPhoto.hud = newValue } }
    var readout: PixelReadout? { get { onPhoto.readout } set { if onPhoto.readout != newValue { onPhoto.readout = newValue } } }
    /// Pointer position over the shown image, in fractions of it (nil when outside).
    var hoverPoint: CGPoint? { get { onPhoto.hoverPoint } set { onPhoto.hoverPoint = newValue } }
    var wbHover: (temperature: Double, tint: Double)? { get { onPhoto.wbHover } set { onPhoto.wbHover = newValue } }
    var analysis: DisplayAnalysis? {
        get { onPhoto.analysis }
        set { onPhoto.analysis = newValue; analysisChips = Self.analysisPromptChips(newValue) }
    }
    /// Assist's starting chips from the display analysis (see `analysisPromptChips`).
    private(set) var analysisChips: [String] = []
    var targetDrag: TargetDrag?
    var analysisTask: Task<Void, Never>?
    var hoverSampleTask: Task<Void, Never>?
    var hoverWanted: CGPoint?
    var keepPicker = false
    var wbPicked = false
    /// The output rectangle (full-resolution pixels) the 1:1 view shows.
    var zoomRect = CGRect.zero

    /// Settings shown instead of the photo's own while hovering a preset.
    private var presetPreview: DevelopSettings?
    /// Describe-an-edit request and suggestions (Assist.swift).
    @Published var assist = AssistState() {
        didSet {
            if (assist.phase == .result) != (oldValue.phase == .result) { syncAssistCompare(showing: assist.phase == .result) }
            if assist.phase == .result && oldValue.phase != .result { selectionLive.popoverOpen = false }
            // A new answer closes any open note; whether pins show is your choice (Show on photo, M) and stays.
            if assist.generation != oldValue.generation { markerLive.open = nil; markerLive.hovered = nil }
            // An answer, or a request on its way, brings the AI assist tab forward.
            if assist.phase != oldValue.phase, assist.phase == .thinking || assist.phase == .result { inspectorTab = .assist }
        }
    }
    /// Which inspector tab shows: the sliders, or the AI assist conversation.
    @Published var inspectorTab: InspectorTab = ProcessInfo.processInfo.environment["PE_INSPECTOR_TAB"] == "assist" ? .assist : .adjust
    /// The photo previewed with the accepted suggestions while they are showing.
    var assistPreview: DevelopSettings? { didSet { requestRender() } }

    // Compare (Compare.swift).
    @Published var compare: CompareMode = .off {
        didSet { if compare != oldValue { requestRender(); if zoomed { requestZoomRender() } } }
    }
    let compareLive = CompareState()
    /// Markers on the photo for Assist answers (AssistMarkers.swift).
    let markerLive = MarkerState()
    /// Part of the photo selected to ask about (AssistSelection.swift).
    @Published var selection: AssistSelection? { didSet { selectionVersion &+= 1 } }
    /// Bumped on every selection change, so the selection overlay can skip slider ticks.
    private(set) var selectionVersion = 0
    let selectionLive = SelectionLive()
    /// Left of the divider in Split; rendered only when its settings change.
    @Published private(set) var beforeImage: NSImage?
    private var beforeRendered: DevelopSettings?
    /// The compare mode to return to when suggestions are applied or discarded.
    var compareBeforeAssist: CompareMode?
    /// The preset applied by the latest history step made here (marked in the list); cleared by any other edit.
    @Published private(set) var appliedPreset: Int64?
    /// A just-applied preset is not previewed again until the pointer leaves its row: a preview on top of
    /// the applied settings would apply it twice, and moving away would then look like it was undone.
    private var previewSuppressed: Int64?
    private(set) var preview: PreviewImage?
    private var rendering = false
    private var pending = false
    /// No render running or queued (demo capture waits for this).
    var renderIdle: Bool { !rendering && !pending }

    var asShotTemperature: Double { preview?.asShotTemperature ?? 5500 }
    var asShotTint: Double { preview?.asShotTint ?? 0 }
    /// Width / height of the camera-oriented, uncropped frame (what masks are measured in).
    var maskFrameAspect: Double {
        guard let p = preview else { return 1.5 }
        let swap = (5...8).contains(item.orientation) && settings.value[["applyOrientation"][...]] != .bool(false)
        return swap ? Double(p.height) / Double(p.width) : Double(p.width) / Double(p.height)
    }

    /// Width / height of the corrected (oriented, turned, uncropped) frame, as the crop tool shows it.
    var frameAspect: Double {
        settings.cropRotate % 2 == 1 ? 1 / maskFrameAspect : maskFrameAspect
    }

    /// Turn the photo a quarter clockwise or anticlockwise: one history step. The crop turns with the photo;
    /// masks stay where they are on the scene.
    func rotate(clockwise: Bool) {
        guard preview != nil else { return }
        settings.cropRotate += clockwise ? 1 : 3
        settings.crop = settings.crop.rotated(clockwise: clockwise)
        // A fixed ratio would now be the wrong way round; the photo's own ratio and Free still make sense.
        if let r = cropAspect.ratio, r != 0 { cropAspect = CropAspect.presets[0] }
        objectPoints = []
        clearSelection()
        if zoomed {
            // Keep looking at the same part of the photo: the zoom centre turns with it.
            let c = zoom.center
            refreshFullSize()
            zoom.center = ZoomMath.clampedCenter(full: fullSize, viewport: viewport, level: zoom.level,
                                                 center: clockwise ? CGPoint(x: 1 - c.y, y: c.x) : CGPoint(x: c.y, y: 1 - c.x))
        }
        requestRender()
        commit(label: clockwise ? "Rotate Right" : "Rotate Left")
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
        // Masks a preset or paste brought from another photo are found again in this one.
        adaptMasks()
        // Development aids for UI snapshots: PE_SELECT_MASK=<index>, PE_ADD_MASK=subject|sky|radial|...
        let env = ProcessInfo.processInfo.environment
        if let i = Int(env["PE_SELECT_MASK"] ?? ""), settings.masks.indices.contains(i) { selectedMask = i }
        // PE_START_ZOOM="x,y[,percent]" (fractions of the photo): open zoomed there (100% by default).
        if let z = env["PE_START_ZOOM"]?.split(separator: ",").compactMap({ Double($0) }), z.count >= 2 {
            setZoom(true, at: CGPoint(x: z[0], y: z[1]), level: z.count > 2 ? CGFloat(z[2] / 100) : 1)
        }
        if let k = env["PE_ADD_MASK"], let kind = MaskKind.allCases.first(where: { $0.rawValue.lowercased().contains(k) }) {
            addMask(kind)
        }
        requestRender()
        // On-photo tools (snapshots): PE_START_TOOL=wb|mixer|curve, PE_START_CLIP=1, PE_HOVER="x,y" (fractions).
        switch env["PE_START_TOOL"] {
        case "wb": tool = .whiteBalance
        case "mixer": target = .hsl("saturation"); tool = .targeted
        case "curve": target = .curve; tool = .targeted
        default: break
        }
        if env["PE_START_CLIP"] != nil { showClipping = true }
        // PE_TEST_PRESET=<id> (dev only): hover a preset, click it, then move away, like the panel does.
        if let pid = Int64(env["PE_TEST_PRESET"] ?? "") {
            Task {
                try? await Task.sleep(for: .milliseconds(600))
                previewPreset(pid, amount: 1)
                try? await Task.sleep(for: .milliseconds(400))
                applyPreset(pid)
                previewPreset(pid, amount: 1)  // SwiftUI may report the hover again after the panel updates
                try? await Task.sleep(for: .milliseconds(300))
                previewPreset(nil, amount: 1)
            }
        }
        if let h = env["PE_HOVER"]?.split(separator: ",").compactMap({ Double($0) }), h.count == 2 {
            Task {
                while analysis == nil { try? await Task.sleep(for: .milliseconds(50)) }
                hoverOnPhoto(CGPoint(x: h[0], y: h[1]))
                // PE_TEST_DRAG=<points up> (dev only): press at the hover point, drag in 4 pt steps, release.
                guard let travel = Double(env["PE_TEST_DRAG"] ?? "") else { return }
                try? await Task.sleep(for: .milliseconds(400))
                pressOnPhoto(CGPoint(x: h[0], y: h[1]), at: CGPoint(x: 300, y: 300), option: false)
                while targetDrag != nil && targetDrag?.sample == nil { try? await Task.sleep(for: .milliseconds(20)) }
                var done = 0.0
                while abs(done) < abs(travel) {
                    let step = travel > 0 ? 4.0 : -4.0
                    dragOnPhoto(step, fine: false)
                    done += step
                    try? await Task.sleep(for: .milliseconds(8))
                }
                if env["PE_TEST_HOLD"] == nil { releaseOnPhoto() }
            }
        }
    }

    /// Re-render with the current working settings, coalescing bursts of slider changes.
    func requestRender() {
        AnalysisService.noteActivity()
        guard let preview else { return }
        if rendering { pending = true; return }
        rendering = true
        var s = compare == .original ? DevelopSettings() : (assistPreview ?? presetPreview ?? settings)
        if cropping { s.crop = .full }
        let overlayIndex = (maskEditing && showOverlay) ? selectedMask : nil
        // The before image renders only when its own settings change (not on every slider tick).
        let before: DevelopSettings? = compare == .split && !cropping && !maskEditing ? beforeSettings : nil
        let renderBefore = before.map { $0 != beforeRendered || beforeImage == nil } ?? false
        Task {
            let t0 = Date()
            let (img, overlay, beforeImg) = await Task.detached(priority: .userInitiated) {
                (preview.render(s), overlayIndex.flatMap { preview.maskOverlay(s, index: $0) },
                 renderBefore ? before.flatMap { preview.render($0) } : nil)
            }.value
            lastRenderMs = Int(Date().timeIntervalSince(t0) * 1000)
            if let img { image = img; if !zoomed { requestAnalysis() } }
            if let beforeImg { beforeImage = beforeImg; beforeRendered = before }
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
        // PE_DEMO scenes (DemoCapture.swift) use PE_SNAPSHOT_FRAMES too; the README sweep runs only without one.
        if env["PE_DEMO"] == nil, let dir = env["PE_SNAPSHOT_FRAMES"] { snapshotFrames(to: dir); return }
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
                appliedPreset = command["command"] as? String == "applyPreset" ? command["presetId"] as? Int64 : nil
                state = st
                if st.settings != settings { settings = st.settings }
                requestRender()
                if ["applyPreset", "paste"].contains(command["command"] as? String ?? "") { adaptMasks() }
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
        previewSuppressed = id
        run(["command": "applyPreset", "presetId": id, "amount": amount])
    }

    /// Show what a preset would do (on hover) without applying it; `nil` shows the photo again.
    func previewPreset(_ id: Int64?, amount: Double) {
        if id == nil { previewSuppressed = nil }
        if let id, id == previewSuppressed { return }
        let next = id.flatMap { try? core.previewPreset(image: item.id, preset: $0, amount: amount) }
        if next == nil && presetPreview == nil { return }
        presetPreview = next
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
    /// Preset folders opened in the list (PE_PRESET_FOLDERS="A,B" opens some for snapshots).
    @State private var openPresetFolders: Set<String> = Set(
        ProcessInfo.processInfo.environment["PE_PRESET_FOLDERS"]?.split(separator: ",").map(String.init) ?? [])
    /// Tone curve channel being edited ("RGB", "Red", "Green", "Blue").
    @State private var curveChannel = ProcessInfo.processInfo.environment["PE_CURVE_CHANNEL"] ?? "RGB"
    // Development aid for UI snapshots: PE_PANEL_SECTIONS="Color Mixer,Color Grading".
    @State private var expanded: Set<String> = Set(
        ProcessInfo.processInfo.environment["PE_PANEL_SECTIONS"]?.split(separator: ",").map(String.init)
            ?? ["Tone", "Definition & Color"])
    // PE_PANEL_TAB="Geometry=Lens" opens a tab (snapshots).
    @State private var tabs: [String: String] = {
        guard let v = ProcessInfo.processInfo.environment["PE_PANEL_TAB"], let i = v.firstIndex(of: "=") else { return [:] }
        return [String(v[..<i]): String(v[v.index(after: i)...])]
    }()

    private let schema = DevelopSchema.shared
    @FocusState private var askFocused: Bool

    /// Section names in schema order.
    private var sectionNames: [String] {
        var seen: [String] = []
        // The Tone Curve section draws its own controls (curve editor, channels, region sliders).
        for p in schema.params where !seen.contains(p.section) && p.section != "Tone Curve" { seen.append(p.section) }
        return seen
    }

    var body: some View {
        // The histogram, readout and tool strip stay pinned: they matter most while a tool is in use.
        VStack(alignment: .leading, spacing: 0) {
            if !model.cropping {
                InspectorTabs(tab: model.inspectorTab, pending: model.assist.phase == .result ? model.assist.accepted.count : 0) { [weak model] t in
                    model?.inspectorTab = t
                }
                .equatable()
                .padding(.horizontal, FX.S.s3).padding(.top, FX.S.s3).padding(.bottom, FX.S.s2)
            }
            if model.inspectorTab == .assist && !model.cropping {
                AssistPanel(model: model, markers: model.markerLive, focused: $askFocused)
            } else {
                LiveHistogram(live: model.onPhoto, image: model.image, exif: exif, clipping: $model.showClipping)
                if !model.cropping { onPhotoBar.padding(.bottom, 4) }
                // The sliders scroll and give way last-in-line, so nothing above them (or Apply below) is pushed
                // past the window.
                sectionsScroll.environment(\.sliderProposals, model.sliderProposals)
                    .layoutPriority(-1)
                if model.assist.phase == .result { AssistBar(model: model) }
            }
        }
        // Suggestions open the sections they touch (instantly: sections never animate open).
        .onChange(of: model.assist.phase) { _, phase in
            if phase == .result { expanded.formUnion(model.suggestionSections) }
        }
        .onChange(of: app.askFocusRequest) {
            // ⌘K: the AI assist tab, with the cursor in its field.
            model.inspectorTab = .assist
            Task { @MainActor in askFocused = true }
        }
        .sheet(isPresented: $showSavePreset) { SavePresetSheet(settings: model.settings) }
        .sheet(item: $editingPreset) { SavePresetSheet(settings: model.settings, editing: $0) }
    }

    private var sectionsScroll: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if !model.cropping {
                        AlsoChangesList(extras: model.assist.phase == .result ? model.extraSuggestions : [], off: model.assist.off) { [weak model] in
                            model?.toggleSuggestion($0)
                        }
                        .equatable()
                    }
                    header
                    if model.cropping { cropTool } else { sections }
                }
                .padding(.bottom, FX.S.s3)
            }
            .scrollIndicators(.never)
            // Picking a tool opens its section and brings it into view, instantly (often from a key).
            .onChange(of: model.tool) { _, t in
                guard let name = toolSection(t) else { return }
                expanded.insert(name)
                proxy.scrollTo(name, anchor: .top)
            }
            .onChange(of: model.target) { _, t in
                if case .hsl(let f) = t { tabs["Color Mixer"] = f.prefix(1).uppercased() + f.dropFirst() }
                if model.tool == .targeted, let name = toolSection(.targeted) {
                    expanded.insert(name)
                    proxy.scrollTo(name, anchor: .top)
                }
            }
            // Selecting a mask opens its section and brings it into view (audit 5).
            .onChange(of: model.selectedMask) { _, m in
                guard m != nil else { return }
                expanded.insert("Masks")
                proxy.scrollTo("Masks", anchor: .top)
            }
            .onAppear {
                if model.selectedMask != nil { expanded.insert("Masks") }
                // PE_PANEL_SCROLL=<section> (snapshots, demo reel): bring that section to the top.
                if let s = ProcessInfo.processInfo.environment["PE_PANEL_SCROLL"] {
                    Task { @MainActor in try? await Task.sleep(for: .milliseconds(300)); proxy.scrollTo(s, anchor: .top) }
                }
            }
        }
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
            // auto perspective and crop suggestions (Assist, on device): each is one history step you can undo.
            HStack(spacing: 6) {
                Text("Rotate").font(FX.T.caption).foregroundStyle(FX.C.textTertiary)
                FXIconButton(systemImage: "rotate.left", label: "Rotate Left", shortcut: "⌘[") { model.rotate(clockwise: false) }
                FXIconButton(systemImage: "rotate.right", label: "Rotate Right", shortcut: "⌘]") { model.rotate(clockwise: true) }
            }
            HStack(spacing: 6) {
                Button("Straighten") { model.autoPerspective("level") }
                    .help("Make verticals upright, or the horizon level when there are no verticals")
                Button("Fix Verticals") { model.autoPerspective("vertical") }
                    .help("Straighten and correct converging verticals")
                Button("Suggest Crop") { model.nextCropSuggestion() }
                    .help("Crops that keep the subject on a third; click again for the next")
            }
            .buttonStyle(FXButtonStyle(kind: .neutral, small: true))
            .disabled(model.busy != nil)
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
                                onReset: { model.setWhiteBalanceMode("asShot") },
                                accessory: AnyView(FXIconButton(systemImage: "eyedropper", label: "Pick a neutral point",
                                                                shortcut: "W", on: model.tool == .whiteBalance, small: true) {
                                    model.setTool(.whiteBalance)
                                })) { whiteBalance }
                        .id("White Balance")
                    collapsible("Masks", modified: !model.settings.masks.isEmpty) { MaskPanel(model: model) }
                        .id("Masks")
                    ForEach(sectionNames, id: \.self) { name in
                        let params = schema.params.filter { $0.section == name }
                        if params.allSatisfy({ $0.when == nil || $0.when == model.settings.treatment }) {
                            collapsible(name, modified: isModified(params), onReset: { reset(name, params) },
                                        accessory: mixerTargetButton(name)) {
                                // Skips re-evaluation unless this section's own values change (slider drag perf).
                                Skippable(key: sectionKey(name, params)) { paramSection(name, params) }.equatable()
                            }
                        }
                        if name == "Definition & Color" {
                            collapsible("Tone Curve", modified: curveModified,
                                        onReset: {
                                            for c in Self.curveChannels { model.settings.setCurve(c.key, []) }
                                            for p in regionParams { model.settings.setNumber(p.key, p.default) }
                                            model.requestRender()
                                            model.commit(label: "Reset Tone Curve")
                                        },
                                        accessory: AnyView(FXIconButton(systemImage: "scope", label: "Target the curve on the photo",
                                                                        shortcut: "T", on: model.tool == .targeted && model.activeTarget == .curve,
                                                                        small: true) { model.setTarget(.curve) })) { toneCurve }
                                .id("Tone Curve")
                        }
                    }
                    collapsible("Presets") { presets }.id("Presets")
                    collapsible("Snapshots") { snapshots }
                    collapsible("History") { history }
    }

    // MARK: On-photo tools

    /// Pixel readout and the tool strip, under the histogram.
    private var onPhotoBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            ReadoutRow(live: model.onPhoto)
            ControlCapsule {
                FXIconButton(systemImage: "eyedropper", label: "White balance picker", shortcut: "W",
                             on: model.tool == .whiteBalance, small: true) { model.setTool(.whiteBalance) }
                targetedPill
                FXIconButton(systemImage: "triangle", label: "Show clipping", shortcut: "J",
                             on: model.showClipping, small: true) { model.showClipping.toggle() }
            }
            .fixedSize()
            // One line, so the pinned header is cheap to measure on every slider tick.
            Text(toolHint)
                .font(FX.T.caption)
                .foregroundStyle(FX.C.textSecondary)
                .lineLimit(1)
        }
        .padding(.horizontal, FX.S.s3)
        .padding(.top, 8)
        .disabled(model.maskEditing)
    }

    /// The targeted-adjustment button names what a drag will change.
    private var targetedPill: some View {
        let on = model.tool == .targeted
        return Button { model.setTool(.targeted) } label: {
            HStack(spacing: 5) {
                Image(systemName: "scope").font(.system(size: 12))
                Text(model.activeTarget == .curve ? "Curve" : model.activeTarget.title).font(FX.T.label)
            }
            .foregroundStyle(on ? FX.C.accent : FX.C.textSecondary)
            .padding(.horizontal, 8)
            .frame(height: FX.S.controlSM)
            .background(Capsule().fill(on ? FX.C.accentSubtle : .clear))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help("Targeted adjustment (T): drag on the photo to change \(model.activeTarget.title.lowercased())")
        .accessibilityLabel("Targeted adjustment, \(model.activeTarget.title)")
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var toolHint: String {
        switch model.tool {
        case .none: return "Hover the photo to read it. W, T and J pick a tool."
        case .whiteBalance: return "Click something grey. \u{2325} keeps the picker."
        case .targeted:
            return model.activeTarget == .curve ? "Drag a tone up or down. \u{2325} for fine." : "Drag a colour up or down. \u{2325} for fine."
        }
    }

    /// The inspector section a tool works on.
    private func toolSection(_ t: OnPhotoTool) -> String? {
        switch t {
        case .none: return nil
        case .whiteBalance: return "White Balance"
        case .targeted:
            switch model.activeTarget {
            case .curve: return "Tone Curve"
            case .hsl: return "Color Mixer"
            case .bwMix: return "B&W Mix"
            }
        }
    }

    /// Target button for the colour mixer (the channel follows its tab) and the B&W mix.
    private func mixerTargetButton(_ name: String) -> AnyView? {
        let kind: TargetKind
        switch name {
        case "Color Mixer": kind = .hsl((tabs[name] ?? "Hue").lowercased())
        case "B&W Mix": kind = .bwMix
        default: return nil
        }
        let on: Bool
        switch (model.tool, model.activeTarget) {
        case (.targeted, .hsl): on = name == "Color Mixer"
        case (.targeted, .bwMix): on = name == "B&W Mix"
        default: on = false
        }
        return AnyView(FXIconButton(systemImage: "scope", label: "Target \(displayTitle(name).lowercased()) on the photo",
                                    shortcut: "T", on: on, small: true) { model.setTarget(kind) })
    }

    /// Share of a targeted drag (0...1) that goes to the band slider `p`, while the tool is on it.
    private func targetWeight(_ p: ParamSpec) -> Double {
        guard model.tool == .targeted, let h = model.targetHighlight else { return 0 }
        let t = model.activeTarget
        guard let i = (0..<8).first(where: { t.key($0) == p.key }) else { return 0 }
        return h.weight(i)
    }

    /// Curve channels: (label, settings key, tint).
    static let curveChannels: [(label: String, key: String, tint: Color)] = [
        ("RGB", "toneCurve", FX.C.textPrimary),
        ("Red", "toneCurveRed", FX.C.curveRed),
        ("Green", "toneCurveGreen", FX.C.curveGreen),
        ("Blue", "toneCurveBlue", FX.C.curveBlue),
    ]

    /// Region curve sliders (amounts, then splits).
    private var regionParams: [ParamSpec] { schema.params.filter { $0.section == "Tone Curve" } }

    private var curveModified: Bool {
        Self.curveChannels.contains { !Self.isStraight(model.settings.curve($0.key)) }
            || regionParams.contains { abs((model.settings.number($0.key) ?? $0.default) - $0.default) > 1e-6 }
    }

    @ViewBuilder private var toneCurve: some View {
        let targeting = model.tool == .targeted && model.activeTarget == .curve
        // The targeted tool works on the RGB curve, so it shows that one.
        let channel = targeting ? Self.curveChannels[0] : (Self.curveChannels.first { $0.label == curveChannel } ?? Self.curveChannels[0])
        Picker("Channel", selection: Binding(get: { channel.label }, set: { curveChannel = $0 })) {
            ForEach(Self.curveChannels, id: \.label) { c in
                Text(Self.isStraight(model.settings.curve(c.key)) ? c.label : "\(c.label) •").tag(c.label)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .disabled(targeting)
        CurveEditor(points: Binding(get: { model.settings.curve(channel.key) }, set: { model.settings.setCurve(channel.key, $0) }),
                    marker: targeting ? model.hoverSample?.curveInput : nil,
                    activeIndex: targeting ? model.curveActivePoint : nil,
                    tint: channel.tint,
                    onChange: { model.requestRender() },
                    onCommit: { model.commit() })
            .id(channel.key)
        if targeting, let s = model.hoverSample {
            Text("Input \(Int(s.curveInput.rounded()))  Output \(Int(ToneCurveShape(model.settings.toneCurve)(s.curveInput).rounded()))")
                .font(FX.T.value)
                .foregroundStyle(FX.C.textTertiary)
        }
        // Region curve: lifts or lowers bands of tone (applied before the point curves).
        Text("Regions").font(FX.T.caption).foregroundStyle(FX.C.textTertiary).padding(.top, 4)
        ForEach(regionParams, id: \.key) { p in
            ParamSlider(spec: p, value: binding(p), onCommit: { model.commit() })
        }
    }

    /// The mixer tab ("Hue", "Saturation", "Luminance") the targeted tool works on, if it is on the mixer.
    private var targetedChannel: String? {
        guard case .hsl(let f) = model.activeTarget else { return nil }
        return f.prefix(1).uppercased() + f.dropFirst()
    }

    private func isMixer(_ name: String) -> Bool { name == "Color Mixer" || name == "B&W Mix" }

    static func isStraight(_ c: [[Double]]) -> Bool {
        c.count < 2 || c.allSatisfy { abs($0[0] - $0[1]) < 0.5 }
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
        k.append("tab=\(tabs[name] ?? "")|\(model.tool == .targeted ? targetedChannel ?? "" : "")")
        k.append("treatment=\(model.settings.treatment)")
        if isMixer(name) {
            // Targeted-adjustment highlight of the bands under the pointer.
            k.append("target=\(params.map { targetWeight($0) })")
        }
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
        // Folders first (each opens and closes), then presets in no folder.
        ForEach(app.presetFolders, id: \.self) { folder in
            let items = app.presets.filter { $0.folder == folder }
            let open = openPresetFolders.contains(folder) || items.contains { $0.id == model.appliedPreset }
            Button {
                if open { openPresetFolders.remove(folder) } else { openPresetFolders.insert(folder) }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: open ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9, weight: .bold)).foregroundStyle(FX.C.textTertiary)
                        .frame(width: 10)
                    Image(systemName: "folder").font(FX.T.caption).foregroundStyle(FX.C.textSecondary)
                    Text(folder).lineLimit(1).truncationMode(.middle).foregroundStyle(FX.C.textSecondary)
                    Spacer()
                    Text("\(items.count)").font(FX.T.caption).monospacedDigit().foregroundStyle(FX.C.textTertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(folder)
            .accessibilityValue(open ? "Expanded" : "Collapsed")
            if open {
                ForEach(items) { p in presetRow(p).padding(.leading, 16) }
            }
        }
        ForEach(app.presets.filter { $0.folder.isEmpty }) { p in presetRow(p) }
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

    @ViewBuilder private func presetRow(_ p: PresetItem) -> some View {
            Button { model.applyPreset(p.id, amount: app.presetAmount) } label: {
                HStack {
                    Text(p.name)
                        .lineLimit(1).truncationMode(.middle)
                        .foregroundStyle(model.appliedPreset == p.id ? FX.C.accent : FX.C.textPrimary)
                    if p.adapts {
                        Image(systemName: "wand.and.rays").font(FX.T.caption).foregroundStyle(FX.C.textTertiary)
                            .help("Adapts: its subject, sky, face or depth masks are found again in each photo")
                            .accessibilityLabel("Adapts to each photo")
                    }
                    Spacer()
                    if model.appliedPreset == p.id {
                        Image(systemName: "checkmark").font(FX.T.caption).foregroundStyle(FX.C.accent)
                            .accessibilityLabel("Applied")
                    } else {
                        Text("\(p.groups.count) group\(p.groups.count == 1 ? "" : "s")").font(FX.T.caption).foregroundStyle(FX.C.textTertiary)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .demoAnchor("preset.\(p.name)")
            .onHover { inside in model.previewPreset(inside ? p.id : nil, amount: app.presetAmount) }
            .help("Click to apply; hover to preview")
            .contextMenu {
                Button("Apply") { model.applyPreset(p.id, amount: app.presetAmount) }
                Button("Update with Current Settings") {
                    app.updatePreset(p.id, name: p.name, groups: p.groups, settings: model.settings)
                }
                Button("Edit…") { editingPreset = p }
                Menu("Move to Folder") {
                    ForEach(app.presetFolders.filter { $0 != p.folder }, id: \.self) { f in
                        Button(f) { app.setPresetFolder(p.id, folder: f) }
                    }
                    if !p.folder.isEmpty { Divider(); Button("No Folder") { app.setPresetFolder(p.id, folder: "") } }
                    Divider()
                    Button("New Folder…") { editingPreset = p }
                }
                Button("Duplicate") { app.duplicatePreset(p.id) }
                Button("Export…") { app.exportPreset(p) }
                Divider()
                Button("Delete Preset", role: .destructive) { app.deletePreset(p.id) }
            }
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
            // While the targeted mixer is on, the visible channel is the one a drag changes.
            let current = name == "Color Mixer" && model.tool == .targeted && targetedChannel != nil
                ? targetedChannel! : (tabs[name] ?? subs[0])
            Picker(name, selection: Binding(get: { current }, set: { tab in
                tabs[name] = tab
                // The targeted mixer follows the visible channel.
                if name == "Color Mixer", case .hsl = model.target { model.target = .hsl(tab.lowercased()) }
            })) {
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
                if isMixer(name) {
                    ParamSlider(spec: p, value: binding(p), onCommit: { model.commit() }).background(targetHighlight(p))
                } else {
                    ParamSlider(spec: p, value: binding(p), onCommit: { model.commit() })
                }
            }
        }
        ForEach(params.filter { $0.subsection == nil }, id: \.key) { p in
            if isMixer(name) {
                ParamSlider(spec: p, value: binding(p), onCommit: { model.commit() }).background(targetHighlight(p))
            } else {
                ParamSlider(spec: p, value: binding(p), onCommit: { model.commit() })
            }
        }
    }

    private func collapsible<C: View>(_ title: String, modified: Bool = false, onReset: (() -> Void)? = nil,
                                      accessory: AnyView? = nil,
                                      @ViewBuilder content: @escaping () -> C) -> some View {
        PanelSection(title: displayTitle(title),
                     isExpanded: Binding(get: { expanded.contains(title) },
                                         set: { if $0 { expanded.insert(title) } else { expanded.remove(title) } }),
                     isModified: modified, onReset: onReset, accessory: accessory, content: content)
            .environment(\.sectionNotes, model.sectionNotes[title] ?? [])
            .environment(\.showEvidence, { model.showClipping.toggle() })
            .environment(\.markerLive, model.markerLive)
    }

    /// Band rows a targeted drag will move, tinted by their share (no motion: it follows the pointer).
    @ViewBuilder private func targetHighlight(_ p: ParamSpec) -> some View {
        let w = targetWeight(p)
        if w > 0.12 {
            RoundedRectangle(cornerRadius: FX.R.sm)
                .fill(FX.C.accent.opacity(0.06 + 0.12 * w))
                .padding(.horizontal, -6)
        }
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
    @State private var folder = ""
    @State private var groups: Set<String> = Set(DevelopSchema.shared.groups.filter(\.look).map(\.id))
    @State private var takeValues = false

    var body: some View {
        Form {
            TextField("Preset name", text: $name)
            HStack {
                TextField("Folder (optional)", text: $folder)
                if !app.presetFolders.isEmpty {
                    Menu("") {
                        ForEach(app.presetFolders, id: \.self) { f in Button(f) { folder = f } }
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .accessibilityLabel("Choose a folder")
                }
            }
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
            if let e = editing { name = e.name; folder = e.folder; groups = Set(e.groups) }
        }
        .formStyle(.grouped)
        .frame(width: 340)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    let ordered = DevelopSchema.shared.groups.map(\.id).filter { groups.contains($0) }
                    if let e = editing {
                        app.updatePreset(e.id, name: name, groups: ordered, settings: takeValues ? settings : nil,
                                         folder: folder)
                    } else {
                        app.savePreset(name: name, groups: ordered, settings: settings, folder: folder)
                    }
                    dismiss()
                }
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || groups.isEmpty)
            }
        }
    }
}
