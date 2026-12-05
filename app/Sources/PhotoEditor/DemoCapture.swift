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
    func snap(_ model: DevelopModel?, _ label: String, values: [String: Double] = [:], settle: Double = 0.12) async {
        while let model, !model.renderIdle { try? await Task.sleep(for: .milliseconds(15)) }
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

extension AppState {
    /// The library scenes (PE_DEMO=library|softfocus), played in the grid rather than in Develop.
    func demoLibraryIfRequested(_ scene: String) {
        guard let dir = ProcessInfo.processInfo.environment["PE_SNAPSHOT_FRAMES"] else { return }
        let rec = DemoRecorder(dir: URL(fileURLWithPath: dir))
        Task {
            try? await Task.sleep(for: .seconds(4))  // thumbnails and analysis badges settle
            if scene == "library" { await demoLibrary(rec) } else { await demoSoftFocus(rec) }
            rec.finish()
        }
    }

    /// Rate, flag and label the photo PE_DEMO_LIBRARY_NAME, then filter the grid by rating and by flag.
    private func demoLibrary(_ rec: DemoRecorder) async {
        let name = ProcessInfo.processInfo.environment["PE_DEMO_LIBRARY_NAME"] ?? ""
        guard let item = images.first(where: { $0.name == name && $0.masterId == nil }) else { return }
        select(item.id)
        await rec.snap(nil, "base", settle: 0.5)
        for r in 1...5 {  // the stars fill one by one, as a click on the fifth star reads on screen
            setRating(r)
            await rec.snap(nil, "rate", values: ["rating": Double(r)], settle: 0.04)
        }
        setFlag(1)
        await rec.snap(nil, "picked", settle: 0.25)
        toggleLabel("green")
        await rec.snap(nil, "labelled", settle: 0.25)
        minRating = 4
        reload()
        await rec.snap(nil, "minRating", settle: 0.6)
        flagFilter = 1
        reload()
        await rec.snap(nil, "pickedOnly", settle: 0.6)
    }

    /// The whole session, then the Soft focus filter narrows the grid to what analysis flagged.
    private func demoSoftFocus(_ rec: DemoRecorder) async {
        await rec.snap(nil, "all", settle: 0.5)
        aiFilter = "softFocus"
        reload()
        await rec.snap(nil, "filtered", settle: 0.6)
    }
}

extension DevelopModel {
    /// Shows `text` in the composer a few characters per frame, as if typed (demoTyping, composer only).
    private func demoType(_ rec: DemoRecorder, _ text: String, label: String) async {
        let chars = Array(text)
        var n = 0
        while n < chars.count {
            n = min(chars.count, n + 3)
            assist.demoTyping = String(chars[..<n])
            await rec.snap(self, label, settle: 0.03)
        }
        assist.demoTyping = nil
    }

    /// Runs the scene named by PE_DEMO, if any (called once the photo has loaded).
    func demoIfRequested() {
        let env = ProcessInfo.processInfo.environment
        guard let scene = env["PE_DEMO"], let dir = env["PE_SNAPSHOT_FRAMES"] else { return }
        let rec = DemoRecorder(dir: URL(fileURLWithPath: dir))
        Task {
            try? await Task.sleep(for: .seconds(2.5))  // first render, window and analysis settle
            switch scene {
            case "presets": await demoPresets(rec, names: (env["PE_DEMO_PRESETS"] ?? "").split(separator: ",").map(String.init))
            case "develop": await demoDevelop(rec)
            case "thread": await demoThread(rec, env: env)
            case "select": await demoSelect(rec, env: env)
            case "style": await demoStyle(rec)
            default: await rec.snap(self, "still")
            }
            rec.finish()
        }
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

    /// Two drags (Exposure, then Shadows), each frame carrying the preview's own render time.
    private func demoDevelop(_ rec: DemoRecorder) async {
        for (key, amp, n) in [("exposure", 0.9, 30), ("shadows", 45.0, 22)] {
            let base = settings.number(key) ?? 0
            for k in 0..<n {
                let t = Double(k) / Double(n - 1)
                let v = ((base + sin(t * .pi) * amp) * 100).rounded() / 100
                settings.setNumber(key, v)
                requestRender()
                await rec.snap(self, key, values: [key: v, "renderMs": Double(lastRenderMs ?? 0)], settle: 0.05)
            }
        }
    }

    private static func proposal(_ path: String?) -> AssistProposal? {
        path.flatMap { FileManager.default.contents(atPath: $0) }.flatMap { try? JSONDecoder().decode(AssistProposal.self, from: $0) }
    }

    /// A conversation from saved answers: an ask, two follow-ups, the suggestions, Try on the first
    /// (its answer saved too), a thumbs up, Apply, then a hand nudge of a slider the answer moved.
    /// PE_DEMO_TURNS lists the answers' files (comma-separated), PE_DEMO_PROMPTS what was asked ("|").
    private func demoThread(_ rec: DemoRecorder, env: [String: String]) async {
        let answers = (env["PE_DEMO_TURNS"] ?? "").split(separator: ",").compactMap { Self.proposal(String($0)) }
        let prompts = (env["PE_DEMO_PROMPTS"] ?? "").split(separator: "|").map(String.init)
        guard answers.count == 4, prompts.count == 3 else { return }
        inspectorTab = .assist
        markerLive.visible = false
        await rec.snap(self, "idle")
        await demoType(rec, prompts[0], label: "type1")
        assist.prompt = prompts[0]
        assist.phase = .thinking
        await rec.snap(self, "thinking")
        assist.proposal = answers[0]
        assist.turns = [AssistTurn(prompt: prompts[0], explanation: answers[0].explanation, changes: answers[0].changes)]
        assist.draftRequests = 1
        assist.phase = .result
        updateAssistPreview()
        await rec.snap(self, "answer1", settle: 0.4)
        for k in 1..<3 {
            await demoType(rec, prompts[k], label: "type\(k + 1)")
            assist.prompt = prompts[k]
            assist.refining = true
            await rec.snap(self, "asking\(k + 1)")
            assist.refining = false
            assist.proposal = answers[k]
            assist.turns.append(AssistTurn(prompt: prompts[k], explanation: answers[k].explanation, changes: answers[k].changes))
            assist.draftRequests += 1
            assist.generation += 1
            updateAssistPreview()
            await rec.snap(self, "answer\(k + 1)", settle: 0.4)
        }
        markerLive.visible = true
        await rec.snap(self, "pins", settle: 0.45)
        markerLive.hovered = 1
        await rec.snap(self, "hover", settle: 0.25)
        markerLive.hovered = nil
        markerLive.open = 1
        await rec.snap(self, "open", settle: 0.3)
        let tried = assistMarkers.first { $0.number == 1 }?.text ?? ""
        markerLive.open = nil
        assist.prompt = tried
        assist.refining = true
        await rec.snap(self, "trying")
        assist.refining = false
        assist.proposal = answers[3]
        assist.turns.append(AssistTurn(prompt: tried, explanation: answers[3].explanation, changes: answers[3].changes, fromSuggestion: 1))
        assist.draftRequests += 1
        assist.generation += 1
        updateAssistPreview()
        await rec.snap(self, "tried", settle: 0.45)
        // Shown, not logged: the vote is set directly so the capture never writes to the Assist log.
        assist.vote = 1
        await rec.snap(self, "thumbs", settle: 0.2)
        inspectorTab = .adjust
        await rec.snap(self, "ghosts", settle: 0.3)
        applyAssist(reduceMotion: true)
        await rec.snap(self, "applied", settle: 0.4)
        let start = settings.number("shadows") ?? 0
        for k in 0..<16 {
            let v = (start - 15 * Double(k) / 15).rounded()
            settings.setNumber("shadows", v)
            requestRender()
            await rec.snap(self, "nudge", values: ["shadows": v], settle: 0.05)
        }
    }

    /// Drag a box over the boat; it snaps to the object and the popover opens; "Make this the focus"
    /// answers from a saved reply (PE_DEMO_SELECT_ANSWER); the divider compares; then subject and sky masks.
    private func demoSelect(_ rec: DemoRecorder, env: [String: String]) async {
        guard let p = Self.proposal(env["PE_DEMO_SELECT_ANSWER"]) else { return }
        // PE_DEMO_SELECT_BOX="x0,y0,x1,y1" (fractions of the photo): the drag; the canoe by default.
        let box = (env["PE_DEMO_SELECT_BOX"] ?? "0.36,0.69,0.66,0.985").split(separator: ",").compactMap { Double($0) }
        guard box.count == 4 else { return }
        let a = CGPoint(x: box[0], y: box[1]), b = CGPoint(x: box[2], y: box[3])
        await rec.snap(self, "base", values: ["ax": a.x, "ay": a.y, "bx": b.x, "by": b.y])
        for k in 1...8 {
            let t = Double(k) / 8
            selectionDragChanged(start: a, current: CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t))
            await rec.snap(self, "drag", values: ["t": t], settle: 0.04)
        }
        selectionDragEnded(start: a, end: b, plain: false)
        await rec.snap(self, "box", settle: 0.1)
        // The first segmentation loads the on-device model, which can take a while.
        var waited = 0
        while (selection?.levels.isEmpty ?? true) && waited < 300 { try? await Task.sleep(for: .milliseconds(100)); waited += 1 }
        selectionLive.popoverOpen = true
        await rec.snap(self, "snapped", settle: 0.8)
        let prompt = "Make this the focus"
        selectionLive.popoverOpen = false
        inspectorTab = .assist
        markerLive.visible = false
        assist.prompt = prompt
        assist.phase = .thinking
        await rec.snap(self, "thinking")
        assist.proposal = p
        assist.turns = [AssistTurn(prompt: prompt, explanation: p.explanation, changes: p.changes, selection: selection?.label)]
        assist.draftRequests = 1
        assist.phase = .result
        updateAssistPreview()
        await rec.snap(self, "answer", settle: 0.5)
        compare = .split
        for k in 0..<24 {
            let x = 0.5 + 0.3 * sin(Double(k) / 23 * 2 * .pi)
            compareLive.splitX = x
            await rec.snap(self, "split", values: ["splitX": x], settle: 0.05)
        }
        compare = .off
        discardAssist()
        // A second example: narrow the selection to a part, then a detail, back to the part, and type a
        // request about it (PE_DEMO_PART_ANSWER, saved).
        if let q = Self.proposal(env["PE_DEMO_PART_ANSWER"]), let typed = env["PE_DEMO_PART_PROMPT"] {
            selectionLive.popoverOpen = true
            await rec.snap(self, "whole", settle: 0.3)
            if env["PE_DEMO_PEOPLE_PARTS"] != nil {
                // A portrait: the named parts (on-device face landmarks) read far more clearly than the
                // segmentation levels: the face, then the eyes, then the lips the typed request is about.
                for (part, label) in [(PeopleParts.Part.face, "part"), (.eyes, "detail"), (.lips, "partAgain")] {
                    selectPeoplePart(part)
                    try? await Task.sleep(for: .milliseconds(100))
                    var waited = 0
                    while busy != nil && waited < 100 { try? await Task.sleep(for: .milliseconds(100)); waited += 1 }
                    selectionLive.popoverOpen = true
                    await rec.snap(self, label, values: ["people": 1], settle: 0.5)
                }
            } else {
                for (level, label) in [(1, "part"), (2, "detail"), (1, "partAgain")] {
                    setSelectionLevel(level)
                    selectionLive.popoverOpen = true
                    await rec.snap(self, label, settle: 0.5)
                }
            }
            selectionLive.popoverOpen = false
            inspectorTab = .assist
            await rec.snap(self, "toPanel", settle: 0.3)
            await demoType(rec, typed, label: "type")
            assist.prompt = typed
            assist.phase = .thinking
            await rec.snap(self, "typed")
            assist.proposal = q
            assist.turns = [AssistTurn(prompt: typed, explanation: q.explanation, changes: q.changes, selection: selection?.label)]
            assist.draftRequests = 1
            assist.phase = .result
            updateAssistPreview()
            await rec.snap(self, "partAnswer", settle: 0.5)
            discardAssist()
        }
        clearSelection()
        inspectorTab = .adjust
        await rec.snap(self, "masksBase", settle: 0.3)
        addMask(.subject)
        try? await Task.sleep(for: .seconds(6))
        requestRender()
        await rec.snap(self, "subject", settle: 0.6)
        addMask(.sky)
        try? await Task.sleep(for: .seconds(4))
        requestRender()
        await rec.snap(self, "sky", settle: 0.6)
    }

    /// Auto (my style) on a photo, learnt from the library's other edits (the capture script seeds them).
    private func demoStyle(_ rec: DemoRecorder) async {
        inspectorTab = .assist
        await rec.snap(self, "idle", settle: 0.3)
        autoMyStyle()
        await rec.snap(self, "thinking")
        var waited = 0
        while assist.phase == .thinking && waited < 150 { try? await Task.sleep(for: .milliseconds(100)); waited += 1 }
        await rec.snap(self, "style", settle: 0.5)
        // Before and after side by side: the divider sweeps across the learnt look.
        compare = .split
        for k in 0..<24 {
            let x = 0.5 + 0.32 * sin(Double(k) / 23 * 2 * .pi)
            compareLive.splitX = x
            await rec.snap(self, "split", values: ["splitX": x], settle: 0.05)
        }
        compare = .off
        inspectorTab = .adjust
        await rec.snap(self, "ghosts", settle: 0.3)
        applyAssist(reduceMotion: true)
        await rec.snap(self, "applied", settle: 0.4)
    }
}
