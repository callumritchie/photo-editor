import AppKit
import SwiftUI

// MARK: - Floating material

/// Glass panel over the flat canvas (design system: Panel / Dock). One level only: never nest.
struct FloatingPanel: ViewModifier {
    var radius: CGFloat = FX.R.panel
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let solid = reduceTransparency || DevFlags.reduceTransparency
        let strong = contrast == .increased || DevFlags.increaseContrast
        content
            .background {
                if solid {
                    shape.fill(FX.C.glassFallback)
                } else {
                    shape.fill(.ultraThinMaterial).overlay(shape.fill(Color(hex: 0x2C2C30, opacity: 0.62)))
                }
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(strong ? FX.C.borderStrong : FX.C.glassEdge, lineWidth: 1))
            .shadow(color: .black.opacity(0.4), radius: 16, y: 12)
    }
}

/// Dev-only stand-ins for system accessibility settings (SwiftUI's values are read-only), so the
/// fallbacks can be snapshotted without changing System Settings.
enum DevFlags {
    static let reduceTransparency = ProcessInfo.processInfo.environment["PE_REDUCE_TRANSPARENCY"] != nil
    static let increaseContrast = ProcessInfo.processInfo.environment["PE_INCREASE_CONTRAST"] != nil
    /// Perf bisection (dev only): PE_PERF_OFF=thread,refine,chips,also,markers,selection,split,compare.
    static let perfOff = Set((ProcessInfo.processInfo.environment["PE_PERF_OFF"] ?? "").split(separator: ",").map(String.init))
}

extension View {
    func fxPanel(radius: CGFloat = FX.R.panel) -> some View { modifier(FloatingPanel(radius: radius)) }
}

// MARK: - Buttons

enum FXButtonKind { case neutral, primary, secondary, ghost, danger }

/// Pill buttons. Press scales to 0.97 (160 ms strong ease-out), off with Reduce Motion.
struct FXButtonStyle: ButtonStyle {
    var kind: FXButtonKind = .neutral
    var small = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed
        configuration.label
            .font(small ? .system(size: 11, weight: kind == .primary ? .semibold : .medium)
                        : .system(size: 13, weight: kind == .primary ? .semibold : .medium))
            .foregroundStyle(foreground)
            .padding(.horizontal, small ? 10 : 16)
            .frame(height: small ? FX.S.controlSM : FX.S.controlMD)
            .background(Capsule().fill(fill(pressed)))
            .overlay(Capsule().strokeBorder(kind == .secondary || kind == .danger ? FX.C.borderDefault : .clear))
            .contentShape(Capsule())
            .opacity(enabled ? 1 : 0.4)
            .scaleEffect(pressed && !reduceMotion ? 0.97 : 1)
            .animation(FX.M.gated(FX.M.press, reduce: reduceMotion), value: pressed)
    }

    private var foreground: Color {
        switch kind {
        case .primary: return FX.C.textOnAccent
        case .ghost: return FX.C.textSecondary
        case .danger: return FX.C.danger
        default: return FX.C.textPrimary
        }
    }

    private func fill(_ pressed: Bool) -> Color {
        switch kind {
        case .primary: return pressed ? FX.C.accentPressed : FX.C.accent
        case .neutral: return pressed ? FX.C.surface4 : FX.C.surface3
        default: return pressed ? FX.C.surface3 : .clear
        }
    }
}

/// Round icon-only button; `on` renders the toggled state (accent on accent-subtle).
struct FXIconButtonStyle: ButtonStyle {
    var on = false
    var small = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        let size = small ? FX.S.controlSM : FX.S.controlMD
        configuration.label
            .font(.system(size: small ? 12 : 14, weight: .regular))
            .foregroundStyle(on ? FX.C.accent : (hovering ? FX.C.textPrimary : FX.C.textSecondary))
            .frame(width: size, height: size)
            .background(Circle().fill(on ? FX.C.accentSubtle : (hovering || configuration.isPressed ? FX.C.surface3 : .clear)))
            .contentShape(Circle())
            .onHover { hovering = $0 }
            .opacity(enabled ? 1 : 0.35)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .animation(FX.M.gated(FX.M.press, reduce: reduceMotion), value: configuration.isPressed)
    }
}

