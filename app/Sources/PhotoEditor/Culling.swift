// Culling assist (M11 stage 1): analysis badges in the grid, the analysis progress pill, Find Similar
// Shots, and Survey. Decisions are in docs/design/ASSIST_BRIEF.md and DESIGN.md ("Assist").
// AI only flags and suggests here; picks, rejects and stacks are always the photographer's action.

import SwiftUI

// MARK: - Badges

/// Culling badges for a grid cell: at most two, then "+n". Drawn without motion (they update in bulk).
struct AnalysisBadgeRow: View {
    let badges: AnalysisBadges?

    private var items: [(icon: String, tint: Color, help: String)] {
        guard let b = badges else { return [] }
        var out: [(String, Color, String)] = []
        if b.best { out.append(("crown.fill", FX.C.accent, "Best of its group of similar shots")) }
        if b.eyesClosed { out.append(("eye.slash", FX.C.textPrimary, "Eyes closed")) }
        if b.softFocus { out.append(("camera.metering.unknown", FX.C.warning, "Soft focus")) }
        return out
    }

    var body: some View {
        let all = items
        HStack(spacing: 4) {
            ForEach(Array(all.prefix(2).enumerated()), id: \.offset) { _, b in
                PhotoBadge(tint: b.tint) { Image(systemName: b.icon) }.help(b.help).accessibilityLabel(b.help)
            }
            if all.count > 2 {
                PhotoBadge { Text("+\(all.count - 2)").monospacedDigit() }
                    .help(all.dropFirst(2).map(\.help).joined(separator: ", "))
            }
        }
    }
}

// MARK: - Progress pill

/// Toolbar status for background analysis: a determinate ring with a count. It appears after 0.5 s
/// of work (short jobs never flash) and leaves 2 s after finishing. Click for details and Pause.
struct AnalysisPill: View {
    @EnvironmentObject var state: AppState
    @ObservedObject var service: AnalysisService
    @State private var visible = false
    @State private var showDetails = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if visible, let p = service.progress, p.total > 0 {
                Button { showDetails.toggle() } label: {
                    HStack(spacing: 8) {
                        ring(p)
                        Text(label(p)).font(FX.T.label).monospacedDigit()
                            .foregroundStyle(service.paused ? FX.C.textSecondary : FX.C.textPrimary)
                    }
                    .padding(.leading, 6).padding(.trailing, 10)
                    .frame(height: 26)
                    .background(Capsule().fill(FX.C.glassControl))
                }
                .buttonStyle(.plain)
                .help("Photo analysis for culling and search")
                .accessibilityLabel(label(p))
                .popover(isPresented: $showDetails, arrowEdge: .bottom) { details(p) }
                .transition(.opacity)
            }
        }
        .onChange(of: service.running, initial: true) { _, running in
            Task {
                try? await Task.sleep(for: running ? .milliseconds(500) : .seconds(2))
                let show = service.running || service.paused
                if show != visible { withAnimation(FX.M.gated(FX.M.quick, reduce: reduceMotion)) { visible = show } }
            }
        }
    }

    private func label(_ p: AnalysisProgressInfo) -> String {
        if p.done >= p.total { return "\(p.total.formatted()) analysed" }
        return service.paused ? "Paused · \(p.done.formatted()) / \(p.total.formatted())"
                              : "Analysing \(p.done.formatted()) / \(p.total.formatted())"
    }

    private func ring(_ p: AnalysisProgressInfo) -> some View {
        let f = p.total > 0 ? Double(p.done) / Double(p.total) : 0
        let finished = p.done >= p.total
        return ZStack {
            Circle().stroke(finished ? FX.C.success : Color.white.opacity(0.18), lineWidth: 2)
            if !finished {
                Circle().trim(from: 0, to: f).stroke(FX.C.textPrimary, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            } else {
                Image(systemName: "checkmark").font(.system(size: 7, weight: .bold)).foregroundStyle(FX.C.success)
            }
        }
        .frame(width: 14, height: 14)
    }

    private func details(_ p: AnalysisProgressInfo) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Finding faces, focus and similar shots").font(FX.T.label)
            ProgressView(value: Double(p.done), total: Double(max(1, p.total))).tint(FX.C.textPrimary).frame(width: 240)
            Text("Runs on this Mac and pauses while you drag a slider.").font(FX.T.caption).foregroundStyle(FX.C.textSecondary)
            if !service.unreadable.isEmpty {
                Text("\(service.unreadable.count.formatted()) photos couldn't be read. They may be offline.")
                    .font(FX.T.caption).foregroundStyle(FX.C.warning)
            }
            HStack {
                Spacer()
                Button(service.paused ? "Resume" : "Pause") {
                    service.paused.toggle()
                    if !service.paused { service.start() }
                }
                .buttonStyle(FXButtonStyle(kind: .neutral, small: true))
            }
        }
        .padding(12)
    }
}

