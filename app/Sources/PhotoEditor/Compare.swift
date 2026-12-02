// Compare (Assist v2, stage 1): Original (\) shows the unedited photo; Split (Y) shows a before image to
// the left of a divider you drag. While Assist suggestions are showing, "before" is the photo as it is now
// and the right half is the suggestion; otherwise "before" is the original, with this photo's geometry so
// the halves line up. Decided on the "Assist v2 · All together" board (docs/design/ASSIST_BRIEF.md).
//
// The divider tracks the pointer 1:1 and stops hard at the edges (it shows a value, not an object). Only
// the mask moves while dragging: neither image re-renders. Keyboard toggles never animate.

import AppKit
import SwiftUI

enum CompareMode: Equatable { case off, original, split }

/// The divider position changes on every pointer move, so it lives apart from `DevelopModel`: only the
/// split overlay observes it, and the inspector is not re-evaluated while you drag (slider perf budget).
@MainActor
final class CompareState: ObservableObject {
    /// Fraction of the shown image, 0...1.
    @Published var splitX = 0.5
    @Published var dragging = false
}

extension DevelopModel {
    /// The photo with no edits but with this photo's geometry (crop, transform, lens, orientation), so a
    /// split against it lines up.
    var originalAligned: DevelopSettings {
        var o = DevelopSettings()
        for k in ["crop", "transform", "lens", "applyOrientation"] {
            if let v = settings.value[[Substring(k)][...]] { o.value[[Substring(k)][...]] = v }
        }
        return o
    }

    /// What the left of the divider shows: the photo now while suggestions are showing, else the original.
    /// "Now" is the committed state, not the working settings: those change on every slider tick, and the
    /// before image would then re-render every frame of a drag (measured: +5–8 ms per tick).
    var beforeSettings: DevelopSettings { assist.phase == .result ? (state?.settings ?? settings) : originalAligned }

    var compareLabels: (before: String, after: String) {
        assist.phase == .result
            ? ("Now", "This answer · \(assist.accepted.count) change\(assist.accepted.count == 1 ? "" : "s")")
            : ("Original", "Edited")
    }

    /// `\`: the original, unedited photo (no crop). Off again on any edit.
    func toggleOriginal() { compare = compare == .original ? .off : .original }
    /// `Y`: before and after, side by side. Not at 1:1, where the two halves would not line up.
    func toggleSplit() {
        guard !zoomed else { return }
        compare = compare == .split ? .off : .split
    }

    /// Suggestions arriving switch Split on (now | suggested); Apply or Discard goes back to the mode before.
    func syncAssistCompare(showing: Bool) {
        if DevFlags.perfOff.contains("split") { return }
        if showing, compareBeforeAssist == nil {
            compareBeforeAssist = compare
            if !zoomed { compare = .split }
        } else if !showing, let previous = compareBeforeAssist {
            compareBeforeAssist = nil
            compare = previous
        }
    }

    /// Snapshot aid (dev only): PE_COMPARE=original|split, PE_SPLIT_X=0.3.
    func applyCompareEnvIfRequested() {
        let env = ProcessInfo.processInfo.environment
        if let x = Double(env["PE_SPLIT_X"] ?? "") { compareLive.splitX = min(max(x, 0), 1) }
        switch env["PE_COMPARE"] {
        case "original": compare = .original
        case "split": compare = .split
        default: break
        }
    }
}

// MARK: - Views

/// The before image to the left of the divider, the divider, its handle and the two labels.
///
/// Equatable so a slider tick in the parent doesn't re-evaluate it, but it must not observe `live` itself:
/// SwiftUI then skips the object's updates too and the divider never redraws (it stayed put while you
/// dragged). The observing view is the child.
struct CompareSplitOverlay: View, Equatable {
    let live: CompareState
    let before: NSImage
    let beforeLabel: String
    let afterLabel: String

    static func == (a: Self, b: Self) -> Bool {
        a.live === b.live && a.before === b.before && a.beforeLabel == b.beforeLabel && a.afterLabel == b.afterLabel
    }

    var body: some View {
        CompareSplitContent(live: live, before: before, beforeLabel: beforeLabel, afterLabel: afterLabel)
    }
}

private struct CompareSplitContent: View {
    @ObservedObject var live: CompareState
    let before: NSImage
    let beforeLabel: String
    let afterLabel: String
    @State private var grabOffset: CGFloat?
    @State private var overLine = false
    @State private var overHandle = false
    @State private var cursorPushed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let handle: CGFloat = 32
    private static let hit: CGFloat = 44