/// Icon button with its label as tooltip and accessibility name (shortcut appended to the tooltip).
struct FXIconButton: View {
    let systemImage: String
    let label: String
    var shortcut: String? = nil
    var on = false
    var small = false
    let action: () -> Void

    var body: some View {
        Button(action: action) { Image(systemName: systemImage) }
            .buttonStyle(FXIconButtonStyle(on: on, small: small))
            .help(shortcut.map { "\(label) (\($0))" } ?? label)
            .accessibilityLabel(label)
    }
}

/// Grouped toolbar capsule (glass-control fill) for related icon buttons.
struct ControlCapsule<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        HStack(spacing: 2) { content }
            .padding(3)
            .background(Capsule().fill(FX.C.glassControl))
            .overlay(Capsule().strokeBorder(FX.C.glassEdge))
    }
}

// MARK: - Mode switcher

/// Library ↔ Develop. On click only the accent thumb slides (250 ms ease-out); the mode itself, and
/// with it the whole workspace, changes instantly. Keyboard changes (G/D) move the thumb instantly too.
struct ModeSwitcher: View {
    @Binding var mode: ViewMode
    var canDevelop = true
    @Namespace private var ns
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Where the thumb is drawn; animated locally so the animation never reaches the workspace.
    @State private var thumb: ViewMode?

    var body: some View {
        HStack(spacing: 0) {
            segment("Library", .grid, shortcut: "G")
            segment("Develop", .single, shortcut: "D").disabled(!canDevelop)
        }
        .padding(3)
        .background(Capsule().fill(FX.C.glassControl))
        .overlay(Capsule().strokeBorder(FX.C.glassEdge))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Mode")
        .onChange(of: mode) { _, m in thumb = m }  // keyboard path: no animation
    }

