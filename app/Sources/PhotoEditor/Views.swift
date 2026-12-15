import AppKit
import SwiftUI

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Needed when launched as a bare executable (e.g. `swift run`); harmless inside an .app bundle.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        // Previews are converted to the display's colour space on the render thread; keep it current.
        DisplayColor.update()
        for name in [NSApplication.didChangeScreenParametersNotification, NSWindow.didChangeScreenNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { DisplayColor.update() }
            }
        }

        // Development aid: PE_WINDOW_SIZE=1280x800 sizes the main window's content at launch, so README and
        // UI snapshots don't depend on a saved window frame.
        let sizeParts = (ProcessInfo.processInfo.environment["PE_WINDOW_SIZE"] ?? "").split(separator: "x").compactMap { Double($0) }
        if sizeParts.count == 2 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                guard let w = NSApp.windows.first(where: { $0.isVisible && $0.sheetParent == nil }) else { return }
                w.setContentSize(NSSize(width: sizeParts[0], height: sizeParts[1]))
                w.center()
            }
        }

        // Development aid: PE_SNAPSHOT=/path/out.png renders the app's own window to a PNG after
        // PE_SNAPSHOT_DELAY seconds (default 6) and quits. Used for UI smoke tests; needs no permissions.
        let env = ProcessInfo.processInfo.environment
        if let out = env["PE_SNAPSHOT"] {
            let delay = Double(env["PE_SNAPSHOT_DELAY"] ?? "") ?? 6
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                Self.snapshot(to: URL(fileURLWithPath: out))
                exit(0) // terminate() is refused while a sheet is open
            }
        }
    }

    static func snapshot(to url: URL) {
        let main = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil && $0.sheetParent == nil })
        // Render the whole window's layer tree (includes toolbar, inspector and other layer-backed
        // content that cacheDisplay can miss); fall back to cacheDisplay.
        guard let window = main?.attachedSheet ?? main, let content = window.contentView else { return }
        let view = content.superview ?? content
        let scale = window.backingScaleFactor
        let size = view.bounds.size
        if let layer = view.layer,
           let ctx = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale),
                               bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                               bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue) {
            ctx.scaleBy(x: scale, y: scale)
            if !view.isFlipped {} else { ctx.translateBy(x: 0, y: size.height); ctx.scaleBy(x: 1, y: -1) }
            layer.render(in: ctx)
            if let cg = ctx.makeImage() {
                try? NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])?.write(to: url)
                return
            }
        }
        guard let rep = content.bitmapImageRepForCachingDisplay(in: content.bounds) else { return }
        content.cacheDisplay(in: content.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
struct PhotoEditorApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var state = AppState()

    /// Moves the models folder and the API key over from the old name before anything reads them.
    init() { BrandMigration.run() }

    var body: some Scene {
        WindowGroup("Fixtone") {
            Group {
                if ProcessInfo.processInfo.environment["PE_GALLERY"] != nil { GalleryView() }
                // PE_SHOW_SETTINGS=1: the Settings window's content in the main window (UI snapshots).
                else if ProcessInfo.processInfo.environment["PE_SHOW_SETTINGS"] != nil { AISettingsView(analysis: state.analysis).frame(width: 640, height: 600).tint(FX.C.accent) }
                else { ContentView() }
            }
                .environmentObject(state)
                .frame(minWidth: 980, minHeight: 620)
                .preferredColorScheme(.dark)
                .tint(FX.C.accent)
        }
        .windowToolbarStyle(.unified(showsTitle: false))
        .commands {
            CommandGroup(after: .newItem) {
                Button("Import Photos…") { state.showImport = true }
                    .keyboardShortcut("i", modifiers: [.command, .shift])
                Button("Build Previews") { state.buildPreviews() }
                    .help("Render full-size previews for the selected photos (or all shown) in the background")
                Button("Export…") { state.showExport = true }
                    .keyboardShortcut("e", modifiers: [.command, .shift])
                    .disabled(state.exportTargets.isEmpty)
            }
            CommandGroup(after: .toolbar) {
                // ⌘+ and ⌘− zoom the photo in Develop and resize thumbnails in the library.
                if state.mode == .single, let dev = state.develop {
                    Button("Zoom In") { dev.zoomStep(1) }
                        .keyboardShortcut("=", modifiers: .command)
                    Button("Zoom Out") { dev.zoomStep(-1) }
                        .keyboardShortcut("-", modifiers: .command)
                    Button("Fit") { dev.zoomTo(nil) }
                        .keyboardShortcut("0", modifiers: .command)
                    Button("Actual Size") { dev.zoomTo(1) }
                        .keyboardShortcut("1", modifiers: .command)
                } else {
                    Button("Larger Thumbnails") { state.thumbSize = min(360, state.thumbSize + 40) }
                        .keyboardShortcut("=", modifiers: .command)
                    Button("Smaller Thumbnails") { state.thumbSize = max(100, state.thumbSize - 40) }
                        .keyboardShortcut("-", modifiers: .command)
                }
            }
            CommandGroup(replacing: .undoRedo) {
                Button("Undo Edit") { state.undo() }.keyboardShortcut("z", modifiers: .command)
                Button("Redo Edit") { state.redo() }.keyboardShortcut("z", modifiers: [.command, .shift])
            }
            CommandMenu("Photo") {
                Button("Copy Settings") { state.copiedSettings = state.developSession()?.settings }
                    .keyboardShortcut("c", modifiers: [.command, .shift])
                Button("Paste Settings") { state.pasteSettings() }
                    .keyboardShortcut("v", modifiers: [.command, .shift])
                    .disabled(state.copiedSettings == nil)
                Divider()
                // Develop only: turns the photo you are editing.
                Button("Rotate Left") { state.develop?.rotate(clockwise: false) }
                    .keyboardShortcut("[", modifiers: .command)
                    .disabled(state.mode != .single || state.develop == nil)
                Button("Rotate Right") { state.develop?.rotate(clockwise: true) }
                    .keyboardShortcut("]", modifiers: .command)
                    .disabled(state.mode != .single || state.develop == nil)
                Divider()
                // ⌘K asks Assist in Develop (where the Ask field is) and opens keywords in Library.
                if state.mode == .single {
                    Button("Describe an Edit…") { state.askFocusRequest += 1 }
                        .keyboardShortcut("k", modifiers: .command)
                    Button("Keywords…") { state.showKeywords.toggle() }
                } else {
                    Button("Keywords…") { state.showKeywords.toggle() }
                        .keyboardShortcut("k", modifiers: .command)
                }
                Button("New Version") { state.createVersions(state.exportTargets) }
                    .keyboardShortcut("'", modifiers: .command)
                    .disabled(state.exportTargets.isEmpty)
                Button("Group into Stack") { state.stack(state.exportTargets) }
                    .keyboardShortcut("g", modifiers: .command)
                    .disabled(state.exportTargets.count < 2)
                Button("Remove from Stack") { state.unstack(state.exportTargets) }
                    .keyboardShortcut("g", modifiers: [.command, .shift])
                    .disabled(state.exportTargets.isEmpty)
                Divider()
                Button("Lineup") { state.enterLineup() }
                    .help("Compare 2-8 photos side by side (N)")
                    .disabled(state.images.count < 2)
                Button("Match Exposure and Colour…") { state.showMatch = true }
                    .disabled(state.selection.count < 2)
                    .help("Make the selected photos match one of them")
                Button("Find Similar Shots…") { state.findSimilarShots() }
                    .disabled(state.findingSimilar || state.images.count < 2)
                Divider()
                Button("Remove from Library…") { state.confirmRemove = state.exportTargets }
                    .keyboardShortcut(.delete, modifiers: .command)
                    .disabled(state.exportTargets.isEmpty)
            }
        }
        Settings {
            SettingsView().environmentObject(state)
        }
    }
}