    var body: some View {
        GeometryReader { g in
            let w = max(g.size.width, 1)
            let x = live.splitX * w
            let _ = SplitDragTest.rendered(live.splitX)
            ZStack(alignment: .topLeading) {
                Image(nsImage: before)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: g.size.width, height: g.size.height)
                    .mask(alignment: .leading) { Rectangle().frame(width: max(0, x)) }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)

                Rectangle()
                    .fill(FX.C.onPhotoLine)
                    .frame(width: 1, height: g.size.height)
                    .shadow(color: FX.C.photoShadow, radius: 1)
                    .offset(x: x - 0.5)
                    .allowsHitTesting(false)

                tag(beforeLabel).opacity(x > 72 ? 1 : 0)
                    .frame(width: g.size.width, height: g.size.height, alignment: .bottomLeading)
                    .padding(.leading, 10).padding(.bottom, 10)
                    .allowsHitTesting(false)
                tag(afterLabel).opacity(w - x > 72 ? 1 : 0)
                    .frame(width: g.size.width, height: g.size.height, alignment: .bottomTrailing)
                    .padding(.trailing, 10).padding(.bottom, 10)
                    .allowsHitTesting(false)

                // A drag on the line (or the handle) moves it; the rest of the photo keeps its own gestures.
                Color.clear
                    .frame(width: 32, height: g.size.height)
                    .contentShape(Rectangle())
                    .offset(x: x - 16)
                    .gesture(drag(width: w, x: x))
                    .onHover { overLine = $0; updateCursor() }

                // Hover lifts the handle a little; pressing settles it and brightens its ring.
                let pressed = live.dragging
                Circle()
                    .fill(FX.C.onPhotoDim)
                    .overlay(Circle().strokeBorder(FX.C.onPhotoLine, lineWidth: pressed ? 2.5 : 1.5))
                    .overlay(Image(systemName: "chevron.left.chevron.right").font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(FX.C.onPhotoLine))
                    .frame(width: Self.handle, height: Self.handle)
                    .scaleEffect(reduceMotion ? 1 : (pressed ? 0.97 : (overHandle ? 1.06 : 1)))
                    .animation(reduceMotion ? nil : FX.M.press, value: overHandle)
                    .animation(reduceMotion ? nil : FX.M.press, value: pressed)
                    .shadow(color: FX.C.photoShadow, radius: 5, y: 2)
                    .frame(width: Self.hit, height: Self.hit)
                    .contentShape(Rectangle())
                    .offset(x: x - Self.hit / 2, y: g.size.height / 2 - Self.hit / 2)
                    .gesture(drag(width: w, x: x))
                    .onHover { overHandle = $0; updateCursor() }
                    .accessibilityElement()
                    .accessibilityLabel("Compare position")
                    .accessibilityValue("\(beforeLabel) on the left, \(afterLabel) on the right, \(Int((live.splitX * 100).rounded())) percent")
                    .accessibilityAdjustableAction { dir in
                        switch dir {
                        case .increment: live.splitX = min(1, live.splitX + 0.05)
                        case .decrement: live.splitX = max(0, live.splitX - 0.05)
                        @unknown default: break
                        }
                    }
            }
            .coordinateSpace(.named("compare"))
            .onAppear { SplitDragTest.runIfRequested(frame: g.frame(in: .global), live: live) }
        }
    }

    private func tag(_ text: String) -> some View {
        Text(text.uppercased())
            .font(FX.T.micro)
            .tracking(0.3)
            .foregroundStyle(FX.C.onPhotoLine)
            .padding(.horizontal, 8).frame(height: 20)
            .background(RoundedRectangle(cornerRadius: FX.R.xs).fill(FX.C.onPhotoDim))
    }

    /// 1:1 from where you grabbed it, hard stop at the edges, no animation.
    private func drag(width: CGFloat, x: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named("compare"))
            .onChanged { v in
                if grabOffset == nil { grabOffset = v.startLocation.x - x; live.dragging = true }
                live.splitX = min(max((v.location.x - (grabOffset ?? 0)) / width, 0), 1)
            }
            .onEnded { _ in grabOffset = nil; live.dragging = false }
    }

    /// One resize cursor while the pointer is over the line or the handle (they overlap, so their hovers are
    /// tracked apart and the cursor is pushed and popped once).
    private func updateCursor() {
        let want = overLine || overHandle
        guard want != cursorPushed else { return }
        cursorPushed = want
        if want { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
    }
}