    private func segment(_ title: String, _ m: ViewMode, shortcut: String) -> some View {
        let selected = (thumb ?? mode) == m
        return Button {
            withAnimation(FX.M.gated(FX.M.easeOut, reduce: reduceMotion)) { thumb = m }
            mode = m  // outside the animation: the workspace swaps instantly
        } label: {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(selected ? FX.C.textOnAccent : FX.C.textSecondary)
                .padding(.horizontal, 16)
                .frame(height: 26)
                .background {
                    if selected { Capsule().fill(FX.C.accent).matchedGeometryEffect(id: "thumb", in: ns) }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help("\(title) (\(shortcut))")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: - Window title

/// Name truncated in the middle (extension stays visible); the count has its own slot.
struct WindowTitle: View {
    let name: String
    let source: String
    var count: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(name)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(FX.C.textPrimary)
                .lineLimit(1).truncationMode(.middle)
                .help(name)
            HStack(spacing: 4) {
                Text(source).lineLimit(1).truncationMode(.tail).help(source)
                if let count { Text("· \(count)").monospacedDigit().fixedSize() }
            }
            .font(FX.T.caption)
            .foregroundStyle(FX.C.textTertiary)
        }
        .frame(maxWidth: 320, alignment: .leading)
    }
}

// MARK: - Library marks

struct LabelDot: View {
    let label: String?
    var size: CGFloat = 9
    var body: some View {
        if let label {
            Circle().fill(FX.C.label(label))
                .overlay(Circle().strokeBorder(.black.opacity(0.4), lineWidth: 1))
                .frame(width: size, height: size)
                .help("\(label.capitalized) label")
                .accessibilityLabel("\(label) label")
        }
    }
}

/// Picked: a solid light tile with a dark flag. Rejected: muted tile with ✕ — never red.
struct FlagBadge: View {
    let flag: String
    var body: some View {
        if flag == "picked" || flag == "rejected" {
            let picked = flag == "picked"
            Image(systemName: picked ? "flag.fill" : "xmark")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(picked ? FX.C.canvas : FX.C.textSecondary)
                .frame(width: 20, height: 20)
                .background(RoundedRectangle(cornerRadius: FX.R.xs).fill(picked ? FX.C.textPrimary : FX.C.surface4))
                .overlay(RoundedRectangle(cornerRadius: FX.R.xs).strokeBorder(picked ? .clear : FX.C.borderDefault))
                .help(picked ? "Picked (P)" : "Rejected (X)")
                .accessibilityLabel(picked ? "Picked" : "Rejected")
        }
    }
}

struct RatingView: View {
    let rating: Int
    var size: CGFloat = 9
    var body: some View {
        HStack(spacing: 1) {
            ForEach(1...5, id: \.self) { i in
                Image(systemName: i <= rating ? "star.fill" : "star")
                    .font(.system(size: size))
                    .foregroundStyle(i <= rating ? FX.C.ratingStar : FX.C.textTertiary.opacity(0.5))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Rating \(rating) of 5")
    }
}

/// Small dark chip on a photo (stack count, version, edited, missing).
struct PhotoBadge<Content: View>: View {
    var tint: Color = FX.C.textPrimary
    @ViewBuilder var content: Content
    var body: some View {
        HStack(spacing: 3) { content }
            .font(FX.T.micro)
            .foregroundStyle(tint)
            .padding(.horizontal, 5)
            .frame(height: 16)
            .background(RoundedRectangle(cornerRadius: FX.R.xs).fill(.black.opacity(0.7)))
    }
}

// MARK: - Inspector section

/// Collapsible inspector section: sentence-case header, chevron, edited dot and a section reset.
/// Opens instantly (dozens of times a day); only the chevron turns.
struct PanelSection<Content: View>: View {
    let title: String
    @Binding var isExpanded: Bool
    var isModified = false
    var onReset: (() -> Void)? = nil
    /// An optional control at the trailing end of the header (e.g. a targeted-adjustment button).
    var accessory: AnyView? = nil
    @ViewBuilder var content: () -> Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Edit coach lines for this section (Assist), shown under the header.
    @Environment(\.sectionNotes) private var notes
    @Environment(\.showEvidence) private var showEvidence
    @Environment(\.markerLive) private var markerLive
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Rectangle().fill(FX.C.borderSubtle).frame(height: 1)
            HStack(spacing: 8) {
                Button {
                    isExpanded.toggle()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(FX.C.textTertiary)
                            .rotationEffect(.degrees(isExpanded ? 90 : 0))
                            .animation(FX.M.gated(FX.M.quick, reduce: reduceMotion), value: isExpanded)
                        Text(title)
                            .font(FX.T.section)
                            .foregroundStyle(isExpanded || hovering ? FX.C.textPrimary : FX.C.textTertiary)
                            .lineLimit(1).truncationMode(.tail)
                            .help(title)
                        Spacer(minLength: 4)
                        if isModified { Circle().fill(FX.C.accent).frame(width: 6, height: 6).help("Edited") }
                    }
                    .frame(height: 36)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { hovering = $0 }
                .accessibilityLabel(title)
                .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
                if isModified, let onReset {
                    FXIconButton(systemImage: "arrow.counterclockwise", label: "Reset \(title)", small: true, action: onReset)
                }
                if let accessory { accessory }
            }
            .padding(.horizontal, 6)
            ForEach(notes) { note in
                if let live = markerLive, note.number != nil {
                    LinkedSectionNote(note: note, live: live, showEvidence: showEvidence)
                } else {
                    HStack(alignment: .top, spacing: 6) {
                        Text(note.text).font(FX.T.caption).foregroundStyle(FX.C.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        if note.showsClipping {
                            FXIconButton(systemImage: "eye", label: "Show on the photo", small: true, action: showEvidence)
                        }
                    }
                    .padding(.horizontal, 6).padding(.bottom, 6)
                }
            }
            if isExpanded {
                VStack(alignment: .leading, spacing: 4) { content() }
                    .padding(.horizontal, 6)
                    .padding(.bottom, FX.S.s4)
            }
        }
        .padding(.horizontal, FX.S.s2)
    }
}

// MARK: - Develop slider

/// The develop slider (design system: ParamSlider). 1:1 tracking; grabbing the thumb keeps the grab
/// offset, clicking the track jumps; Option gives one-tenth speed and re-anchors so the thumb never
/// jumps; double-click resets; arrows step (Shift ×10). Bipolar parameters fill from zero.
/// Live updates while dragging, one commit on release. Drags are never animated.
struct ParamSlider: View {
    let spec: ParamSpec
    @Binding var value: Double
    let onCommit: () -> Void

    @State private var anchor: (x: CGFloat, v: Double, fine: Bool)?
    @State private var cursorPushed = false
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// An Assist suggestion for this slider, drawn as an amber ghost thumb with a ✓ toggle.
    @Environment(\.sliderProposals) private var proposals
    private var proposal: SliderProposal? { proposals[spec.key] }

    private var range: Double { spec.max - spec.min }
    private var isChanged: Bool { abs(value - spec.default) > spec.step / 2 }
    private var isWhiteBalance: Bool { spec.group == "whiteBalance" }
    /// Where the fill starts: zero for bipolar parameters, otherwise the left edge.
    private var origin: Double { spec.min < 0 && spec.max > 0 ? 0 : spec.min }
    private var gradient: LinearGradient? {
        if isWhiteBalance && spec.key == "temperature" {
            return LinearGradient(colors: [Color(hex: 0x4C8DFF), Color(hex: 0xD8D8DC), Color(hex: 0xF5C044)], startPoint: .leading, endPoint: .trailing)
        }
        if isWhiteBalance && spec.key == "tint" {
            return LinearGradient(colors: [Color(hex: 0x46B97A), Color(hex: 0xD8D8DC), Color(hex: 0xD65BD0)], startPoint: .leading, endPoint: .trailing)
        }
        if spec.hue {
            return LinearGradient(colors: stride(from: 0.0, through: 1.0, by: 1.0 / 6).map { Color(hue: $0, saturation: 0.7, brightness: 0.9) },
                                  startPoint: .leading, endPoint: .trailing)
        }
        return nil
    }

    private var formatted: String { format(value) }

    private func format(_ value: Double) -> String {
        if spec.key == "temperature" && isWhiteBalance { return "\(Int(value.rounded()))\u{2009}K" }
        if spec.hue { return "\(Int(value.rounded()))°" }
        let signed = spec.min < 0 && abs(value) >= spec.step / 2  // zero carries no sign
        let s = String(format: signed ? "%+.\(spec.precision)f" : "%.\(spec.precision)f", signed ? value : abs(value))
        return s.replacingOccurrences(of: "-", with: "\u{2212}")
    }

    var body: some View { sliderBody.demoAnchor("slider.\(spec.key)") }

    private var sliderBody: some View {
        VStack(spacing: 2) {
            HStack(spacing: 6) {
                Text(spec.label)
                    .font(FX.T.label)
                    .foregroundStyle(isChanged ? FX.C.textPrimary : FX.C.textSecondary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if let p = proposal {
                    Text(format(p.to))
                        .font(FX.T.value)
                        .foregroundStyle(p.on ? FX.C.suggestion : FX.C.textTertiary)
                        .strikethrough(!p.on)
                        .help("Suggested by Assist; now \(formatted)")
                    Button(action: p.toggle) {
                        RoundedRectangle(cornerRadius: 3)
                            .fill(p.on ? FX.C.accent : .clear)
                            .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(p.on ? FX.C.accent : FX.C.borderStrong, lineWidth: 1.5))
                            .overlay { if p.on { Image(systemName: "checkmark").font(.system(size: 8, weight: .bold)).foregroundStyle(FX.C.textOnAccent) } }
                            .frame(width: 14, height: 14)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Use suggested \(spec.label)")
                    .accessibilityAddTraits(p.on ? .isSelected : [])
                } else {
                    Text(formatted)
                        .font(FX.T.value)
                        .foregroundStyle(isChanged ? FX.C.textPrimary : FX.C.textTertiary)
                }
            }
            GeometryReader { g in track(width: g.size.width) }
                .frame(height: 16)
        }
        .frame(height: 34)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { reset() }
        .help("\(spec.label) · double-click to reset · Option-drag for fine control")
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
            let dir: Double = (press.key == .leftArrow || press.key == .downArrow) ? -1 : 1
            let big: Double = press.modifiers.contains(.shift) ? 10 : 1
            set(value + dir * spec.step * big)
            onCommit()
            return .handled
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spec.label)
        .accessibilityValue(formatted)
        .accessibilityAdjustableAction { direction in
            set(value + (direction == .increment ? spec.step : -spec.step))
            onCommit()
        }
    }

    private func track(width w: CGFloat) -> some View {
        let p = position(value, w), z = position(origin, w)
        let thumb = FX.S.sliderThumb
        return ZStack(alignment: .leading) {
            Capsule().fill(FX.C.sliderTrack).frame(height: FX.S.sliderTrack)
            if let gradient {
                Capsule().fill(gradient).opacity(0.85).frame(height: FX.S.sliderTrack)
            } else {
                Capsule().fill(FX.C.accent)
                    .frame(width: abs(p - z), height: FX.S.sliderTrack)
                    .offset(x: min(p, z))
            }
            if let pr = proposal {
                let g = position(pr.to, w)
                Capsule().fill(FX.C.accent.opacity(pr.on ? 0.55 : 0.2))
                    .frame(width: abs(g - p), height: FX.S.sliderTrack)
                    .offset(x: min(g, p))
                Circle().fill(FX.C.accentSubtle)
                    .overlay(Circle().strokeBorder(FX.C.accent.opacity(pr.on ? 1 : 0.4), lineWidth: 2))
                    .frame(width: thumb - 2, height: thumb - 2)
                    .offset(x: g - (thumb - 2) / 2)
                    .accessibilityHidden(true)
            }
            Circle().fill(FX.C.sliderThumb)
                .shadow(color: .black.opacity(0.45), radius: 2, y: 1)
                .overlay(Circle().strokeBorder(focused ? FX.C.accent : .black.opacity(0.2), lineWidth: focused ? 2 : 0.5))
                .frame(width: thumb, height: thumb)
                // Grows only while held (state, shown instantly on pointer-down); hover shows a cursor, not motion.
                .scaleEffect(anchor != nil ? 1.15 : 1)
                .offset(x: p - thumb / 2)
        }
        .frame(width: w, height: 16)
        .contentShape(Rectangle())
        .onHover { inside in
            guard inside != cursorPushed else { return }
            if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
            cursorPushed = inside
        }
        // A slider that disappears under the pointer (photo switch, section collapse) must not strand the cursor.
        .onDisappear { if cursorPushed { NSCursor.pop(); cursorPushed = false } }
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .local)
                .onChanged { g in drag(to: g.location.x, startX: g.startLocation.x, width: w) }
                .onEnded { _ in anchor = nil; onCommit() }
        )
    }

    private func position(_ v: Double, _ w: CGFloat) -> CGFloat {
        CGFloat((min(max(v, spec.min), spec.max) - spec.min) / range) * w
    }

    private func drag(to x: CGFloat, startX: CGFloat, width w: CGFloat) {
        let fine = NSEvent.modifierFlags.contains(.option)
        guard w > 0 else { return }
        if anchor == nil {
            focused = true
            // On the thumb: keep the grab offset. On the track: jump there first (not when fine-adjusting).
            if abs(startX - position(value, w)) > FX.S.sliderThumb / 2 && !fine {
                set(spec.min + Double(startX / w) * range)
            }
            anchor = (startX, value, fine)
        } else if let a = anchor, a.fine != fine {
            anchor = (x, value, fine) // re-anchor so switching speed never jumps the thumb
        }
        guard let a = anchor else { return }
        set(a.v + Double((x - a.x) / w) * range * (a.fine ? 0.1 : 1))
    }

    private func set(_ v: Double) {
        let snapped = (min(max(v, spec.min), spec.max) / spec.step).rounded() * spec.step
        if snapped != value { value = snapped }
    }

    private func reset() {
        value = spec.default
        onCommit()
    }
}

// MARK: - Histogram

/// RGB histogram computed from the preview (64 bins per channel), drawn with screen blending.
struct HistogramView: View {
    let image: NSImage?
    let exif: [String]
    /// The pixel under the pointer (0...1 sRGB per channel), drawn as one tick per channel.
    var marker: [Double]? = nil
    /// When given, the corner triangles toggle the clipping overlay on the photo (J).
    var clipping: Binding<Bool>? = nil
    @State private var bins: (r: [Double], g: [Double], b: [Double], clipLo: Bool, clipHi: Bool)?

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                RoundedRectangle(cornerRadius: 10).fill(.black.opacity(0.3))
                if let bins {
                    Canvas { ctx, size in
                        ctx.blendMode = .screen
                        for (vals, color) in [(bins.r, Color(hex: 0xE5484D)), (bins.g, Color(hex: 0x46B97A)), (bins.b, Color(hex: 0x4C8DFF))] {
                            var path = Path()
                            path.move(to: CGPoint(x: 0, y: size.height))
                            for (i, v) in vals.enumerated() {
                                path.addLine(to: CGPoint(x: size.width * CGFloat(i) / CGFloat(vals.count - 1),
                                                         y: size.height - CGFloat(v) * (size.height - 6)))
                            }
                            path.addLine(to: CGPoint(x: size.width, y: size.height))
                            ctx.fill(path, with: .color(color.opacity(0.6)))
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    if let marker, marker.count == 3 {
                        Canvas { ctx, size in
                            for (v, color) in zip(marker, [Color(hex: 0xFF7A7A), Color(hex: 0x6BE29A), Color(hex: 0x7AAAFF)]) {
                                let x = (size.width * CGFloat(v)).rounded() + 0.5
                                ctx.stroke(Path { $0.move(to: CGPoint(x: x, y: 0)); $0.addLine(to: CGPoint(x: x, y: size.height)) },
                                           with: .color(color), lineWidth: 1.5)
                            }
                        }
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                    }
                    clipMarks(lo: bins.clipLo, hi: bins.clipHi)
                } else {
                    Text("Histogram appears when the preview is ready")
                        .font(FX.T.caption).foregroundStyle(FX.C.textTertiary)
                }
            }
            .frame(height: 76)
            .accessibilityLabel("RGB histogram")
            HStack {
                ForEach(Array(exif.enumerated()), id: \.offset) { i, e in
                    if i > 0 { Spacer(minLength: 4) }
                    Text(e).lineLimit(1)
                }
            }
            .font(.system(size: 10.5, weight: .medium, design: .monospaced))
            .foregroundStyle(FX.C.textSecondary)
        }
        .padding(.horizontal, FX.S.s3)
        .padding(.top, FX.S.s3)
        .task(id: image.map(ObjectIdentifier.init)) {
            // Off the main thread: downsampling every preview frame on main took over half of it during a drag.
            guard let cg = image?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { bins = nil; return }
            let result = await Self.computeOffMain(cg)
            if !Task.isCancelled { bins = result }
        }
    }