// MARK: - Main layout

struct ContentView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        NavigationSplitView {
            SidebarView()
        } detail: {
            Group {
                if state.mode == .single, state.focusedItem != nil {
                    SingleView()
                } else if state.mode == .lineup, state.lineupIds.count >= 2 {
                    LineupView()
                } else {
                    GridView()
                }
            }
            .background(FX.C.canvas)
            .toolbar {
                ToolbarItem(placement: .navigation) { titleBlock }
                ToolbarItem(placement: .principal) {
                    ModeSwitcher(mode: Binding(get: { state.mode },
                                               set: { $0 == .single ? state.enterDevelop() : (state.mode = .grid) }),
                                 canDevelop: !state.images.isEmpty)
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    AnalysisPill(service: state.analysis)
                    if state.mode == .grid { libraryTools }
                    ControlCapsule {
                        FXIconButton(systemImage: "tag", label: "Keywords", shortcut: "⌘K", on: state.showKeywords, small: true) { state.showKeywords.toggle() }
                        FXIconButton(systemImage: "square.and.arrow.down", label: "Import", shortcut: "⇧⌘I", small: true) { state.showImport = true }
                        // While the keywords inspector narrows the toolbar, Export joins the capsule so it never overflows.
                        if state.showKeywords {
                            FXIconButton(systemImage: "square.and.arrow.up", label: "Export", shortcut: "⇧⌘E", small: true) { state.showExport = true }
                                .disabled(state.exportTargets.isEmpty)
                        }
                    }
                    if !state.showKeywords {
                        Button { state.showExport = true } label: { Label("Export", systemImage: "square.and.arrow.up").labelStyle(.titleAndIcon) }
                            .buttonStyle(FXButtonStyle(kind: .primary))
                            .disabled(state.exportTargets.isEmpty)
                            .help("Export the selected photos (⇧⌘E)")
                    }
                }
            }
            .toolbarBackground(FX.C.canvas, for: .windowToolbar)
            .background(HiddenWindowTitle())
        }
        .onChange(of: state.sidebar) { state.reload() }
        .onChange(of: state.minRating) { state.reload() }
        .onChange(of: state.searchText) { state.reload() }
        .onChange(of: state.sort) { state.reload() }
        .onChange(of: state.descending) { state.reload() }
        .onChange(of: state.collapseStacks) { state.reload() }
        .onChange(of: state.flagFilter) { state.reload() }
        .onChange(of: state.labelFilter) { state.reload() }
        .onChange(of: state.aiFilter) { state.reload() }
        .task { state.analysis.attach(state) }
        .sheet(isPresented: $state.showMatch) { MatchSheet() }
        .sheet(item: Binding(get: { state.similarGroups.map { SimilarSheetItem(groups: $0) } },
                             set: { if $0 == nil { state.similarGroups = nil } })) { SimilarShotsSheet(groups: $0.groups) }
        .searchable(text: $state.searchText, placement: .toolbar, prompt: "Search names, keywords, cameras")
        .inspector(isPresented: $state.showKeywords) { KeywordPanel().inspectorColumnWidth(min: 240, ideal: 280, max: 400) }
        .sheet(item: $state.collectionSheet) { CollectionSheetView(sheet: $0) }
        .sheet(item: $state.keywordRename) { k in RenameKeywordSheet(keyword: k) }
        .alert("Remove from Library?", isPresented: Binding(get: { state.confirmRemove != nil },
                                                           set: { if !$0 { state.confirmRemove = nil } })) {
            Button("Remove", role: .destructive) {
                if let ids = state.confirmRemove { state.removeFromLibrary(ids) }
                state.confirmRemove = nil
            }
            Button("Cancel", role: .cancel) { state.confirmRemove = nil }
        } message: {
            Text("\(state.confirmRemove?.count ?? 0) photo(s) will be removed from the library with their edits. The files on disk are not touched. Removing an original also removes its versions.")
        }
        .sheet(isPresented: $state.showImport) { ImportSheet() }
        .sheet(isPresented: $state.showExport) { ExportSheet() }
        .overlay(alignment: .top) { ToastCenter() }
        .alert("Error", isPresented: .constant(state.errorMessage != nil)) {
            Button("OK") { state.errorMessage = nil }
        } message: { Text(state.errorMessage ?? "") }
        .sheet(item: Binding(get: { state.presetImport.flatMap { $0.isClean ? nil : $0 } },
                             set: { if $0 == nil { state.presetImport = nil } })) { PresetImportSheet(result: $0) }
    }

    /// Where am I: the photo in Develop, the source in Library (count in its own slot).
    @ViewBuilder private var titleBlock: some View {
        if state.mode == .lineup {
            WindowTitle(name: "Lineup", source: state.sourceTitle, count: "\(state.lineupIds.count) photos")
        } else if state.mode == .single, let item = state.focusedItem {
            let i = (state.images.firstIndex { $0.id == item.id } ?? 0) + 1
            WindowTitle(name: item.displayName, source: state.sourceTitle, count: "\(i) of \(state.images.count.formatted())")
        } else {
            WindowTitle(name: state.sourceTitle, source: "\(state.images.count.formatted()) photos",
                        count: state.selection.count > 1 ? "\(state.selection.count) selected" : nil)
        }
    }

    /// Library-only toolbar tools (filters, sort, thumbnail size).
    @ViewBuilder var libraryTools: some View {
            Menu {
                Picker("Sort by", selection: $state.sort) {
                    Text("Capture Time").tag("captureTime")
                    Text("File Name").tag("fileName")
                    Text("Rating").tag("rating")
                    Text("Import Order").tag("imported")
                }
                Toggle("Descending", isOn: $state.descending)
                Divider()
                Toggle("Collapse Stacks", isOn: $state.collapseStacks)
            } label: { Label("Sort", systemImage: "arrow.up.arrow.down") }
    }
}

