import SwiftUI

/// Dev-only component gallery (PE_GALLERY=1; PE_GALLERY_WORST=1 starts on the worst case).
/// Every DesignSystem component on the canvas, fed either demo data or worst-case data through
/// the same inputs the app uses (break-ui: change the data, not the component).
struct GalleryView: View {
    @State private var worst = ProcessInfo.processInfo.environment["PE_GALLERY_WORST"] != nil
    @State private var mode: ViewMode = .single
    @State private var open = true
    @State private var values: [String: Double] = [:]
    @State private var curve: [[Double]] = []
    @StateObject private var live = OnPhotoState()
    /// Dev only, for the demo reel: PE_GALLERY_SCROLL=<points> shifts the content up so a window
    /// snapshot (clamped to the screen's height) can capture the gallery in strips.
    private let scrollY = Double(ProcessInfo.processInfo.environment["PE_GALLERY_SCROLL"] ?? "") ?? 0

    private var d: GalleryData { worst ? .worst : .demo }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: FX.S.s6) {
                HStack {
                    Text("Fixtone components").font(FX.T.display).foregroundStyle(FX.C.textPrimary)
                    Spacer()
                    Picker("Data", selection: $worst) {
                        Text("Demo").tag(false)
                        Text("Worst case").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 220)
                    .help("Dev only: swaps the data fed to every component")
                }
                VStack(alignment: .leading, spacing: FX.S.s2) {
                    Text("On-photo tools").font(FX.T.section).foregroundStyle(FX.C.textTertiary)
                    HStack(alignment: .top, spacing: FX.S.s6) {
                        // A narrow photo (a portrait crop in a small window) is where the HUD has least room.
                        VStack(alignment: .leading, spacing: FX.S.s3) {
                            ForEach(Array(d.huds.enumerated()), id: \.offset) { _, h in HUDChip(hud: h).fixedSize() }
                        }
                        .padding(FX.S.s3)
                        .frame(width: 360, alignment: .topLeading)
                        .background(RoundedRectangle(cornerRadius: FX.R.xs).fill(FX.C.surface2))
                        VStack(alignment: .leading, spacing: FX.S.s3) {
                            ReadoutRow(live: live)
                            CurveEditor(points: $curve, marker: d.curveMarker, onChange: {}, onCommit: {})
                        }
                        .padding(FX.S.s3)
                        .frame(width: FX.S.inspectorWidth)
                        .fxPanel()
                    }
                }
                row("Buttons") {
                    Button("Export \(d.count) Photos") {}.buttonStyle(FXButtonStyle(kind: .primary))
                    Button("Build Previews") {}.buttonStyle(FXButtonStyle())
                    Button("Cancel") {}.buttonStyle(FXButtonStyle(kind: .secondary))
                }
                row("Buttons, quieter") {
                    Button("Reset All") {}.buttonStyle(FXButtonStyle(kind: .ghost))
                    Button("Remove from Library") {}.buttonStyle(FXButtonStyle(kind: .danger))
                    Button("Paste Settings") {}.buttonStyle(FXButtonStyle()).disabled(true)
                }
                row("Icon buttons and capsule") {
                    ControlCapsule {
                        FXIconButton(systemImage: "tag", label: "Keywords", shortcut: "⌘K", on: true, small: true) {}
                        FXIconButton(systemImage: "square.and.arrow.down", label: "Import", small: true) {}
                        FXIconButton(systemImage: "square.and.arrow.up", label: "Export", small: true) {}
                    }
                    FXIconButton(systemImage: "arrow.uturn.backward", label: "Undo", shortcut: "⌘Z") {}
                    FXIconButton(systemImage: "arrow.uturn.forward", label: "Redo", shortcut: "⇧⌘Z") {}.disabled(true)
                    ModeSwitcher(mode: $mode)
                }
                row("Window title") {
                    WindowTitle(name: d.fileName, source: d.source, count: d.position).frame(width: 300, alignment: .leading)
                }
                row("Marks") {
                    ForEach(["red", "yellow", "green", "blue", "purple"], id: \.self) { LabelDot(label: $0) }
                    FlagBadge(flag: "picked")
                    FlagBadge(flag: "rejected")
                    RatingView(rating: 0)
                    RatingView(rating: 5)
                    PhotoBadge { Image(systemName: "square.stack.3d.up"); Text(d.stack) }
                    PhotoBadge(tint: FX.C.warning) { Image(systemName: "exclamationmark.triangle.fill"); Text("Missing") }
                }
                HStack(alignment: .top, spacing: FX.S.s6) {
                    VStack(alignment: .leading, spacing: 0) {
                        HistogramView(image: nil, exif: d.exif)
                        PanelSection(title: d.sectionTitle, isExpanded: $open, isModified: true, onReset: { values = [:] }) {
                            ForEach(d.sliders, id: \.key) { s in
                                ParamSlider(spec: s, value: Binding(get: { values[s.key] ?? d.initial[s.key] ?? s.default },
                                                                    set: { values[s.key] = $0 }), onCommit: {})
                            }
                        }
                        PanelSection(title: "Definition & Color", isExpanded: .constant(false)) { EmptyView() }
                    }
                    .frame(width: FX.S.inspectorWidth)
                    .padding(.bottom, FX.S.s3)
                    .fxPanel()
                    VStack(alignment: .leading, spacing: FX.S.s4) {
                        Toast(kind: .progress, title: "Importing \(d.progress)", progress: 0.32)
                        Toast(kind: .success, title: "Exported \(d.count) photos", detail: d.exportDetail) {
                            Button("Show") {}.buttonStyle(FXButtonStyle(kind: .ghost, small: true))
                        }
                        Toast(kind: .error, title: "The original file can't be found", detail: d.missingDetail)
                    }
                }
                HStack(alignment: .top, spacing: FX.S.s6) {
                    EmptyLibraryView {}.frame(width: 440).background(RoundedRectangle(cornerRadius: FX.R.lg).strokeBorder(FX.C.borderSubtle))
                    NoMatchesView(action: {}).frame(width: 380).background(RoundedRectangle(cornerRadius: FX.R.lg).strokeBorder(FX.C.borderSubtle))
                }
            }
            .padding(.horizontal, FX.S.s8)
            .padding(.top, 44)  // clear of the title bar (no toolbar in the gallery window)
            .padding(.bottom, FX.S.s8)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .offset(y: -scrollY)
        }
        .background(FX.C.canvas)
        .onChange(of: worst) { values = [:]; loadOnPhoto() }
        .onAppear { loadOnPhoto() }
    }

    private func loadOnPhoto() {
        curve = d.curve
        live.readout = PixelReadout(rgb: d.readoutRGB)
    }

    private func row<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: FX.S.s2) {
            Text(title).font(FX.T.section).foregroundStyle(FX.C.textTertiary)
            HStack(spacing: FX.S.s3) { content() }
        }
    }
}