    private func clipMarks(lo: Bool, hi: Bool) -> some View {
        let on = clipping?.wrappedValue ?? false
        return HStack {
            clipMark(rotation: -90, color: on ? FX.C.clipShadow : (lo ? Color(hex: 0x4C8DFF) : FX.C.textTertiary.opacity(0.5)),
                     label: "Shadow clipping")
            Spacer()
            clipMark(rotation: 90, color: on ? FX.C.clipHigh : (hi ? FX.C.warning : FX.C.textTertiary.opacity(0.5)),
                     label: "Highlight clipping")
        }
        .padding(2)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    @ViewBuilder private func clipMark(rotation: Double, color: Color, label: String) -> some View {
        let glyph = Image(systemName: "triangle.fill").rotationEffect(.degrees(rotation))
            .font(.system(size: 6)).foregroundStyle(color)
        if let clipping {
            // A toggle: the overlay appears and disappears instantly.
            Button { clipping.wrappedValue.toggle() } label: { glyph.frame(width: 18, height: 18).contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .help("\(label) · click to show clipping on the photo (J)")
                .accessibilityLabel("Show clipping")
                .accessibilityAddTraits(clipping.wrappedValue ? .isSelected : [])
        } else {
            glyph.padding(3).help(label)
        }
    }

    typealias Bins = (r: [Double], g: [Double], b: [Double], clipLo: Bool, clipHi: Bool)

    /// Runs on the global executor (a nonisolated async function in Swift 5 mode), never on the main actor.
    nonisolated static func computeOffMain(_ cg: CGImage) async -> Bins? { compute(cg) }

    /// Downsamples to 128 px wide, then bins 64 levels per channel.
    nonisolated static func compute(_ cg: CGImage) -> Bins? {
        guard cg.width > 0 else { return nil }
        let w = 128, h = max(1, 128 * cg.height / cg.width)
        var px = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .low
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        var r = [Double](repeating: 0, count: 64), g = r, b = r
        for i in stride(from: 0, to: px.count, by: 4) {
            r[Int(px[i]) >> 2] += 1; g[Int(px[i + 1]) >> 2] += 1; b[Int(px[i + 2]) >> 2] += 1
        }
        let n = Double(w * h)
        let peak = max(r.max() ?? 1, g.max() ?? 1, b.max() ?? 1, 1)
        let norm = { (a: [Double]) in a.map { ($0 / peak).squareRoot() } }
        return (norm(r), norm(g), norm(b), (r[0] + g[0] + b[0]) / (3 * n) > 0.01, (r[63] + g[63] + b[63]) / (3 * n) > 0.01)
    }
}

// MARK: - Window chrome

/// Hides the system window title (macOS 14 has no `.toolbar(removing: .title)`); `WindowTitle` replaces it.
struct HiddenWindowTitle: NSViewRepresentable {
    final class Probe: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            window?.titleVisibility = .hidden
        }
    }
    func makeNSView(context: Context) -> NSView { Probe() }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

// MARK: - Brand

/// The Fixtone mark (R2): a safelight, lit above the line, with a three-step tone ramp below it
/// (shadows, mid-tones, highlights). Below 24 pt it draws the small form (R7), lit over latent grey,
/// because the slices merge. Geometry is in 64-unit space, matching docs/design/brand/fixtone-mark.svg.
///
/// `developed: false → true` plays the first-run "develop-in": the lit half is there with the mark,
/// then the tone slices come up shadows-first, like a print in the developer. Opacity only, under
/// 350 ms, on the empty library only; with Reduce Motion the slices simply fade in together.
struct BrandMark: View {
    var size: CGFloat = 48
    var developed: Bool = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let tones: [(x0: CGFloat, x1: CGFloat, color: Color)] =
        [(0, 22, FX.C.toneShadow), (24, 40, FX.C.toneMid), (42, 64, FX.C.toneLight)]
    /// Non-uniform stagger: the eye reads the first step, then the ramp as one gesture.
    private static let delays: [Double] = [0.08, 0.12, 0.15]