struct SidebarView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        List(selection: $state.sidebar) {
            Section("Library") {
                Label("All Photographs", systemImage: "photo.on.rectangle").tag(SidebarItem.all)
            }
            CollectionsSection()
            KeywordsSection()
            Section("Folders") {
                ForEach(state.folders) { f in
                    HStack {
                        Label { Text(f.displayName).lineLimit(1) } icon: { Image(systemName: "folder") }
                        Spacer()
                        SidebarCount(value: Int64(f.imageCount))
                    }
                    .help(f.path)
                    .tag(SidebarItem.folder(f.id))
                }
            }
        }
        .listStyle(.sidebar)
        .navigationSplitViewColumnWidth(min: 200, ideal: 232, max: 320)
    }
}

// MARK: - Grid

struct GridView: View {
    @EnvironmentObject var state: AppState
    @FocusState private var focused: Bool

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: state.thumbSize, maximum: state.thumbSize * 1.4), spacing: FX.S.s4)],
                          spacing: FX.S.s4) {
                    ForEach(state.images) { item in
                        ThumbCell(item: item, selected: state.selection.contains(item.id))
                            .id(item.id)
                            .onTapGesture(count: 2) { state.select(item.id); state.mode = .single }
                            .onTapGesture {
                                let mods = NSEvent.modifierFlags
                                state.select(item.id, extend: mods.contains(.shift), toggle: mods.contains(.command))
                            }
                    }
                }
                .padding(FX.S.s4)
            }
            .background(FX.C.canvas)
            .overlay {
                if state.images.isEmpty && state.importProgress == nil {
                    if state.filtersActive {
                        NoMatchesView { state.clearFilters() }
                    } else if state.sidebar == .all || state.sidebar == nil {
                        EmptyLibraryView { state.showImport = true }
                    } else {
                        NoMatchesView(title: "Nothing here yet", message: "Drag photos onto \(state.sourceTitle) in the sidebar to add them.", action: nil)
                    }
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                // A filter bar over an empty library is noise; it returns once there is something to filter.
                if !state.images.isEmpty || state.filtersActive { FilterBar() }
            }
            .focusable()
            .focused($focused)
            .focusEffectDisabled()
            .onAppear { focused = true }
            .onKeyPress(.leftArrow) { state.move(by: -1); return .handled }
            .onKeyPress(.rightArrow) { state.move(by: 1); return .handled }
            .onKeyPress(.upArrow) { state.move(by: -columns); return .handled }
            .onKeyPress(.downArrow) { state.move(by: columns); return .handled }
            .onKeyPress(.return) { if state.focused != nil { state.mode = .single }; return .handled }
            .onKeyPress(.space) { if state.focused != nil { state.mode = .single }; return .handled }
            .onKeyPress { press in state.handleKey(press.characters) ? .handled : .ignored }
            .onChange(of: state.focused) { _, id in
                // No animation: focus moves by arrow keys, and keyboard actions never animate.
                if let id { proxy.scrollTo(id) }
            }
        }
    }

    /// Approximate column count for up/down navigation.
    private var columns: Int {
        let width = (NSApp.keyWindow?.contentView?.bounds.width ?? 1200) - 260
        return max(1, Int(width / (state.thumbSize + 10)))
    }
}

