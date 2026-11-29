import SwiftUI

/// Dev-only component gallery (PE_GALLERY=1; PE_GALLERY_WORST=1 starts on the worst case).
/// Every DesignSystem component on the canvas, fed either demo data or worst-case data through
/// the same inputs the app uses (break-ui: change the data, not the component).
struct GalleryView: View {
    @State private var worst = ProcessInfo.processInfo.environment["PE_GALLERY_WORST"] != nil
    @State private var mode: ViewMode = .loupe
    @State private var open = true
    @State private var values: [String: Double] = [:]

    private var d: GalleryData { worst ? .worst : .demo }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: FX.S.s6) {
                HStack {
                    Text("Fixer components").font(FX.T.display).foregroundStyle(FX.C.textPrimary)
                    Spacer()
                    Picker("Data", selection: $worst) {
                        Text("Demo").tag(false)
                        Text("Worst case").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 220)
                    .help("Dev only: swaps the data fed to every component")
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
                        PanelSection(title: "Presence", isExpanded: .constant(false)) { EmptyView() }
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
        }
        .background(FX.C.canvas)
        .onChange(of: worst) { values = [:] }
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
        initial: ["exposure": 0.35, "temperature": 5600, "tint": -11, "hue": 210, "contrast": 18])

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
        initial: ["exposure": -5, "temperature": 50000, "tint": 150, "hue": 360, "lnr": 100])
}
