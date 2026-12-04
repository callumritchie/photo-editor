// Demo reel capture (dev only). PE_DEMO=<scene> with PE_SNAPSHOT_FRAMES=<dir> plays a scripted scene in
// Develop and saves the window after each step as frame_NNN.png, with timeline.json: per frame, a label,
// any values that move (exposure, the divider) and the window rectangles of the controls the reel's
// drawn cursor and camera aim at (`demoAnchor`). There is no mouse: the app drives itself, so every take
// is identical. scripts/capture-demo.sh runs all scenes; demo/ (Remotion) turns them into the reel.

import AppKit
import SwiftUI

enum DemoAnchors {
    static let on = ProcessInfo.processInfo.environment["PE_DEMO"] != nil
    /// Window-content rectangles (points, top-left origin) by name, kept up to date while the demo runs.
    @MainActor static var frames: [String: CGRect] = [:]
}

private struct DemoAnchor: ViewModifier {
    let id: String
    func body(content: Content) -> some View {
        // onGeometryChange fires on any layout change, the window's resize included (a GeometryReader's
        // onChange missed that, leaving the inspector's rectangles where a smaller window had put them).
        content
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { DemoAnchors.frames[id] = $0 }
            .onDisappear { DemoAnchors.frames[id] = nil }
    }
}

extension View {
    /// Records this view's window rectangle for the demo reel (only while PE_DEMO is set).
    @ViewBuilder func demoAnchor(_ id: String) -> some View {
        if DemoAnchors.on { modifier(DemoAnchor(id: id)) } else { self }
    }
}

@MainActor
private final class DemoRecorder {
    let dir: URL
    var frames: [[String: Any]] = []
    init(dir: URL) {
        self.dir = dir
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    /// Wait for the render and SwiftUI to settle, then save the window and what it shows.
    func snap(_ model: DevelopModel, _ label: String, values: [String: Double] = [:], settle: Double = 0.12) async {
        while !model.renderIdle { try? await Task.sleep(for: .milliseconds(15)) }
        try? await Task.sleep(for: .seconds(settle))
        let i = frames.count
        AppDelegate.snapshot(to: dir.appendingPathComponent(String(format: "frame_%03d.png", i)))
        let anchors = DemoAnchors.frames.mapValues { ["x": $0.minX, "y": $0.minY, "w": $0.width, "h": $0.height] }
        frames.append(["frame": i, "label": label, "values": values, "anchors": anchors])
    }

    func finish() {
        let window = NSApp.windows.first { $0.isVisible && $0.contentView != nil }
        let size = window?.contentView?.bounds.size ?? .zero
        let out: [String: Any] = ["window": ["w": size.width, "h": size.height, "scale": window?.backingScaleFactor ?? 2],
                                  "frames": frames]
        if let data = try? JSONSerialization.data(withJSONObject: out, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: dir.appendingPathComponent("timeline.json"))
        }
        exit(0)
    }
}

extension DevelopModel {
    /// Runs the scene named by PE_DEMO, if any (called once the photo has loaded).
    func demoIfRequested() {
        let env = ProcessInfo.processInfo.environment
        guard let scene = env["PE_DEMO"], let dir = env["PE_SNAPSHOT_FRAMES"] else { return }
        let rec = DemoRecorder(dir: URL(fileURLWithPath: dir))
        Task {
            try? await Task.sleep(for: .seconds(2.5))  // first render, window and analysis settle
            switch scene {
            case "exposure": await demoExposure(rec)
            case "split": await demoSplit(rec)
            case "assist": await demoAssist(rec, env: env)
            case "mask": await demoMask(rec)
            case "presets": await demoPresets(rec, names: (env["PE_DEMO_PRESETS"] ?? "").split(separator: ",").map(String.init))
            default: await rec.snap(self, "still")
            }
            rec.finish()
        }
    }

    private func demoExposure(_ rec: DemoRecorder) async {
        let n = 40, base = settings.number("exposure") ?? 0
        for k in 0..<n {
            let t = Double(k) / Double(n - 1)
            // Up to +1.1 EV, down to −0.8 EV, back: one smooth drag.
            let v = ((base + sin(t * 2 * .pi) * 0.95 + 0.15 * sin(t * 4 * .pi)) * 100).rounded() / 100
            settings.setNumber("exposure", v)
            requestRender()
            await rec.snap(self, "exposure", values: ["exposure": v], settle: 0.06)
        }
    }