struct ThumbCell: View {
    @EnvironmentObject var state: AppState
    let item: ImageItem
    let selected: Bool
    @State private var image: NSImage?
    @State private var hovering = false
    @State private var missing = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isFocused: Bool { state.focused == item.id }
    private var rejected: Bool { item.flag == "rejected" }

    var body: some View {
        VStack(spacing: 4) {
            ZStack {
                if let image {
                    Image(nsImage: image).resizable().scaledToFit()
                        .transition(.opacity)
                        .clipShape(RoundedRectangle(cornerRadius: FX.R.xs))
                        .shadow(color: FX.C.photoShadow, radius: 1, y: 1)
                        .opacity(rejected ? 0.32 : 1)
                        .saturation(rejected ? 0.2 : 1)
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: state.thumbSize * 0.72)
            .overlay(alignment: .topLeading) { FlagBadge(flag: item.flag).padding(4) }
            .overlay(alignment: .bottomLeading) {
                HStack(spacing: 4) {
                    ThumbBadges(item: item)
                    AnalysisBadgeRow(badges: item.analysis)
                    if missing {
                        PhotoBadge(tint: FX.C.warning) { Image(systemName: "exclamationmark.triangle.fill"); Text("Missing") }
                            .help("The original file can't be found at \(item.path)")
                    }
                }
                .padding(4)
            }
            HStack(spacing: 6) {
                LabelDot(label: item.label)
                Text(middleTruncated(item.displayName, max: 30))
                    .font(FX.T.caption)
                    .foregroundStyle(FX.C.textTertiary)
                    .lineLimit(1)
                Spacer(minLength: 2)
                // Unrated photos show no stars until hover or focus (audit 9).
                if item.rating > 0 || hovering || isFocused { RatingView(rating: item.rating) }
            }
            .frame(height: 18)
            .padding(.horizontal, 2)
            .demoAnchor("cellfoot.\(item.name)")
        }
        .padding(EdgeInsets(top: 8, leading: 8, bottom: 4, trailing: 8))
        .background(RoundedRectangle(cornerRadius: FX.R.md).fill(isFocused || hovering ? FX.C.surface3 : FX.C.surface2))
        .overlay(RoundedRectangle(cornerRadius: FX.R.md)
            .strokeBorder(FX.C.accent, lineWidth: isFocused ? 2 : (selected ? 1 : 0)))
        .onHover { hovering = $0 }
        .contextMenu { PhotoContextMenu(item: item) }
        .draggable(String(item.id))
        .help("\(item.displayName)\n\(item.camera ?? "")  \(item.exposureSummary)")
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .task(id: "\(item.id)-\(state.thumbVersion[item.id, default: 0])") {
            let start = Date()
            let loaded = await state.thumbnail(item.id)
            // Fade only when the image arrives late; cached thumbnails appear at once.
            let late = Date().timeIntervalSince(start) > 0.05 && image == nil && !reduceMotion
            withAnimation(late ? FX.M.hover : nil) { image = loaded }
            missing = !FileManager.default.fileExists(atPath: item.path)
        }
    }
}

func labelColor(_ l: String) -> Color {
    switch l {
    case "red": return .red
    case "yellow": return .yellow
    case "green": return .green
    case "blue": return .blue
    default: return .purple
    }
}

// MARK: - Single photo

struct SingleView: View {
    @EnvironmentObject var state: AppState
    @State private var height: CGFloat = 800