/// Regression check (dev only): PE_TEST_SPLIT_DRAG=from,to (fractions of the photo's width) presses the
/// divider's handle and drags it with real mouse events sent to the window, so they take the same
/// hit-testing and gesture path as the pointer. Writes "splitX <value> rendered <value>" to PE_PERF_OUT:
/// the first is the state, the second what the divider last drew (they differed when it was stuck).
@MainActor
enum SplitDragTest {
    private static var ran = false
    private static var lastRendered = -1.0
    static func rendered(_ x: Double) { lastRendered = x }

    static func runIfRequested(frame: CGRect, live: CompareState) {
        let env = ProcessInfo.processInfo.environment
        guard !ran, let spec = env["PE_TEST_SPLIT_DRAG"], let out = env["PE_PERF_OUT"] else { return }
        let v = spec.split(separator: ",").compactMap { Double($0) }
        guard v.count == 2 else { return }
        ran = true
        Task { @MainActor in
            func write(_ s: String) { try? s.write(toFile: out, atomically: true, encoding: .utf8) }
            // Wait for the window (up to 6 s), then let it settle: markers enter, the before image arrives.
            var window: NSWindow?
            for _ in 0..<60 where window == nil {
                window = NSApp.windows.first { $0.isVisible && $0.isMainWindow } ?? NSApp.windows.first { $0.isVisible && $0.contentView != nil }
                if window == nil { try? await Task.sleep(for: .milliseconds(100)) }
            }
            guard let window, let content = window.contentView else { write("no window\n"); return }
            // Gestures only run in the key window, and a launched app isn't always brought to the front.
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            // Settle: markers enter, the before image arrives, an Object selection finishes snapping.
            try? await Task.sleep(for: .seconds(Double(ProcessInfo.processInfo.environment["PE_TEST_SETTLE"] ?? "") ?? 2))
            // SwiftUI's global space is the window content's, top-left origin; AppKit's is bottom-left.
            let y = content.bounds.height - frame.midY
            let send = { (type: NSEvent.EventType, fx: Double) in
                let p = NSPoint(x: frame.minX + fx * frame.width, y: y)
                guard let e = NSEvent.mouseEvent(with: type, location: p, modifierFlags: [],
                                                 timestamp: ProcessInfo.processInfo.systemUptime,
                                                 windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                                                 clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1) else { return }
                window.sendEvent(e)
            }
            live.splitX = v[0]
            try? await Task.sleep(for: .milliseconds(300))
            send(.mouseMoved, v[0])
            send(.leftMouseDown, v[0])
            for i in 1...20 {
                try? await Task.sleep(for: .milliseconds(16))
                send(.leftMouseDragged, v[0] + (v[1] - v[0]) * Double(i) / 20)
            }
            send(.leftMouseUp, v[1])
            try? await Task.sleep(for: .milliseconds(500))
            write(String(format: "splitX %.3f rendered %.3f\n", live.splitX, lastRendered))
        }
    }
}

/// Shown on the photo while the original is displayed, so it is never mistaken for your edit.
struct OriginalPill: View {
    var body: some View {
        HStack(spacing: 6) {
            Text("Original, unedited")
            Text("\\").font(FX.T.value)
        }
        .font(FX.T.caption.weight(.semibold))
        .foregroundStyle(FX.C.surface1)
        .padding(.horizontal, 10).frame(height: 24)
        .background(Capsule().fill(FX.C.textPrimary))
        .padding(.top, 10)
        .allowsHitTesting(false)
        .accessibilityLabel("Showing the original, unedited photo")
    }
}

/// Original · Split, in the photo bar under the photo.
struct CompareControl: View {
    @ObservedObject var model: DevelopModel

    var body: some View {
        HStack(spacing: 2) {
            segment("Original", key: "\\", on: model.compare == .original, help: "Show the original, unedited photo (\\)") {
                model.toggleOriginal()
            }
            segment("Split", key: "Y", on: model.compare == .split, help: model.zoomed ? "Not at 1:1" : "Before and after, side by side (Y)") {
                model.toggleSplit()
            }
            .disabled(model.zoomed)
        }
        .padding(2)
        .background(Capsule().fill(FX.C.glassControl))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Compare")
    }

    private func segment(_ title: String, key: String, on: Bool, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Text(title)
                Text(key).font(FX.T.value).foregroundStyle(on ? FX.C.textOnAccent : FX.C.textTertiary)
            }
            .font(FX.T.caption.weight(.medium))
            .foregroundStyle(on ? FX.C.textOnAccent : FX.C.textSecondary)
            .padding(.horizontal, 9).frame(height: 20)
            .background(Capsule().fill(on ? FX.C.accent : .clear))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