// MARK: - Find Similar Shots

struct SimilarShotsSheet: View {
    @EnvironmentObject var state: AppState
    let groups: [SimilarGroup]
    @Environment(\.dismiss) private var dismiss

    private var photoCount: Int { groups.reduce(0) { $0 + $1.imageIds.count } }

    var body: some View {
        VStack(alignment: .leading, spacing: FX.S.s4) {
            Text("Similar Shots").font(FX.T.title)
            if groups.isEmpty {
                Text("No bursts or near-duplicates found. Photos are grouped once they have been analysed, so try again when analysis has finished.")
                    .font(FX.T.body).foregroundStyle(FX.C.textSecondary).fixedSize(horizontal: false, vertical: true)
            } else {
                Text("\(groups.count.formatted()) group\(groups.count == 1 ? "" : "s") · \(photoCount.formatted()) photos. The best pick of each group goes on top of its stack; nothing is flagged or removed.")
                    .font(FX.T.body).foregroundStyle(FX.C.textSecondary).fixedSize(horizontal: false, vertical: true)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: FX.S.s3) {
                        ForEach(groups) { g in row(g) }
                    }
                }
                .frame(maxHeight: 360)
            }
            HStack {
                Spacer()
                Button("Cancel") { state.similarGroups = nil; dismiss() }
                    .buttonStyle(FXButtonStyle(kind: .neutral)).keyboardShortcut(.cancelAction)
                if !groups.isEmpty {
                    Button("Review in Survey") {
                        let first = groups[0].imageIds
                        state.similarGroups = nil
                        dismiss()
                        state.enterSurvey(first)
                    }
                    .buttonStyle(FXButtonStyle(kind: .neutral))
                    Button("Stack Them") { state.stackSimilar(groups) }
                        .buttonStyle(FXButtonStyle(kind: .primary)).keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(FX.S.s6)
        .frame(width: 560)
    }

    private func row(_ g: SimilarGroup) -> some View {
        HStack(spacing: 6) {
            ForEach(Array(g.imageIds.prefix(6).enumerated()), id: \.element) { i, id in
                SmallThumb(id: id).overlay(alignment: .topLeading) {
                    if i == 0 { PhotoBadge(tint: FX.C.accent) { Image(systemName: "crown.fill") }.padding(2) }
                }
            }
            if g.imageIds.count > 6 {
                Text("+\(g.imageIds.count - 6)").font(FX.T.caption).foregroundStyle(FX.C.textTertiary).monospacedDigit()
            }
            Spacer()
            Text(g.spanSeconds < 60 ? String(format: "%.1f s", g.spanSeconds) : "\(Int(g.spanSeconds / 60)) min")
                .font(FX.T.value).foregroundStyle(FX.C.textTertiary)
        }
    }
}

private struct SmallThumb: View {
    @EnvironmentObject var state: AppState
    let id: Int64
    @State private var image: NSImage?
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: FX.R.xs).fill(FX.C.surface2)
            if let image { Image(nsImage: image).resizable().scaledToFill() }
        }
        .frame(width: 64, height: 44)
        .clipShape(RoundedRectangle(cornerRadius: FX.R.xs))
        .task(id: id) { image = await state.thumbnail(id) }
    }
}

// MARK: - Survey

/// 2-8 photos side by side at the largest size that fits. Keyboard only: P pick, X reject (and leave
/// the survey), U unflag, 0-5 rate, ←/→ move, ⌫ remove, F faces, G or Esc back to the grid.
struct SurveyView: View {
    @EnvironmentObject var state: AppState
    @FocusState private var focused: Bool
    @State private var showFaces = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var items: [ImageItem] {
        state.surveyIds.compactMap { id in state.images.first { $0.id == id } }
    }

    private var columns: Int {
        switch items.count {
        case ...2: return 2
        case 3...4: return 2
        case 5...6: return 3
        default: return 4
        }
    }