    var body: some View {
        if let model = state.developSession() {
            let inset = FX.S.panelInset
            ZStack(alignment: .topTrailing) {
                FX.C.canvas
                // The photo is padded clear of both panels: glass never covers the image.
                SingleImage(model: model)
                    .padding(.trailing, FX.S.inspectorWidth + inset * 2)
                    .padding(.bottom, FX.S.dockHeight + inset * 2)
                DevelopPanel(model: model)
                    .environment(\.inspectorHeight, height - FX.S.panelInset * 2)
                    .frame(width: FX.S.inspectorWidth)
                    .fxPanel()
                    .padding(inset)
                FilmstripDock()
                    .padding(.leading, inset)
                    .padding(.trailing, FX.S.inspectorWidth + inset * 2)
                    .padding(.bottom, inset)
                    .frame(maxHeight: .infinity, alignment: .bottom)
            }
            .id(model.item.id)
            .background(GeometryReader { g in
                Color.clear.onAppear { height = g.size.height }.onChange(of: g.size.height) { _, h in height = h }
            })
        }
    }
}

struct SingleImage: View {
    @EnvironmentObject var state: AppState
    @ObservedObject var model: DevelopModel
    @FocusState private var focused: Bool
    @State private var fallback: NSImage?
    @State private var missing = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let item = model.item
        ZStack(alignment: .bottom) {
            FX.C.canvas
            Group {
                if model.zoomed && !model.cropping && !model.maskEditing && model.image != nil {
                    ZoomView(model: model, zoom: model.zoom).padding(.bottom, 36)
                } else if let image = model.image ?? fallback {
                    Image(nsImage: image).resizable().scaledToFit()
                        .demoAnchor("photo")
                        .overlay {
                            if model.maskEditing && !model.cropping && model.image != nil {
                                MaskCanvas(model: model)
                            }
                            if !model.maskEditing && !model.cropping && model.image != nil {
                                // Drag a box to ask Assist about part of the photo (⌥ keeps the box as drawn);
                                // a click narrows a selection, or zooms to 1:1 at that point.
                                GeometryReader { g in
                                    let frac = { (p: CGPoint) in CGPoint(x: p.x / g.size.width, y: p.y / g.size.height) }
                                    Color.clear.contentShape(Rectangle())
                                        .gesture(DragGesture(minimumDistance: 0)
                                            .onChanged { v in
                                                if hypot(v.translation.width, v.translation.height) > 4 {
                                                    model.selectionDragChanged(start: frac(v.startLocation), current: frac(v.location))
                                                }
                                            }
                                            .onEnded { v in
                                                let flags = NSEvent.modifierFlags
                                                if hypot(v.translation.width, v.translation.height) <= 4 {
                                                    if !model.selectionClick(at: frac(v.location), add: flags.contains(.shift), subtract: flags.contains(.option)) {
                                                        model.setZoom(true, at: frac(v.location))
                                                    }
                                                } else {
                                                    model.selectionDragEnded(start: frac(v.startLocation), end: frac(v.location), plain: flags.contains(.option))
                                                }
                                            })
                                }
                            }
                            if !model.maskEditing && !model.cropping, let shown = model.image {
                                // On-photo tools; with no tool it only tracks hover and lets clicks through.
                                OnPhotoOverlay(model: model, image: shown)
                            }
                            if model.compare == .split && !model.maskEditing && !model.cropping, let before = model.beforeImage {
                                let labels = model.compareLabels
                                CompareSplitOverlay(live: model.compareLive, before: before,
                                                    beforeLabel: labels.before, afterLabel: labels.after)
                                    .equatable()
                            }
                            if model.compare != .original && !model.maskEditing && !model.cropping && model.image != nil {
                                if !DevFlags.perfOff.contains("selection") {
                                    AssistSelectionOverlay(model: model, version: model.selectionVersion, isResult: model.assist.phase == .result,
                                                           thinking: model.assist.phase == .thinking,
                                                           crop: model.assist.phase == .result && !model.assist.off.contains("crop") ? model.assist.proposal?.crop : nil,
                                                           live: model.selectionLive)
                                        .equatable()
                                }
                                if !DevFlags.perfOff.contains("markers") { AssistMarkersOverlay(markers: model.assistMarkers.filter { !model.hiddenNotes.contains($0.number) },
                                                     live: model.markerLive, compare: model.compareLive,
                                                     clippingOn: model.showClipping, avoid: model.selection?.viewBox,
                                                     bottomBand: model.compare == .split ? 30 : 0,
                                                     toggleClipping: { [weak model] in model?.showClipping.toggle() },
                                                     tryNote: model.assist.observations.isEmpty ? { [weak model] n in model?.tryNote(n) } : nil)
                                    .equatable() }
                            }
                            if model.cropping && model.image != nil {
                                CropOverlay(
                                    rect: Binding(get: { model.settings.crop },
                                                  set: { model.settings.crop = $0 }),
                                    aspect: model.cropAspect.ratio.map { $0 == 0 ? model.frameAspect : $0 },
                                    frameAspect: model.frameAspect,
                                    onCommit: { model.commit(label: "Crop") })
                            }
                        }
                        .overlay(alignment: .top) { if model.compare == .original { OriginalPill() } }
                        .padding(16).padding(.bottom, 36)
                } else {
                    ProgressView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay {
                // Pinch, scroll and smart zoom; claims only those events, over the photo area.
                if !model.cropping && !model.maskEditing && model.image != nil {
                    ZoomInput(model: model).padding(.bottom, 36)
                }
            }
            HStack(spacing: 12) {
                Text([item.camera ?? "", item.exposureSummary].filter { !$0.isEmpty }.joined(separator: "  ·  "))
                    .lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 8)
                if currentRating > 0 { RatingView(rating: currentRating) }
                if model.image != nil && !model.cropping && !model.maskEditing { ZoomPill(model: model, zoom: model.zoom) }
                if model.image != nil && !model.cropping && !model.maskEditing && !DevFlags.perfOff.contains("compare") { CompareControl(model: model) }
                if let ms = model.lastRenderMs {
                    Text("\(ms) ms · \(Core.rendererName == "CPU" ? "CPU" : "GPU")")
                        .font(FX.T.value).foregroundStyle(FX.C.textTertiary)
                        .demoAnchor("renderMs")
                        .help("Preview renderer: \(Core.rendererName)")
                }
                if model.loading { ProgressView().controlSize(.small) }
            }
            .font(FX.T.caption)
            .foregroundStyle(FX.C.textSecondary)
            .padding(.horizontal, FX.S.s4)
            .padding(.vertical, 8)
        }
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onAppear { focused = true }
        .onKeyPress(.escape) {
            // Assist peels one layer at a time: the open note, the popover, then the selection.
            if model.markerLive.open != nil { model.markerLive.open = nil; return .handled }
            if model.selectionLive.popoverOpen { model.selectionLive.popoverOpen = false; return .handled }
            if model.selection != nil && model.assist.phase != .result { model.clearSelection(); return .handled }
            if model.tool != .none { model.setTool(model.tool) }  // puts the tool away
            else if model.zoomed { model.setZoom(false) }
            else if model.cropping { model.cropping = false }
            else if model.maskEditing { model.selectedMask = nil; model.pickingColor = false }
            else { state.mode = .grid }
            return .handled
        }
        .onKeyPress(.return) {
            if model.cropping { model.cropping = false; return .handled }
            return .ignored
        }
        .onKeyPress("r") { model.cropping.toggle(); return .handled }
        // On-photo tools. Keys switch instantly (keyboard actions never animate).
        .onKeyPress("w") { toolKey { model.setTool(.whiteBalance) } }
        .onKeyPress("t") { toolKey { model.setTool(.targeted) } }
        .onKeyPress("j") { toolKey { model.showClipping.toggle() } }
        .onKeyPress("z") { model.toggleZoom(); return .handled }
        // Compare: \ shows the original, Y splits before and after.
        .onKeyPress("\\") { toolKey { model.toggleOriginal() } }
        .onKeyPress("y") { toolKey { model.toggleSplit() } }
        // [ and ] narrow or widen the selection (Whole · Part · Detail).
        .onKeyPress("[") {
            guard let sel = model.selection, !sel.plain else { return .ignored }
            model.setSelectionLevel(sel.level + 1); return .handled
        }
        .onKeyPress("]") {
            guard let sel = model.selection, !sel.plain else { return .ignored }
            model.setSelectionLevel(sel.level - 1); return .handled
        }
        // M shows or hides Assist's markers on the photo (only while there are some).
        .onKeyPress("m") {
            guard !model.assistMarkers.isEmpty else { return .ignored }
            model.markerLive.visible.toggle()
            if !model.markerLive.visible { model.markerLive.open = nil }
            return .handled
        }
        .onKeyPress(.leftArrow) { state.move(by: -1); return .handled }
        .onKeyPress(.rightArrow) { state.move(by: 1); return .handled }
        .onKeyPress { press in state.handleKey(press.characters) ? .handled : .ignored }
        .overlay(alignment: .top) {
            ZStack {
                if missing {
                    Toast(kind: .error, title: "The original file can't be found",
                          detail: "Showing a saved preview. Reconnect the drive that holds \(item.name), or move the file back, then open it again.")
                        .padding(.top, FX.S.s3)
                        .transition(.toast(reduceMotion: reduceMotion))
                }
            }
            .animation(reduceMotion ? .easeOut(duration: 0.15) : FX.M.enter, value: missing)
        }
        .task(id: item.id) {
            missing = !FileManager.default.fileExists(atPath: item.path)
            fallback = nil
            if let cached = await state.cachedPreview(item.id) { fallback = cached }
            else { fallback = await state.thumbnail(item.id) }
            state.prefetchAround(item.id)
            if !model.isRaw {
                let (path, o) = (item.path, item.orientation)
                fallback = await Task.detached { Core.quickImage(path: path, orientation: o, longEdge: 2560) }.value ?? fallback
            }
            await model.load()
            model.applyCompareEnvIfRequested()
            model.applySelectionEnvIfRequested()
            model.perfDragIfRequested()
            model.demoIfRequested()
            model.loadAssistFixtureIfRequested()
            if ProcessInfo.processInfo.environment["PE_START_STYLE"] != nil { model.autoMyStyle() }
        }
    }