/// Demo and worst-case inputs. Worst-case values are things real people produce: camera names,
/// localised labels, the 10,000-photo library, the parameter limits from the develop schema.
private struct GalleryData {
    let fileName, source, position, count, stack, progress, sectionTitle, exportDetail, missingDetail: String
    let exif: [String]
    let sliders: [ParamSpec]
    let initial: [String: Double]
    var huds: [OnPhotoHUD] = []
    var readoutRGB: [Double] = [0.5, 0.5, 0.5]
    var curve: [[Double]] = []
    var curveMarker: Double? = nil

    static let exposure = ParamSpec(key: "exposure", label: "Exposure", group: "light", min: -5, max: 5, step: 0.01, default: 0, precision: 2)
    static let temperature = ParamSpec(key: "temperature", label: "Temperature", group: "whiteBalance", min: 2000, max: 50000, step: 50, default: 5500, precision: 0)
    static let tint = ParamSpec(key: "tint", label: "Tint", group: "whiteBalance", min: -150, max: 150, step: 1, default: 0, precision: 0)
    static let hue = ParamSpec(key: "hue", label: "Hue", group: "colour", hue: true, min: 0, max: 360, step: 1, default: 0, precision: 0)

    static let demo = GalleryData(
        fileName: "Pentax-K-1.PEF", source: "All Photographs", position: "7 of 14", count: "12", stack: "2",
        progress: "412 of 1,280", sectionTitle: "Light", exportDetail: "Saved to Desktop/Exports",
        missingDetail: "Showing a saved preview. Reconnect the drive that holds Pentax-K-1.PEF, then open it again.",
        exif: ["ISO 100", "31\u{2009}mm", "f/8", "1/250\u{2009}s"],
        sliders: [exposure, temperature, tint, hue,
                  ParamSpec(key: "contrast", label: "Contrast", group: "light", min: -100, max: 100, step: 1, default: 0, precision: 0)],
        initial: ["exposure": 0.35, "temperature": 5600, "tint": -11, "hue": 210, "contrast": 18],
        huds: [OnPhotoHUD(title: "Saturation", value: "Red +9 · Orange +23", hint: "Esc cancels", anchor: .zero),
               OnPhotoHUD(title: "White balance", value: "4,870\u{2009}K  +6", anchor: .zero)],
        readoutRGB: [0.576, 0.494, 0.427],
        curve: [[0, 0], [64, 52], [190, 206], [255, 255]],
        curveMarker: 142)

    static let worst = GalleryData(
        fileName: "DSC_2026_11_27_wedding_reception_ceremony_final_edit_v12_FINAL_really_final_for_client_approval.NEF",
        source: "A ridiculously long collection name that keeps going and going past any sidebar width",
        position: "9,999 of 10,000", count: "10,000", stack: "999", progress: "9,999 of 10,000",
        sectionTitle: "Farbmischer und Luminanzrauschreduzierung",
        exportDetail: "1 skipped · 3 failed: /Volumes/EOS_DIGITAL/DCIM/100CANON/東京タワー夜景_🌃✨_パノラマ.ARW: unsupported compression",
        missingDetail: "Showing a saved preview. Reconnect the drive that holds 東京タワー夜景_🌃✨_パノラマ.ARW, or move the file back, then open it again.",
        exif: ["ISO 102400", "—", "f/1.2", "1/32000\u{2009}s"],
        sliders: [exposure, temperature, tint, hue,
                  ParamSpec(key: "lnr", label: "Luminanzrauschreduzierung Detailschwelle", group: "detail", min: 0, max: 100, step: 1, default: 0, precision: 0)],
        initial: ["exposure": -5, "temperature": 50000, "tint": 150, "hue": 360, "lnr": 100],
        huds: [OnPhotoHUD(title: "Saturation", value: "Magenta \u{2212}100 · Purple \u{2212}100", hint: "Esc cancels", anchor: .zero),
               OnPhotoHUD(title: "Can't use this area", hint: "Pick a neutral area with detail, not a highlight or deep shadow",
                          kind: .warning, anchor: .zero),
               OnPhotoHUD(title: "White balance", value: "25,000\u{2009}K  \u{2212}150", hint: "\u{2325} keeps the picker", anchor: .zero)],
        readoutRGB: [1, 1, 1],
        // 16 points, as a preset imported from another editor can carry, with a duplicate input.
        curve: [[0, 30], [16, 10], [32, 60], [48, 20], [64, 90], [80, 40], [96, 120], [96, 125], [128, 90], [144, 170],
                [160, 120], [176, 210], [192, 150], [208, 240], [224, 190], [255, 255]],
        curveMarker: 255)
}