    var body: some View {
        let u = size / 64, small = size < 24
        ZStack(alignment: .topLeading) {
            Rectangle().fill(FX.C.accent)
                .frame(width: size, height: (small ? 27 : 28.5) * u)
            if small {
                Rectangle().fill(FX.C.latent)
                    .frame(width: size, height: 31 * u).offset(y: 33 * u)
            } else {
                ForEach(Self.tones.indices, id: \.self) { i in
                    let t = Self.tones[i]
                    Rectangle().fill(t.color)
                        .frame(width: (t.x1 - t.x0) * u, height: 32 * u)
                        .offset(x: t.x0 * u, y: 32 * u)
                        .opacity(developed ? 1 : 0)
                        .animation(reduceMotion ? FX.M.enter : FX.M.enter.delay(Self.delays[i]), value: developed)
                }
            }
        }
        .frame(width: size, height: size, alignment: .topLeading)
        .clipShape(Circle().inset(by: 5 * u))
        .accessibilityElement()
        .accessibilityLabel("Fixtone")
    }
}

/// First run / empty library: one headline, what Fixtone does with your files, one primary action.
struct EmptyLibraryView: View {
    let onImport: () -> Void
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// First-run entrance: one container, non-uniform stagger (0 / 50 / 90 ms), opacity + small transform.
    private func enter(_ delay: Double, scale: Bool = false) -> some ViewModifier {
        EntranceModifier(shown: shown, delay: reduceMotion ? 0 : delay, scale: scale, reduce: reduceMotion)
    }