    private func toolKey(_ action: () -> Void) -> KeyPress.Result {
        guard !model.cropping && !model.maskEditing else { return .ignored }
        action()
        return .handled
    }

    private var currentRating: Int { state.images.first { $0.id == model.item.id }?.rating ?? model.item.rating }
}

// MARK: - Import

struct ImportSheet: View {
    @EnvironmentObject var state: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var sources: [URL] = []
    @State private var copy = false
    @State private var destination: URL?
    @State private var template = "%Y/%Y-%m-%d"
    @State private var skipDuplicates = true
    @State private var developPreset: Int64?

    var body: some View {
        Form {
            Section("Source") {
                HStack {
                    Text(sources.isEmpty ? "No folders chosen" : sources.map(\.lastPathComponent).joined(separator: ", "))
                        .foregroundStyle(sources.isEmpty ? .secondary : .primary)
                        .lineLimit(2)
                    Spacer()
                    Button("Choose…") { sources = choose(directories: true, multiple: true) }
                }
            }
            Section("Files") {
                Picker("Action", selection: $copy) {
                    Text("Add (keep files where they are)").tag(false)
                    Text("Copy to a new location").tag(true)
                }
                .pickerStyle(.radioGroup)
                if copy {
                    HStack {
                        Text(destination?.path ?? "No destination chosen").foregroundStyle(destination == nil ? .secondary : .primary)
                        Spacer()
                        Button("Choose…") { destination = choose(directories: true, multiple: false).first }
                    }
                    TextField("Folder pattern", text: $template)
                    Text("Tokens: %Y year, %m month, %d day (from capture date)").font(FX.T.caption).foregroundStyle(FX.C.textSecondary)
                }
                Toggle("Don't import suspected duplicates", isOn: $skipDuplicates)
            }
            Section("Develop") {
                Picker("Apply preset", selection: $developPreset) {
                    Text("None").tag(Int64?.none)
                    ForEach(state.presetFolders, id: \.self) { f in
                        Section(f) {
                            ForEach(state.presets.filter { $0.folder == f }) { Text($0.name).tag(Int64?.some($0.id)) }
                        }
                    }
                    ForEach(state.presets.filter { $0.folder.isEmpty }) { Text($0.name).tag(Int64?.some($0.id)) }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 520)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Import") {
                    state.runImport(sources: sources, copyTo: copy ? destination : nil, template: template,
                                    skipDuplicates: skipDuplicates, developPreset: developPreset)
                    dismiss()
                }
                .disabled(sources.isEmpty || (copy && destination == nil))
            }
        }
    }

    private func choose(directories: Bool, multiple: Bool) -> [URL] {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = directories
        panel.canChooseFiles = !directories
        panel.allowsMultipleSelection = multiple
        return panel.runModal() == .OK ? panel.urls : []
    }
}

struct RenameKeywordSheet: View {
    @EnvironmentObject var state: AppState
    @Environment(\.dismiss) private var dismiss
    let keyword: KeywordItem
    @State private var name = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Rename Keyword").font(FX.T.title).foregroundStyle(FX.C.textPrimary)
            TextField("Name", text: $name).frame(width: 280)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Rename") { state.renameKeyword(keyword.id, to: name); dismiss() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        .onAppear { name = keyword.name }
    }
}

/// Identifiable wrapper so the similar-shots result can drive `.sheet(item:)`.
struct SimilarSheetItem: Identifiable {
    let groups: [SimilarGroup]
    var id: Int { groups.count }
}
