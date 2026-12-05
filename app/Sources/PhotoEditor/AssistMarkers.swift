// Markers (Assist v2, stage 3): Claude's notes and the coach's observations as numbered amber markers on
// the photo, linked to their lines in the inspector: hovering one highlights the other. Click a marker
// for its note. M shows or hides them; they hide while the compare divider moves and on the original.
//
// Motion: markers enter one after another (0, 40, 70 ms), 180 ms strong ease-out from 0.9 scale; with
// Reduce Motion they fade in. The note grows from its marker. Keyboard toggles never animate.

import SwiftUI

/// The amber number used on markers and beside their section notes.
struct MarkerBadge: View {
    let number: Int
    var size: CGFloat = 18
    var highlighted = false

    var body: some View {
        Text("\(number)")
            .font(.system(size: size * 0.56, weight: .bold))
            .foregroundStyle(FX.C.textOnAccent)
            .frame(width: size, height: size)
            .background(Circle().fill(FX.C.accent))
            .overlay(Circle().strokeBorder(highlighted ? FX.C.onPhotoLine : FX.C.textOnAccent, lineWidth: highlighted ? 2 : 0))
    }
}

/// A coach line under its section header, linked to its marker.
struct LinkedSectionNote: View {
    let note: SectionNote
    @ObservedObject var live: MarkerState
    let showEvidence: () -> Void