    var body: some View {
        VStack(spacing: FX.S.s4) {
            BrandMark(size: 48, developed: shown).modifier(enter(0, scale: true))
            Text("Import your first photos").font(FX.T.display).foregroundStyle(FX.C.textPrimary)
                .modifier(enter(0.05))
            Text("Fixtone keeps your originals where they are and stores every edit as instructions, so nothing you do here changes the files on disk.")
                .font(FX.T.body).foregroundStyle(FX.C.textSecondary).multilineTextAlignment(.center)
                .modifier(enter(0.09))
            VStack(spacing: FX.S.s2) {
                Button(action: onImport) { Label("Import Photos…", systemImage: "square.and.arrow.down") }
                    .buttonStyle(FXButtonStyle(kind: .primary))
                Text("or drop a folder or a memory card here · ⇧⌘I").font(FX.T.caption).foregroundStyle(FX.C.textTertiary)
            }
            .frame(maxWidth: .infinity)
            .padding(FX.S.s6)
            .overlay(RoundedRectangle(cornerRadius: FX.R.lg).strokeBorder(FX.C.borderDefault, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
            .modifier(enter(0.09))
        }
        .frame(maxWidth: 420)
        .padding(FX.S.s8)
        .onAppear { shown = true }
    }
}

/// An empty grid caused by filters or search (or an empty collection): says why, offers the way out.
struct NoMatchesView: View {
    var title = "No photos match"
    var message = "The current filters or search hide every photo in this source."
    let action: (() -> Void)?

    var body: some View {
        VStack(spacing: FX.S.s3) {
            Image(systemName: "line.3.horizontal.decrease.circle").font(.system(size: 28)).foregroundStyle(FX.C.textTertiary)
            Text(title).font(FX.T.title).foregroundStyle(FX.C.textPrimary)
            Text(message).font(FX.T.body).foregroundStyle(FX.C.textSecondary).multilineTextAlignment(.center)
            if let action {
                Button("Clear Filters", action: action).buttonStyle(FXButtonStyle(kind: .neutral))
                    .keyboardShortcut("l", modifiers: [.command, .option])
            }
        }
        .frame(maxWidth: 360)
        .padding(FX.S.s8)
    }
}

private struct EntranceModifier: ViewModifier {
    let shown: Bool, delay: Double, scale: Bool, reduce: Bool
    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .scaleEffect(shown || reduce || !scale ? 1 : 0.95)
            .offset(y: shown || reduce || scale ? 0 : 6)
            .animation((reduce ? Animation.easeOut(duration: 0.2) : FX.M.entrance).delay(delay), value: shown)
    }
}

// MARK: - Performance

/// Re-evaluates `content` only when `key` changes. Use with `.equatable()` for subtrees that read a
/// broadly published model (DevelopModel.settings changes on every slider tick).
struct Skippable<Key: Equatable, Content: View>: View, Equatable {
    let key: Key
    @ViewBuilder let content: () -> Content
    var body: some View { content() }
    static func == (a: Self, b: Self) -> Bool { a.key == b.key }
}