    private func demoSplit(_ rec: DemoRecorder) async {
        compare = .split
        let n = 36
        for k in 0..<n {
            let t = Double(k) / Double(n - 1)
            let x = 0.5 + 0.32 * sin(t * 2 * .pi)  // right, left, back to the middle
            compareLive.splitX = x
            await rec.snap(self, "split", values: ["splitX": x], settle: 0.05)
        }
    }

    private func demoAssist(_ rec: DemoRecorder, env: [String: String]) async {
        guard let p1 = env["PE_DEMO_ANSWER"].flatMap({ FileManager.default.contents(atPath: $0) })
                .flatMap({ try? JSONDecoder().decode(AssistProposal.self, from: $0) }),
              let p2 = env["PE_DEMO_TRY"].flatMap({ FileManager.default.contents(atPath: $0) })
                .flatMap({ try? JSONDecoder().decode(AssistProposal.self, from: $0) }) else { return }
        let prompt = env["PE_DEMO_PROMPT"] ?? "brighter and more vivid, bring out the clouds"
        inspectorTab = .assist
        await rec.snap(self, "idle")
        assist.prompt = prompt
        assist.phase = .thinking
        await rec.snap(self, "thinking")
        // The answer lands; pins come a beat later.
        markerLive.visible = false
        assist.proposal = p1
        assist.turns = [AssistTurn(prompt: prompt, explanation: p1.explanation, changes: p1.changes)]
        assist.draftRequests = 1
        assist.phase = .result
        updateAssistPreview()
        await rec.snap(self, "answer", settle: 0.4)
        markerLive.visible = true
        await rec.snap(self, "pins", settle: 0.45)
        markerLive.hovered = 1
        await rec.snap(self, "hover", settle: 0.25)
        markerLive.hovered = nil
        markerLive.open = 1
        await rec.snap(self, "open", settle: 0.3)
        // Try on suggestion 1: a follow-up that builds on the draft (the real saved answer).
        let tried = assistMarkers.first { $0.number == 1 }?.text ?? ""
        markerLive.open = nil
        assist.prompt = tried
        assist.refining = true
        await rec.snap(self, "trying")
        assist.refining = false
        assist.proposal = p2
        assist.turns.append(AssistTurn(prompt: tried, explanation: p2.explanation, changes: p2.changes, fromSuggestion: 1))
        assist.draftRequests = 2
        assist.generation += 1
        updateAssistPreview()
        await rec.snap(self, "tried", settle: 0.45)
        inspectorTab = .adjust
        await rec.snap(self, "ghosts", settle: 0.3)
        applyAssist(reduceMotion: true)
        await rec.snap(self, "applied", settle: 0.4)
    }

    /// Hover two presets (the photo previews each), apply the second, then sweep the divider between the
    /// original and the preset's look.
    private func demoPresets(_ rec: DemoRecorder, names: [String]) async {
        let all = (try? core.presets()) ?? []
        let picked = names.compactMap { n in all.first { $0.name == n } }
        guard picked.count == 2 else { return }
        await rec.snap(self, "base", settle: 0.4)
        previewPreset(picked[0].id, amount: 1)
        await rec.snap(self, "hoverA", settle: 0.3)
        previewPreset(picked[1].id, amount: 1)
        await rec.snap(self, "hoverB", settle: 0.3)
        applyPreset(picked[1].id)
        previewPreset(nil, amount: 1)
        await rec.snap(self, "applied", settle: 0.4)
        compare = .split
        let n = 36
        for k in 0..<n {
            let t = Double(k) / Double(n - 1)
            let x = 0.5 + 0.34 * sin(t * 2 * .pi)
            compareLive.splitX = x
            await rec.snap(self, "split", values: ["splitX": x], settle: 0.05)
        }
    }

    private func demoMask(_ rec: DemoRecorder) async {
        await rec.snap(self, "before")
        addMask(.subject)
        // Subject detection runs on device and the overlay draws once the mask's raster is ready.
        try? await Task.sleep(for: .seconds(6))
        requestRender()  // the overlay is made with a render, so ask for one now the mask is ready
        await rec.snap(self, "subject", settle: 0.6)
    }
}