    var body: some View {
        GeometryReader { geo in
            let cols = columns
            let rows = Int(ceil(Double(max(1, items.count)) / Double(cols)))
            let gap = FX.S.s3
            let w = (geo.size.width - gap * CGFloat(cols + 1)) / CGFloat(cols)
            let h = (geo.size.height - gap * CGFloat(rows + 1)) / CGFloat(rows)
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(w), spacing: gap), count: cols), spacing: gap) {
                ForEach(items) { item in
                    SurveyTile(item: item, focused: state.focused == item.id, showFaces: showFaces)
                        .frame(width: w, height: h)
                        .onTapGesture { focus(item.id) }
                }
            }
            .padding(gap)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(FX.C.canvas)
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onAppear { focused = true; if let f = state.focused { state.selection = [f] } }
        .onKeyPress(.leftArrow) { step(-1); return .handled }
        .onKeyPress(.rightArrow) { step(1); return .handled }
        .onKeyPress(.escape) { state.mode = .grid; return .handled }
        .onKeyPress(.delete) { removeFocused(); return .handled }
        .onKeyPress { press in
            switch press.characters.lowercased() {
            case "x":
                state.setFlag(-1)
                removeFocused()
                return .handled
            case "f": showFaces.toggle(); return .handled
            case "n": return .handled
            default: return state.handleKey(press.characters) ? .handled : .ignored
            }
        }
    }

    private func focus(_ id: Int64) { state.focused = id; state.selection = [id] }

    private func step(_ d: Int) {
        guard let f = state.focused, let i = state.surveyIds.firstIndex(of: f) else { return }
        let j = (i + d + state.surveyIds.count) % state.surveyIds.count
        focus(state.surveyIds[j])
    }

    /// The photo leaves the layout at once and the others close the gap (200 ms; instant with Reduce Motion).
    private func removeFocused() {
        guard let f = state.focused else { return }
        let next = state.surveyIds.firstIndex(of: f).map { i in
            state.surveyIds.indices.contains(i + 1) ? state.surveyIds[i + 1] : state.surveyIds.first
        } ?? nil
        withAnimation(FX.M.gated(FX.M.enter, reduce: reduceMotion)) { state.removeFromSurvey(f) }
        if state.mode == .survey, let n = next, n != f { focus(n) } else if let first = state.surveyIds.first { focus(first) }
    }
}

private struct SurveyTile: View {
    @EnvironmentObject var state: AppState
    let item: ImageItem
    let focused: Bool
    let showFaces: Bool
    @State private var image: NSImage?
    @State private var faces: [CGRect] = []
    @State private var closed: [Bool] = []

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                if let image {
                    Image(nsImage: image).resizable().scaledToFit()
                        .overlay {
                            if showFaces {
                                GeometryReader { g in
                                    ForEach(Array(faces.enumerated()), id: \.offset) { i, r in
                                        RoundedRectangle(cornerRadius: 3)
                                            .strokeBorder(closed[safe: i] == true ? FX.C.warning : Color.white.opacity(0.85), lineWidth: 1.5)
                                            .frame(width: r.width * g.size.width, height: r.height * g.size.height)
                                            .position(x: r.midX * g.size.width, y: r.midY * g.size.height)
                                    }
                                }
                            }
                        }
                        .opacity(item.flag == "rejected" ? 0.32 : 1)
                        // On the photo itself, not the letterboxed tile.
                        .overlay(alignment: .topLeading) { FlagBadge(flag: item.flag).padding(6) }
                        .overlay(alignment: .bottomLeading) { AnalysisBadgeRow(badges: item.analysis).padding(6) }
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack(spacing: 6) {
                Text(middleTruncated(item.displayName, max: 40)).font(FX.T.caption).foregroundStyle(FX.C.textTertiary).lineLimit(1)
                Spacer(minLength: 2)
                RatingView(rating: item.rating)
            }
            .frame(height: 18)
        }
        .padding(6)
        .background(RoundedRectangle(cornerRadius: FX.R.md).fill(FX.C.surface2))
        .overlay(RoundedRectangle(cornerRadius: FX.R.md).strokeBorder(FX.C.textPrimary, lineWidth: focused ? 1 : 0))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(item.displayName)
        .accessibilityAddTraits(focused ? .isSelected : [])
        .task(id: item.id) {
            guard let core = state.core else { return }
            image = await state.thumbnail(item.id)
            let id = item.id
            let better = await Task.detached(priority: .userInitiated) { core.preview(id, queueIfStale: true)?.image }.value
            if let better { image = better }
            struct Detail: Decodable { struct F: Decodable { let x, y, w, h: Double; let eyesOpen: Double? }; let faces: [F] }
            if let d: Detail = try? core.analysis(["command": "get", "imageId": id]) {
                faces = d.faces.map { CGRect(x: $0.x, y: $0.y, width: $0.w, height: $0.h) }
                closed = d.faces.map { ($0.eyesOpen ?? 1) < 0.25 }
            }
        }
    }
}