    var body: some View {
        let n = note.number ?? 0
        let on = live.hovered == n || live.open == n
        HStack(alignment: .top, spacing: 6) {
            Button {
                live.visible = true
                live.open = live.open == n ? nil : n
            } label: {
                HStack(alignment: .top, spacing: 8) {
                    MarkerBadge(number: n)
                    Text(note.text).font(FX.T.caption).foregroundStyle(FX.C.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { live.hovered = $0 ? n : (live.hovered == n ? nil : live.hovered) }
            .accessibilityLabel("Note \(n): \(note.text)")
            .accessibilityHint("Shows it on the photo")
            if note.showsClipping {
                FXIconButton(systemImage: "eye", label: "Show on the photo", small: true, action: showEvidence)
            }
        }
        .padding(6)
        .background(RoundedRectangle(cornerRadius: FX.R.sm).fill(on ? FX.C.accentSubtle : .clear))
        .padding(.horizontal, 0).padding(.bottom, 2)
    }
}

/// The markers and the open note, over the shown photo.
/// Equatable so slider ticks skip it; the observing happens in the child (an Equatable view that observes
/// an object itself misses the object's updates, see `CompareSplitOverlay`).
struct AssistMarkersOverlay: View, Equatable {
    let markers: [AssistMarker]
    let live: MarkerState
    let compare: CompareState
    let clippingOn: Bool
    /// Fractions of the photo to keep markers off (the selection's label).
    var avoid: CGRect? = nil
    /// Keep markers clear of the compare labels along the bottom edge.
    var bottomBand: CGFloat = 0
    let toggleClipping: () -> Void
    /// Try from a note on the photo (describe answers; nil for the coach, whose notes are already applied).
    var tryNote: ((Int) -> Void)? = nil

    static func == (a: Self, b: Self) -> Bool {
        a.markers == b.markers && a.live === b.live && a.compare === b.compare && a.clippingOn == b.clippingOn
            && a.avoid == b.avoid && a.bottomBand == b.bottomBand && (a.tryNote == nil) == (b.tryNote == nil)
    }

    var body: some View {
        MarkersContent(markers: markers, live: live, compare: compare, clippingOn: clippingOn, avoid: avoid,
                       bottomBand: bottomBand, toggleClipping: toggleClipping, tryNote: tryNote)
    }
}

private struct MarkersContent: View {
    let markers: [AssistMarker]
    @ObservedObject var live: MarkerState
    @ObservedObject var compare: CompareState
    let clippingOn: Bool
    let avoid: CGRect?
    let bottomBand: CGFloat
    let toggleClipping: () -> Void
    let tryNote: ((Int) -> Void)?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let minGap: CGFloat = 28

    var body: some View {
        // Hidden while the divider moves by fading out, not by leaving the view tree: taking a view out in the
        // middle of the divider's drag (with a note open) cancelled the drag.
        let hidden = compare.dragging
        if live.visible && !markers.isEmpty {
            GeometryReader { g in
                let pos = layout(g.size)
                ZStack(alignment: .topLeading) {
                    ForEach(Array(markers.enumerated()), id: \.element.id) { i, m in
                        MarkerPin(marker: m, live: live, delay: [0, 0.04, 0.07][min(i, 2)], reduceMotion: reduceMotion)
                            .position(pos[i])
                    }
                    if let open = live.open, let i = markers.firstIndex(where: { $0.number == open }) {
                        note(markers[i], at: pos[i], in: g.size)
                    }
                }
            }
            .opacity(hidden ? 0 : 1)
            .allowsHitTesting(!hidden)
        }
    }

    /// Points in view coordinates, pushed at least 28 pt apart and kept inside the photo.
    private func layout(_ size: CGSize) -> [CGPoint] {
        var pts = markers.map { CGPoint(x: $0.point.x * size.width, y: $0.point.y * size.height) }
        for _ in 0..<20 {
            for a in pts.indices { for b in pts.indices where b > a {
                let dx = pts[b].x - pts[a].x, dy = pts[b].y - pts[a].y
                let d = max(sqrt(dx * dx + dy * dy), 0.01)
                if d < Self.minGap {
                    let k = (Self.minGap - d) / 2 / d
                    pts[a].x -= dx * k; pts[a].y -= dy * k; pts[b].x += dx * k; pts[b].y += dy * k
                }
            } }
            for i in pts.indices {
                pts[i].x = min(max(pts[i].x, 16), size.width - 16)
                pts[i].y = min(max(pts[i].y, 16), size.height - 16 - bottomBand)
                if let a = avoid {
                    // Where the selection's label is drawn (above the box, or at the top edge).
                    let r = CGRect(x: a.minX * size.width, y: max(0, a.minY * size.height - 24), width: 120, height: 20).insetBy(dx: -14, dy: -14)
                    if r.contains(pts[i]) { pts[i].y = r.maxY + 2 }
                }
            }
        }
        return pts
    }

    /// The note beside its marker, on the side with room; it grows from the marker.
    private func note(_ m: AssistMarker, at p: CGPoint, in size: CGSize) -> some View {
        let width: CGFloat = 260
        let right = p.x + 18 + width < size.width
        let below = p.y < size.height * 0.62
        let anchor = UnitPoint(x: right ? 0 : 1, y: below ? 0 : 1)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 8) {
                MarkerBadge(number: m.number)
                Text(m.text).font(FX.T.caption).foregroundStyle(FX.C.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 6) {
                if tryNote != nil {
                    Text("Not in the preview").font(FX.T.caption).foregroundStyle(FX.C.textTertiary)
                } else if let s = m.section { Text(s).font(FX.T.caption).foregroundStyle(FX.C.textTertiary) }
                Spacer(minLength: 0)
                if let tryNote {
                    Button("Try this") { tryNote(m.number) }
                        .buttonStyle(FXButtonStyle(kind: .neutral, small: true))
                }
                if m.clipping {
                    Button(clippingOn ? "Hide clipping" : "Show clipping", action: toggleClipping)
                        .buttonStyle(FXButtonStyle(kind: .neutral, small: true))
                }
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .frame(width: width, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: FX.R.md).fill(FX.C.surface4))
        .overlay(RoundedRectangle(cornerRadius: FX.R.md).strokeBorder(FX.C.glassEdge))
        .shadow(color: FX.C.photoShadow, radius: 12, y: 8)
        .fixedSize(horizontal: false, vertical: true)
        .modifier(GrowIn(anchor: anchor, reduceMotion: reduceMotion))
        .alignmentGuide(.leading) { d in right ? -(p.x + 18) : -(p.x - 18 - d.width) }
        .alignmentGuide(.top) { d in below ? -(p.y - 12) : -(p.y + 12 - d.height) }
        .id(m.id)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Note \(m.number)")
    }
}

private struct MarkerPin: View {
    let marker: AssistMarker
    @ObservedObject var live: MarkerState
    let delay: Double
    let reduceMotion: Bool
    @State private var shown = false

    var body: some View {
        let on = live.hovered == marker.number || live.open == marker.number
        Button {
            live.open = live.open == marker.number ? nil : marker.number
        } label: {
            MarkerBadge(number: marker.number, size: 22, highlighted: on)
                .shadow(color: FX.C.photoShadow, radius: 4, y: 2)
                .scaleEffect(on && !reduceMotion ? 1.12 : 1)
                .animation(reduceMotion ? nil : FX.M.press, value: on)
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .demoAnchor("pin.\(marker.number)")
        .onHover { live.hovered = $0 ? marker.number : (live.hovered == marker.number ? nil : live.hovered) }
        .scaleEffect(shown || reduceMotion ? 1 : 0.9)
        .opacity(shown ? 1 : 0)
        .onAppear {
            // Enter once per answer; when M shows them again they are simply there.
            guard !live.entered.contains(marker.key) else { shown = true; return }
            live.entered.insert(marker.key)
            let a: Animation = reduceMotion ? .easeOut(duration: 0.15) : .timingCurve(0.23, 1, 0.32, 1, duration: 0.18).delay(delay)
            withAnimation(a) { shown = true }
        }
        .help(marker.text)
        .accessibilityLabel("Note \(marker.number): \(marker.text)")
    }
}

/// Scale 0.96 → 1 and fade, from the given anchor (160 ms); a fade only with Reduce Motion.
private struct GrowIn: ViewModifier {
    let anchor: UnitPoint
    let reduceMotion: Bool
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .scaleEffect(shown || reduceMotion ? 1 : 0.96, anchor: anchor)
            .opacity(shown ? 1 : 0)
            .onAppear {
                withAnimation(reduceMotion ? .easeOut(duration: 0.15) : .timingCurve(0.23, 1, 0.32, 1, duration: 0.16)) { shown = true }
            }
    }
}

/// "Worth trying next" in the AI assist tab: one row per pin on the photo, linked both ways (hover one,
/// the other lights; click a row, its note opens on the photo). Describe answers' suggestions are not
/// in the preview: Try sends one as your next request. The coach's observations already are, so their
/// rows have no Try. Show on photo (or M) hides the pins; the rows stay.
struct WorthTryingSection: View {
    @ObservedObject var model: DevelopModel
    @ObservedObject var live: MarkerState
    @State private var collapsed = false

    private var coach: Bool { !model.assist.observations.isEmpty }

    var body: some View {
        let hidden = model.hiddenNotes
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Button { collapsed.toggle() } label: {
                    HStack(spacing: 6) {
                        Image(systemName: collapsed ? "chevron.right" : "chevron.down").font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(FX.C.textTertiary)
                        Text(coach ? "What the coach noticed" : "Worth trying next").font(FX.T.section).foregroundStyle(FX.C.textPrimary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(collapsed ? "Show the suggestions" : "Hide the suggestions")
                Spacer(minLength: 4)
                Toggle(isOn: $live.visible) {
                    Text("Show on photo").font(FX.T.caption).foregroundStyle(FX.C.textSecondary)
                }
                .toggleStyle(.switch).controlSize(.mini)
                .help("Show the numbered pins on the photo (M)")
            }
            if !collapsed {
                ForEach(model.assistMarkers) { m in
                    Group {
                        if hidden.contains(m.number) {
                            hiddenRow(m)
                        } else {
                            row(m)
                        }
                    }
                    .id("note-\(m.number)")
                }
            }
        }
    }

    private func row(_ m: AssistMarker) -> some View {
        let open = live.open == m.number
        let lit = open || live.hovered == m.number
        return HStack(alignment: .top, spacing: 10) {
            MarkerBadge(number: m.number, size: 20, highlighted: lit)
            Text(m.text).font(FX.T.label.weight(.regular)).lineSpacing(4)
                .foregroundStyle(lit ? FX.C.textPrimary : FX.C.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .trailing, spacing: 2) {
                if !coach {
                    Button("Try") { model.tryNote(m.number) }
                        .buttonStyle(FXButtonStyle(kind: .neutral, small: true))
                        .demoAnchor("try.\(m.number)")
                        .disabled(model.assist.refining)
                        .help("Ask for this next. It builds on the suggestions showing; nothing is applied yet.")
                }
                ThumbButtons(vote: model.assist.noteVotes[m.number], up: "Good suggestion", down: "Not useful") { [weak model] v in
                    model?.voteNote(m.number, model?.assist.noteVotes[m.number] == v ? nil : v)
                }
            }
        }
        .padding(EdgeInsets(top: 10, leading: 8, bottom: 10, trailing: 10))
        .background(RoundedRectangle(cornerRadius: FX.R.md).fill(lit ? FX.C.accentSubtle : FX.C.glassControl.opacity(0.5)))
        .overlay(alignment: .leading) {
            if open { Rectangle().fill(FX.C.accent).frame(width: 2).padding(.vertical, 6) }
        }
        .contentShape(RoundedRectangle(cornerRadius: FX.R.md))
        .demoAnchor("row.\(m.number)")
        .onTapGesture {
            live.visible = true
            live.open = open ? nil : m.number
        }
        .onHover { live.hovered = $0 ? m.number : (live.hovered == m.number ? nil : live.hovered) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Suggestion \(m.number): \(m.text)")
    }

    private func hiddenRow(_ m: AssistMarker) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Text("\(m.number)").font(.system(size: 11, weight: .bold)).foregroundStyle(FX.C.textOnAccent)
                    .frame(width: 20, height: 20).background(Circle().fill(FX.C.latent))
                Text("Hidden. Thanks, noted.").font(FX.T.caption).foregroundStyle(FX.C.textTertiary)
                Spacer(minLength: 4)
                Button("Undo") { model.voteNote(m.number, nil) }.buttonStyle(FXButtonStyle(kind: .ghost, small: true))
            }
            if model.assist.noteReasons[m.number] == nil {
                ChipFlow {
                    ForEach(["Already fine", "Wrong spot", "Not my style"], id: \.self) { r in
                        PromptChip(r, local: true) { model.noteReason(m.number, r) }
                    }
                }
            }
        }
        .padding(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 10))
        .overlay(RoundedRectangle(cornerRadius: FX.R.md).strokeBorder(FX.C.borderDefault, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
    }
}
