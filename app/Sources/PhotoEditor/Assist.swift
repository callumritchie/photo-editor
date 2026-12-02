// Assist (M11 stage 3): "Describe an edit". The decided design ("On the sliders", DESIGN.md › Assist):
// the Ask field sits at the top of the inspector; Claude's suggestions show on the sliders themselves
// as amber ghost thumbs with a ✓ toggle; the photo previews the accepted suggestions; a bar at the
// bottom holds the count, cost, Discard and Apply. Apply is one history step. Nothing is applied
// without the photographer choosing it.

import AppKit
import CPeFFI
import SwiftUI

struct AssistChange: Decodable, Hashable {
    let key: String
    let label: String
    let section: String
    let from: Double
    let to: Double
}

struct AssistProposal: Decodable {
    let changes: [AssistChange]
    let explanation: String
    let model: String
    let costUsd: Double
    /// Refinements Claude suggests asking next (chips under the Ask field).
    let followUps: [String]?
    /// Places on the photo where the change shows most (numbered markers).
    let notes: [AssistNote]?
    /// With a selection: a mask on it, a mask on the rest, and a crop (fractions of the shown photo).
    let local: [LocalSuggestion]?
    let inverse: [LocalSuggestion]?
    let crop: SuggestedCrop?

    /// Anything to show at all.
    var isEmpty: Bool { changes.isEmpty && (local ?? []).isEmpty && (inverse ?? []).isEmpty && crop == nil }
}

struct LocalSuggestion: Decodable, Hashable { let key: String; let label: String; let to: Double }
struct SuggestedCrop: Decodable, Hashable { let left: Double; let top: Double; let right: Double; let bottom: Double }

/// A suggestion with no slider in view ("Also changes"), with its own tick.
struct ExtraSuggestion: Identifiable, Equatable {
    let id: String
    let text: String
}

/// Fractions of the shown (cropped) photo from its top-left.
struct NotePoint: Codable, Hashable { let x: Double; let y: Double }
struct AssistNote: Decodable, Hashable { let text: String; let point: NotePoint? }

extension AssistProposal {
    init(changes: [AssistChange], explanation: String, model: String, costUsd: Double, local: Bool) {
        self.changes = changes; self.explanation = explanation; self.model = model; self.costUsd = costUsd
        followUps = nil
        notes = nil
        self.local = nil; inverse = nil; crop = nil
    }
}

/// One request in this photo's thread and the proposal it ended with (sent back as history, so a
/// follow-up like "a bit less" knows what it refers to).
struct AssistTurn: Hashable {
    let prompt: String
    let explanation: String
    let changes: [AssistChange]
    /// What it was about, when it was asked about a selection ("Object", "Eyes").
    var selection: String? = nil

    var json: [String: Any] {
        ["prompt": prompt, "explanation": explanation, "changes": changes.map { ["key": $0.key, "to": $0.to] }]
    }
}

private struct AssistFailure: Decodable { let error: String; let kind: String? }

/// Something the edit coach noticed, tied to a panel section.
struct CoachObservation: Decodable, Hashable {
    let text: String
    let section: String
    /// "highlightClipping", "shadowClipping" or "none".
    let evidence: String
    /// Where on the photo it is; nil when it is about the whole photo.
    let point: NotePoint?
}

private struct CoachResult: Decodable {
    let observations: [CoachObservation]
    let proposal: AssistProposal
}

/// A coach line shown under a section header, with an eye button when there is evidence to show.
struct SectionNote: Identifiable, Hashable {
    let text: String
    let showsClipping: Bool
    /// Its marker's number on the photo, when it has one.
    var number: Int? = nil
    var id: String { text }
}

/// A numbered marker on the photo for a coach observation or a note in Claude's answer.
struct AssistMarker: Identifiable, Hashable {
    let number: Int
    let text: String
    let section: String?
    let point: CGPoint
    let clipping: Bool
    /// Changes with each answer, so markers enter again for a new one.
    let key: String
    var id: String { key }
}

/// Hover, open and shown state of the markers. Apart from `DevelopModel`, so hovering a marker does not
/// re-evaluate the whole inspector; the marker overlay and the section notes observe it.
@MainActor
final class MarkerState: ObservableObject {
    @Published var hovered: Int?
    @Published var open: Int?
    @Published var visible = true
    /// Markers that have made their entrance: showing them again (M) is instant, as keyboard actions are.
    var entered: Set<String> = []
}

private struct MarkerLiveKey: EnvironmentKey { static let defaultValue: MarkerState? = nil }
private struct InspectorHeightKey: EnvironmentKey { static let defaultValue: CGFloat = 800 }

extension EnvironmentValues {
    /// The inspector panel's height, so the Ask area can keep within its share of it.
    var inspectorHeight: CGFloat {
        get { self[InspectorHeightKey.self] }
        set { self[InspectorHeightKey.self] = newValue }
    }
}

private struct SectionNotesKey: EnvironmentKey { static let defaultValue: [SectionNote] = [] }
private struct ShowEvidenceKey: EnvironmentKey { static let defaultValue: () -> Void = {} }

extension EnvironmentValues {
    var sectionNotes: [SectionNote] {
        get { self[SectionNotesKey.self] }
        set { self[SectionNotesKey.self] = newValue }
    }
    /// Shows a coach note's evidence on the photo (the clipping overlay).
    var showEvidence: () -> Void {
        get { self[ShowEvidenceKey.self] }
        set { self[ShowEvidenceKey.self] = newValue }
    }
    /// Links section notes with their markers on the photo.
    var markerLive: MarkerState? {
        get { self[MarkerLiveKey.self] }
        set { self[MarkerLiveKey.self] = newValue }
    }
}

/// Where a describe-an-edit request is.
struct AssistState {
    enum Phase: Equatable { case idle, thinking, result, failed(String) }
    var phase: Phase = .idle
    var prompt = ""
    var proposal: AssistProposal?
    /// Edit coach observations (empty for describe-an-edit).
    var observations: [CoachObservation] = []
    var off: Set<String> = []
    /// Bumped per request, so a cancelled request's late answer is ignored.
    var generation = 0
    /// This photo's thread: kept after Apply (so you can keep refining), cleared by Discard or New.
    var turns: [AssistTurn] = []
    /// A follow-up is on its way; the current suggestions stay on screen meanwhile.
    var refining = false
    /// Subtler / Stronger and the Amount slider: scales every suggested change, 0...1.5. No request.
    var amount = 1.0
    /// The local log entry for the suggestions showing, for their outcome (AssistTrace.swift).
    var traceId: String?

    var accepted: [AssistChange] { proposal?.changes.filter { !off.contains($0.key) } ?? [] }
}

/// A suggestion for one slider, handed to `ParamSlider` through the environment.
struct SliderProposal {
    var to: Double
    var on: Bool
    var toggle: () -> Void
}

private struct SliderProposalsKey: EnvironmentKey { static let defaultValue: [String: SliderProposal] = [:] }

extension EnvironmentValues {
    var sliderProposals: [String: SliderProposal] {
        get { self[SliderProposalsKey.self] }
        set { self[SliderProposalsKey.self] = newValue }
    }
}

extension DevelopModel {
    private func requestJSON(_ prompt: String) -> String? {
        let req: [String: Any] = ["prompt": prompt, "settings": settings.jsonObject,
                                  "asShotTemperature": asShotTemperature, "asShotTint": asShotTint,
                                  "model": ClaudeModel.selected.rawValue,
                                  "history": assist.turns.map(\.json),
                                  "selection": selectionRequest ?? NSNull(),
                                  // The preview's shape, so "crop square" is square in pixels (evals F8).
                                  "previewAspect": image.map { $0.size.width / max($0.size.height, 1) } ?? NSNull()]
        guard let data = try? JSONSerialization.data(withJSONObject: req) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// The preview Claude sees: what's on screen, at most 1024 px, as JPEG.
    private func previewJPEG() -> Data? {
        guard let img = image, let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let scale = min(1, 1024 / Double(max(cg.width, cg.height)))
        let w = Int(Double(cg.width) * scale), h = Int(Double(cg.height) * scale)
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        // The selection, outlined in amber on the copy Claude sees (never on yours).
        if let b = selection?.viewBox {
            ctx.setStrokeColor(CGColor(srgbRed: 1, green: 0.54, blue: 0.17, alpha: 1))
            ctx.setLineWidth(2)
            ctx.stroke(CGRect(x: b.minX * Double(w), y: (1 - b.maxY) * Double(h), width: b.width * Double(w), height: b.height * Double(h)))
        }
        guard let small = ctx.makeImage() else { return nil }
        return NSBitmapImageRep(cgImage: small).representation(using: .jpeg, properties: [.compressionFactor: 0.85])
    }

    /// "What would improve this?": the edit coach. Its suggestions use the same proposal on the sliders.
    func coach() {
        discardAssist()
        assist.prompt = "What would improve this?"
        guard let key = ClaudeKey.current else {
            assist.phase = .failed("Add a Claude API key in Settings › AI to use the edit coach.")
            return
        }
        guard let req = requestJSON(assist.prompt) else { return }
        let jpeg = previewJPEG()
        assist.generation += 1
        let g = assist.generation
        assist.phase = .thinking
        let t0 = Date(), logged = (settings: settings.jsonObject, model: ClaudeModel.selected.rawValue)
        Task {
            let raw: String = await Task.detached(priority: .userInitiated) {
                let p: UnsafeMutablePointer<CChar>? = jpeg.map { d in
                    d.withUnsafeBytes { pe_assist_coach_json(key, req, $0.bindMemory(to: UInt8.self).baseAddress, d.count) }
                } ?? pe_assist_coach_json(key, req, nil, 0)
                guard let p else { return #"{"error":"no response","kind":"api"}"# }
                defer { pe_string_free(p) }
                return String(cString: p)
            }.value
            guard g == assist.generation else { return }
            let data = Data(raw.utf8)
            if let fail = try? JSONDecoder().decode(AssistFailure.self, from: data) {
                assist.phase = .failed(Self.message(kind: fail.kind, detail: fail.error))
            } else if let c = try? JSONDecoder().decode(CoachResult.self, from: data) {
                assist.traceId = AssistTraceLog.request(kind: "coach", imageId: item.id, fileName: item.name, prompt: assist.prompt,
                                                        settings: logged.settings, model: logged.model, answer: raw,
                                                        latency: Date().timeIntervalSince(t0))
                ClaudeSpend.record(dollars: c.proposal.costUsd)
                assist.proposal = c.proposal
                assist.observations = c.observations
                assist.turns.append(AssistTurn(prompt: assist.prompt, explanation: c.proposal.explanation, changes: c.proposal.changes))
                if c.observations.isEmpty && c.proposal.changes.isEmpty {
                    assist.phase = .failed("Nothing stands out. Exposure, white balance and clipping all look right for this photo.")
                } else {
                    assist.phase = .result
                }
                updateAssistPreview()
            } else {
                assist.phase = .failed("The coach's answer couldn't be read. Try again.")
            }
        }
    }

    /// Learn my style: an Auto from your own edits (on this Mac). Shown as an ordinary proposal.
    func autoMyStyle() {
        discardAssist()
        assist.prompt = "Auto (my style)"
        assist.generation += 1
        let g = assist.generation
        assist.phase = .thinking
        let core = core, id = item.id, t = asShotTemperature, n = asShotTint
        Task {
            struct C: Decodable { let key: String; let from: Double; let to: Double }
            struct P: Decodable { let changes: [C]; let basedOn: Int; let confidence: String; let edited: Int }
            let p: P? = await Task.detached(priority: .userInitiated) {
                try? core.analysis(["command": "predictStyle", "imageId": id, "asShotTemperature": t, "asShotTint": n])
            }.value
            guard g == assist.generation else { return }
            guard let p else { assist.phase = .failed("Your style couldn't be worked out for this photo."); return }
            if p.edited < 20 {
                assist.phase = .failed("Edit \(20 - p.edited) more photo\(20 - p.edited == 1 ? "" : "s") to train your style (it learns from at least 20).")
                return
            }
            let schema = DevelopSchema.shared
            let changes = p.changes.map { c -> AssistChange in
                let spec = c.key == "temperature" ? schema.temperature : c.key == "tint" ? schema.tint : schema.params.first { $0.key == c.key }
                return AssistChange(key: c.key, label: spec?.label ?? c.key, section: spec?.section ?? "", from: c.from, to: c.to)
            }
            if changes.isEmpty { assist.phase = .failed("This already looks like your style."); return }
            assist.proposal = AssistProposal(changes: changes,
                                             explanation: "Your style, based on \(p.basedOn) similar photos you edited (\(p.confidence) confidence).",
                                             model: "on device", costUsd: 0, local: true)
            assist.turns.append(AssistTurn(prompt: assist.prompt, explanation: assist.proposal?.explanation ?? "", changes: changes))
            let answer = (try? JSONSerialization.data(withJSONObject: ["changes": changes.map { ["key": $0.key, "from": $0.from, "to": $0.to] },
                                                                        "basedOn": p.basedOn, "confidence": p.confidence, "costUsd": 0]))
                .flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
            assist.traceId = AssistTraceLog.request(kind: "style", imageId: id, fileName: item.name, prompt: assist.prompt,
                                                    settings: settings.jsonObject, model: "on device", answer: answer, latency: 0)
            assist.phase = .result
            updateAssistPreview()
        }
    }

    /// Coach lines per panel section.
    var sectionNotes: [String: [SectionNote]] {
        guard assist.phase == .result else { return [:] }
        let numbers = Dictionary(assistMarkers.map { ($0.text, $0.number) }, uniquingKeysWith: { a, _ in a })
        return Dictionary(grouping: assist.observations, by: \.section).mapValues { obs in
            obs.map { SectionNote(text: $0.text, showsClipping: $0.evidence != "none", number: numbers[$0.text]) }
        }
    }

    /// Numbered markers: the coach's observations that are about one place, else the notes in the answer.
    var assistMarkers: [AssistMarker] {
        guard assist.phase == .result else { return [] }
        let g = assist.generation
        if !assist.observations.isEmpty {
            return assist.observations.compactMap { o -> (CoachObservation, NotePoint)? in o.point.map { (o, $0) } }
                .enumerated().map { i, e in
                    AssistMarker(number: i + 1, text: e.0.text, section: e.0.section, point: CGPoint(x: e.1.x, y: e.1.y),
                                 clipping: e.0.evidence != "none", key: "\(g)-\(i)")
                }
        }
        return (assist.proposal?.notes ?? []).compactMap { n -> (AssistNote, NotePoint)? in n.point.map { (n, $0) } }
            .prefix(3).enumerated().map { i, e in
                AssistMarker(number: i + 1, text: e.0.text, section: nil, point: CGPoint(x: e.1.x, y: e.1.y), clipping: false, key: "\(g)-\(i)")
            }
    }

    /// Ask Claude. With a thread on this photo it is a follow-up: the earlier turns go with it, and while
    /// it is on its way the current suggestions stay on screen.
    func ask(_ text: String) {
        let prompt = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty else { return }
        let followUp = !assist.turns.isEmpty
        if !followUp { discardAssist() }
        guard let key = ClaudeKey.current else {
            discardAssist()
            assist.phase = .failed("Add a Claude API key in Settings › AI to use Ask. Everything else in Fixtone works without one.")
            return
        }
        guard let req = requestJSON(prompt) else { return }
        let jpeg = previewJPEG()
        assist.generation += 1
        let g = assist.generation
        assist.prompt = prompt
        if followUp && assist.phase == .result { assist.refining = true } else { assist.phase = .thinking }
        let t0 = Date()
        let logged = (kind: followUp ? "followUp" : selection != nil ? "selection" : "describe", history: assist.turns.map(\.json),
                      selection: selectionRequest, settings: settings.jsonObject, model: ClaudeModel.selected.rawValue)
        Task {
            let raw: String = await Task.detached(priority: .userInitiated) {
                let p: UnsafeMutablePointer<CChar>? = jpeg.map { d in
                    d.withUnsafeBytes { pe_assist_describe_json(key, req, $0.bindMemory(to: UInt8.self).baseAddress, d.count) }
                } ?? pe_assist_describe_json(key, req, nil, 0)
                guard let p else { return #"{"error":"no response","kind":"api"}"# }
                defer { pe_string_free(p) }
                return String(cString: p)
            }.value
            guard g == assist.generation else { return }
            assist.refining = false
            let data = Data(raw.utf8)
            if let fail = try? JSONDecoder().decode(AssistFailure.self, from: data) {
                assist.phase = .failed(Self.message(kind: fail.kind, detail: fail.error))
            } else if let p = try? JSONDecoder().decode(AssistProposal.self, from: data) {
                // The answer it refines was followed up rather than applied or discarded.
                if followUp { AssistTraceLog.outcome(assist.traceId, "followedUp", off: assist.off, amount: assist.amount) }
                assist.traceId = AssistTraceLog.request(kind: logged.kind, imageId: item.id, fileName: item.name, prompt: prompt,
                                                        history: logged.history, selection: logged.selection, settings: logged.settings,
                                                        model: logged.model, answer: raw, latency: Date().timeIntervalSince(t0))
                ClaudeSpend.record(dollars: p.costUsd)
                // An empty answer to a follow-up ("keep the skin natural" when nothing more is needed) keeps the
                // suggestions showing: the reply goes in the thread (evals/FAILURES.md, F2).
                if followUp && p.isEmpty, assist.phase == .result, let current = assist.proposal, !current.isEmpty {
                    assist.turns.append(AssistTurn(prompt: prompt, explanation: p.explanation, changes: current.changes, selection: selection?.label))
                    return
                }
                // A follow-up answer is the whole proposal again (from the photo's settings), so it replaces
                // the last one; ticks you turned off stay off only for values that didn't change.
                let previous = Dictionary((assist.proposal?.changes ?? []).map { ($0.key, $0.to) }, uniquingKeysWith: { $1 })
                assist.off = assist.off.filter { k in p.changes.contains { $0.key == k && previous[k] == $0.to } }
                assist.amount = 1
                assist.proposal = p
                assist.observations = []
                assist.turns.append(AssistTurn(prompt: prompt, explanation: p.explanation, changes: p.changes, selection: selection?.label))
                assist.phase = p.isEmpty ? .failed(p.explanation.isEmpty ? "Nothing to change: this already matches." : p.explanation) : .result
                updateAssistPreview()
            } else {
                assist.phase = .failed("Claude's answer couldn't be read. Try again.")
            }
        }
    }

    private static func message(kind: String?, detail: String) -> String {
        switch kind {
        case "noKey": return "Add a Claude API key in Settings › AI to use Ask."
        case "badKey": return "Claude rejected the API key. Check it in Settings › AI."
        case "noCredit": return "Your Anthropic account is out of credit. Add credit in the Anthropic Console, then try again."
        case "offline": return "Can’t reach Claude. Check your connection, then try again."
        case "overloaded": return "Claude is busy right now. Try again in a moment."
        case "refusal": return "Claude couldn’t suggest an edit for this. Try describing the look you want, e.g. “brighter and cooler”."
        default: return "Something went wrong: \(detail)"
        }
    }

    /// A suggested value after Subtler / Stronger / Amount, kept inside the slider's range.
    func scaledTarget(_ c: AssistChange) -> Double {
        let v = c.from + (c.to - c.from) * assist.amount
        let schema = DevelopSchema.shared
        let spec = c.key == "temperature" ? schema.temperature : c.key == "tint" ? schema.tint : schema.params.first { $0.key == c.key }
        guard let spec else { return v }
        return min(max(v, spec.min), spec.max)
    }

    /// Subtler / Stronger (steps of 25%) and the Amount slider. Instant; no request.
    func setAssistAmount(_ a: Double) {
        let v = min(max(a, 0), 1.5)
        guard v != assist.amount else { return }
        assist.amount = v
        updateAssistPreview()
    }

    /// Start a new thread on this photo (keeps nothing).
    func newAssistThread() { discardAssist() }

    /// Settings with the accepted suggestions applied (temperature/tint make white balance custom).
    /// The masks it adds go on the end; a crop is shown as a ghost on the photo and only set on Apply.
    private func proposedSettings(rasterId: String? = nil, withCrop: Bool = false) -> DevelopSettings? {
        let accepted = assist.accepted
        let masks = selectionMasks(rasterId: rasterId)
        let crop = withCrop ? proposedCrop : nil
        guard !accepted.isEmpty || !masks.isEmpty || crop != nil, let req = requestJSON(assist.prompt),
              let cj = try? JSONSerialization.data(withJSONObject: accepted.map { ["key": $0.key, "to": scaledTarget($0)] }),
              let changes = String(data: cj, encoding: .utf8),
              let p = pe_assist_apply_json(req, changes) else { return nil }
        defer { pe_string_free(p) }
        guard var out = try? JSONDecoder().decode(DevelopSettings.self, from: Data(String(cString: p).utf8)) else { return nil }
        if !masks.isEmpty { out.masks = out.masks + masks }
        if let crop { out.crop = crop }
        return out
    }

    /// Suggestions with no slider in view, for "Also changes".
    var extraSuggestions: [ExtraSuggestion] {
        guard let p = assist.proposal, let sel = selection else { return [] }
        let a = assist.amount
        func list(_ l: [LocalSuggestion]) -> String {
            l.map { c in
                let v = c.to * a
                let n = c.key == "exposure" ? String(format: "%+.2f", v) : String(format: "%+.0f", v)
                return "\(c.label) \(n.replacingOccurrences(of: "-", with: "\u{2212}"))"
            }.joined(separator: ", ")
        }
        var out: [ExtraSuggestion] = []
        if let l = p.local, !l.isEmpty { out.append(.init(id: "mask", text: "New mask “\(sel.label)”: \(list(l))")) }
        if let l = p.inverse, !l.isEmpty { out.append(.init(id: "maskInverse", text: "New mask around it: \(list(l))")) }
        if let c = p.crop {
            out.append(.init(id: "crop", text: "Crop to \(Int(((c.right - c.left) * (c.bottom - c.top) * 100).rounded()))% of the frame, around the selection"))
        }
        return out
    }

    func updateAssistPreview() { assistPreview = assist.phase == .result ? proposedSettings() : nil }

    func toggleSuggestion(_ key: String) {
        if assist.off.contains(key) { assist.off.remove(key) } else { assist.off.insert(key) }
        updateAssistPreview()
    }

    func applyAssist(reduceMotion: Bool) {
        // The selection's mask image is saved now (it was only in memory while you decided).
        let rasterId = selectionMasks().isEmpty ? nil : savedSelectionRasterId()
        guard let new = proposedSettings(rasterId: rasterId, withCrop: true) else { return }
        clearSelection()
        let label = "Assist: \(assist.prompt)"
        AssistTraceLog.outcome(assist.traceId, "applied", off: assist.off, amount: assist.amount)
        assistPreview = nil
        // The thread stays, so "now a touch warmer" still knows what came before.
        assist = AssistState(generation: assist.generation + 1, turns: assist.turns)
        // Sliders move to their new values together (220 ms ease-out); the photo re-renders as they go.
        withAnimation(FX.M.gated(FX.M.easeOut, reduce: reduceMotion)) { settings = new }
        commit(label: label)
    }

    func discardAssist() {
        if assist.phase == .result { AssistTraceLog.outcome(assist.traceId, "discarded", off: assist.off, amount: assist.amount) }
        assistPreview = nil
        assist = AssistState(generation: assist.generation + 1)
    }

    var sliderProposals: [String: SliderProposal] {
        guard assist.phase == .result, let p = assist.proposal else { return [:] }
        var out: [String: SliderProposal] = [:]
        for c in p.changes {
            out[c.key] = SliderProposal(to: scaledTarget(c), on: !assist.off.contains(c.key)) { [weak self] in self?.toggleSuggestion(c.key) }
        }
        return out
    }

    /// Snapshot aid (dev only): PE_ASSIST_FIXTURE=<proposal.json> shows a saved answer for the prompt in
    /// PE_START_ASSIST, with no request made.
    func loadAssistFixtureIfRequested() {
        let env = ProcessInfo.processInfo.environment
        guard let path = env["PE_ASSIST_FIXTURE"], let data = FileManager.default.contents(atPath: path) else { return }
        // PE_MARKER_OPEN=n: open marker n's note (snapshots).
        if let n = Int(env["PE_MARKER_OPEN"] ?? "") {
            Task { try? await Task.sleep(for: .milliseconds(500)); markerLive.open = n }
        }
        if let c = try? JSONDecoder().decode(CoachResult.self, from: data) {
            assist.prompt = "What would improve this?"
            assist.proposal = c.proposal
            assist.observations = c.observations
            assist.phase = .result
            updateAssistPreview()
            return
        }
        guard let p = try? JSONDecoder().decode(AssistProposal.self, from: data) else { return }
        assist.prompt = env["PE_START_ASSIST"] ?? "warmer, lift the shadows"
        assist.proposal = p
        // With PE_TRACE_LOG set (tests only), saved answers are logged too, to exercise the log end to end.
        if env["PE_TRACE_LOG"] != nil, let raw = String(data: data, encoding: .utf8) {
            assist.traceId = AssistTraceLog.request(kind: "fixture", imageId: item.id, fileName: item.name, prompt: assist.prompt,
                                                    selection: selectionRequest, settings: settings.jsonObject, model: p.model,
                                                    answer: raw, latency: 0)
        }
        assist.turns = [AssistTurn(prompt: assist.prompt, explanation: p.explanation, changes: p.changes, selection: selection?.label)]
        // PE_ASSIST_TURNS=n: n earlier requests in the thread (worst-case snapshots).
        if let n = Int(env["PE_ASSIST_TURNS"] ?? ""), n > 1 {
            let earlier = (1..<n).map { i in
                AssistTurn(prompt: i % 2 == 0 ? "Less" : "Can you make the pig on the left look like it was lit by a low warm window light from outside the frame",
                           explanation: i % 2 == 0 ? "Eased everything back by about a quarter." : "Warmed the left side through Temperature and lifted its shadows; a real directional light needs a mask, so select the pig and ask again.",
                           changes: [])
            }
            assist.turns = earlier + assist.turns
        }
        assist.phase = .result
        updateAssistPreview()
        // PE_ASSIST_FIXTURE2=<proposal.json> + PE_ASSIST_FOLLOWUP="a bit less": a follow-up answered from a
        // second saved answer, two seconds later. PE_ASSIST_AMOUNT=0.5 sets Amount.
        if let a = Double(env["PE_ASSIST_AMOUNT"] ?? "") { setAssistAmount(a) }
        if let p2 = env["PE_ASSIST_FIXTURE2"].flatMap({ FileManager.default.contents(atPath: $0) }),
           let next = try? JSONDecoder().decode(AssistProposal.self, from: p2) {
            let prompt = env["PE_ASSIST_FOLLOWUP"] ?? "a bit less"
            Task {
                try? await Task.sleep(for: .seconds(1))
                assist.prompt = prompt
                assist.refining = true
                try? await Task.sleep(for: .seconds(1))
                assist.refining = false
                assist.proposal = next
                assist.turns.append(AssistTurn(prompt: prompt, explanation: next.explanation, changes: next.changes))
                if let a = Double(env["PE_ASSIST_AMOUNT"] ?? "") { assist.amount = 1; setAssistAmount(a) }
                updateAssistPreview()
            }
        }
        // PE_ASSIST_APPLY=1: press Apply a moment later (smoke tests of the commit).
        if env["PE_ASSIST_APPLY"] != nil {
            Task { try? await Task.sleep(for: .seconds(2)); applyAssist(reduceMotion: false) }
        }
    }

    /// Starting points under the Ask field, from what this photo already tells us (no request, no cost).
    var promptChips: [String] {
        var out = analysisChips
        if (item.analysis?.faces ?? 0) > 0 { out.append("Warm up the skin tones") }
        if settings.string("treatment") == "monochrome" { out.append("More contrast, deeper blacks") }
        if out.count < 2 { out.append("Warmer, lift the shadows") }
        return Array(out.prefix(2))
    }

    /// What the display analysis suggests asking (clipped highlights, a dark exposure). Computed once per
    /// analysis (set with it), not on every slider tick.
    static func analysisPromptChips(_ a: DisplayAnalysis?) -> [String] {
        guard let a, a.width > 0, a.height > 0 else { return [] }
        var clipped = 0, n = 0, luma = 0.0
        let px = a.width * a.height, stride = max(1, px / 4000)
        var i = 0
        while i < px {
            let o = i * 4
            let r = Int(a.srgb[o]), g = Int(a.srgb[o + 1]), b = Int(a.srgb[o + 2])
            if max(r, g, b) >= 254 { clipped += 1 }
            luma += 0.2126 * Double(r) + 0.7152 * Double(g) + 0.0722 * Double(b)
            n += 1
            i += stride
        }
        var out: [String] = []
        if n > 0 && Double(clipped) / Double(n) > 0.01 { out.append("Recover the highlights") }
        if n > 0 && luma / Double(n) < 80 { out.append("Brighten, keep the mood") }
        return out
    }

    /// Panel sections holding suggestions (opened when suggestions arrive).
    var suggestionSections: Set<String> {
        Set(assist.proposal?.changes.map(\.section) ?? []).union(assist.observations.map(\.section))
    }
}

// MARK: - Views

/// The Ask field at the top of the inspector. ⌘K focuses it; there is no panel to open or close.
/// Above it, this photo's thread; under it, starting chips (idle) or refinements (while suggestions show).
/// ↩ sends what you typed; with nothing typed while suggestions show, ↩ applies them.
struct AskField: View {
    @ObservedObject var model: DevelopModel
    @FocusState.Binding var focused: Bool
    @State private var text = ""
    @Environment(\.inspectorHeight) private var inspectorHeight

    private var thinking: Bool { model.assist.phase == .thinking || model.assist.refining }
    private var result: Bool { model.assist.phase == .result }
    private var active: Bool { thinking || result }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !model.assist.turns.isEmpty && !DevFlags.perfOff.contains("thread") {
                AssistThreadView(turns: model.assist.turns) { [weak model] in model?.newAssistThread() }.equatable()
            }
            HStack(spacing: 8) {
                Image(systemName: "sparkle").font(.system(size: 12)).foregroundStyle(FX.C.textSecondary)
                TextField(placeholder, text: $text)
                    .textFieldStyle(.plain)
                    .font(FX.T.body)
                    .focused($focused)
                    .onSubmit(submit)
                    .onExitCommand { model.discardAssist(); focused = false }
                    .accessibilityLabel(model.assist.turns.isEmpty ? "Describe an edit for Claude" : "Ask Claude a follow-up")
                Text("⌘K").font(FX.T.micro).foregroundStyle(FX.C.textTertiary)
            }
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(Capsule().fill(FX.C.glassControl))
            .overlay(Capsule().strokeBorder(active ? FX.C.accent.opacity(0.6) : .clear))
            if thinking {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.mini)
                    Text(model.assist.refining ? "Refining…" : "Reading the photo…").font(FX.T.caption).foregroundStyle(FX.C.textSecondary)
                    Spacer()
                    Button("Cancel") { cancel() }.buttonStyle(FXButtonStyle(kind: .ghost, small: true))
                }
                .padding(.horizontal, 4)
            } else if case .failed(let message) = model.assist.phase {
                HStack(alignment: .top, spacing: 6) {
                    Text(message).font(FX.T.caption).foregroundStyle(FX.C.textSecondary).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button { model.discardAssist() } label: { Image(systemName: "xmark") }
                        .buttonStyle(.plain).foregroundStyle(FX.C.textTertiary).accessibilityLabel("Dismiss")
                }
                .padding(.horizontal, 4)
            } else if model.assist.phase == .idle && !DevFlags.perfOff.contains("chips") {
                AssistStartChips(chips: model.promptChips, coach: { [weak model] in model?.coach() },
                                 style: { [weak model] in model?.autoMyStyle() }, send: { [weak model] in model?.ask($0) })
                    .equatable()
            } else if result && !DevFlags.perfOff.contains("refine") {
                AssistRefinements(amount: model.assist.amount, followUps: model.assist.proposal?.followUps ?? [],
                                  setAmount: { [weak model] in model?.setAssistAmount($0) },
                                  send: { [weak model] in model?.ask($0) })
                    .equatable()
            }
        }
        // At most about a third of the inspector: the thread gives way first, so Apply and the sliders
        // always stay on the panel however long the conversation gets.
        // Sized to its content (fixedSize), up to that share: a cap, not a box to fill.
        .frame(maxHeight: max(180, inspectorHeight * 0.4), alignment: .top)
        .fixedSize(horizontal: false, vertical: true)
        .onChange(of: model.assist.phase, initial: true) { _, phase in
            // What you asked moves into the thread once it is answered; the field is free for a follow-up.
            if phase != .thinking { text = "" }
        }
    }

    private var placeholder: String {
        if result { return "Refine: \u{201C}a bit less\u{201D}, \u{201C}keep the sky\u{201D}…" }
        return model.assist.turns.isEmpty ? "Describe an edit…" : "Ask a follow-up…"
    }

    private func submit() {
        let t = text.trimmingCharacters(in: .whitespaces)
        if t.isEmpty { if result { model.applyAssist(reduceMotion: false) }; return }
        send(t)
    }

    private func send(_ t: String) {
        text = t
        model.ask(t)
    }

    private func cancel() {
        if model.assist.refining {
            model.assist.refining = false
            model.assist.generation += 1
        } else {
            model.discardAssist()
        }
    }
}

// The pieces below take values, not the model, and are Equatable: a slider tick changes `settings` on the
// model, and without this every one of them re-evaluated on every tick (measured: about 4.5 ms per tick
// with suggestions showing, against main).

/// This photo's thread: the last two turns, older ones folded away; it scrolls past 180 pt.
struct AssistThreadView: View, Equatable {
    let turns: [AssistTurn]
    let onNew: () -> Void
    @State private var expanded = false
    /// Its natural height, so it takes only what it needs up to 180 pt and then scrolls.
    @State private var threadHeight: CGFloat = 0

    static func == (a: Self, b: Self) -> Bool { a.turns == b.turns }

    var body: some View {
        let hidden = expanded ? 0 : max(0, turns.count - 2)
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("This photo · \(turns.count) request\(turns.count == 1 ? "" : "s")").font(FX.T.caption).foregroundStyle(FX.C.textTertiary)
                Spacer()
                Button("New") { onNew(); expanded = false }
                    .buttonStyle(FXButtonStyle(kind: .ghost, small: true))
                    .help("Start again: the next request won't refer to these")
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if hidden > 0 {
                        Button("Show \(hidden) earlier") { expanded = true }.buttonStyle(FXButtonStyle(kind: .ghost, small: true))
                    }
                    ForEach(Array(turns.enumerated().dropFirst(hidden)), id: \.offset) { i, t in
                        VStack(alignment: .trailing, spacing: 4) {
                            if let sel = t.selection {
                                Text(sel).font(FX.T.caption.weight(.medium)).foregroundStyle(FX.C.suggestion)
                                    .padding(.horizontal, 7).frame(height: 18)
                                    .background(Capsule().fill(FX.C.accentSubtle))
                                    .accessibilityLabel("About the selection: \(sel)")
                            }
                            Text(t.prompt)
                                .font(FX.T.caption).foregroundStyle(FX.C.textPrimary)
                                .padding(.horizontal, 10).padding(.vertical, 6)
                                .background(UnevenRoundedRectangle(topLeadingRadius: 12, bottomLeadingRadius: 12, bottomTrailingRadius: 4, topTrailingRadius: 12).fill(FX.C.glassControl))
                                .fixedSize(horizontal: false, vertical: true)
                            if !t.explanation.isEmpty {
                                Text(t.explanation)
                                    .font(FX.T.caption).foregroundStyle(FX.C.textSecondary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .opacity(i == turns.count - 1 ? 1 : 0.7)
                    }
                }
                .background(GeometryReader { g in Color.clear.preference(key: ThreadHeightKey.self, value: g.size.height) })
            }
            // Never taller than 180 pt; shrinks first (to 44 pt) when the inspector is short.
            .frame(minHeight: min(max(threadHeight, 1), 44), maxHeight: min(max(threadHeight, 1), 180))
            .defaultScrollAnchor(.bottom)
            .onPreferenceChange(ThreadHeightKey.self) { threadHeight = $0 }
        }
        .padding(.horizontal, 4)
    }
}

/// Subtler / Stronger and Amount (local, instant) on one row; Claude's follow-ups (a request each) under.
struct AssistRefinements: View, Equatable {
    let amount: Double
    let followUps: [String]
    let setAmount: (Double) -> Void
    let send: (String) -> Void

    static func == (a: Self, b: Self) -> Bool { a.amount == b.amount && a.followUps == b.followUps }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                PromptChip("Subtler", local: true) { setAmount(amount - 0.25) }
                    .help("Scale the suggestions down. No request.")
                PromptChip("Stronger", local: true) { setAmount(amount + 0.25) }
                    .help("Scale the suggestions up. No request.")
                Slider(value: Binding(get: { amount }, set: { setAmount(($0 * 20).rounded() / 20) }), in: 0...1.5)
                    .controlSize(.mini)
                    .help("Amount of the suggestions (0–150%)")
                    .accessibilityLabel("Amount of the suggestions")
                    .accessibilityValue("\(Int((amount * 100).rounded())) percent")
                Text("\(Int((amount * 100).rounded()))%")
                    .font(FX.T.value)
                    .foregroundStyle(amount == 1 ? FX.C.textTertiary : FX.C.textPrimary)
                    .frame(width: 38, alignment: .trailing)
            }
            if !followUps.isEmpty {
                ChipFlow {
                    ForEach(followUps, id: \.self) { c in PromptChip(c) { send(c) } }
                }
            }
        }
    }
}

/// Starting chips while nothing is asked: the coach, your style, and two from the photo.
struct AssistStartChips: View, Equatable {
    let chips: [String]
    let coach: () -> Void
    let style: () -> Void
    let send: (String) -> Void

    static func == (a: Self, b: Self) -> Bool { a.chips == b.chips }

    var body: some View {
        ChipFlow {
            PromptChip("What would improve this?", action: coach)
                .help("Ask the edit coach (Claude) for up to three observations and suggested changes")
            PromptChip("Auto (my style)", action: style)
                .help("Suggest settings learnt from photos you've edited (on this Mac)")
            ForEach(chips, id: \.self) { c in PromptChip(c) { send(c) } }
        }
    }
}

private struct ThreadHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// A prompt suggestion. Local ones (Subtler, Stronger) are outlined: they change nothing on Claude's side.
struct PromptChip: View {
    let title: String
    var local = false
    let action: () -> Void
    init(_ title: String, local: Bool = false, action: @escaping () -> Void) {
        self.title = title; self.local = local; self.action = action
    }

    var body: some View {
        Button(action: action) {
            Text(title).lineLimit(1).truncationMode(.tail)
        }
        .buttonStyle(PromptChipStyle(local: local))
        .help(title)
    }
}

private struct PromptChipStyle: ButtonStyle {
    let local: Bool
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(FX.T.label)
            .foregroundStyle(FX.C.textPrimary)
            .padding(.horizontal, 10).frame(minHeight: 24)
            .background(Capsule().fill(local ? (hovering ? FX.C.glassControl : .clear) : (hovering ? FX.C.surface4 : FX.C.glassControl)))
            .overlay(Capsule().strokeBorder(local ? FX.C.borderDefault : .clear))
            .contentShape(Capsule())
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .animation(FX.M.press, value: configuration.isPressed)
            .onHover { hovering = $0 }
    }
}

/// Chips that wrap onto as many lines as they need.
struct ChipFlow: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 280
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(ProposedViewSize(width: width, height: nil))
            if x > 0 && x + s.width > width { x = 0; y += row + spacing; row = 0 }
            x += min(s.width, width) + spacing
            row = max(row, s.height)
        }
        return CGSize(width: width, height: y + row)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, row: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
            if x > bounds.minX && x + s.width > bounds.maxX { x = bounds.minX; y += row + spacing; row = 0 }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(width: min(s.width, bounds.width), height: s.height))
            x += min(s.width, bounds.width) + spacing
            row = max(row, s.height)
        }
    }
}

/// Suggestions with no slider in view (a mask on the selection, a mask around it, a crop), each with its
/// own tick. At the top of the scrolling sections, so a long list never pushes Apply off the panel.
struct AlsoChangesList: View, Equatable {
    let extras: [ExtraSuggestion]
    let off: Set<String>
    let toggle: (String) -> Void

    static func == (a: Self, b: Self) -> Bool { a.extras == b.extras && a.off == b.off }

    var body: some View {
        if !extras.isEmpty && !DevFlags.perfOff.contains("also") {
            VStack(alignment: .leading, spacing: 6) {
                Text("Also changes").font(FX.T.section).foregroundStyle(FX.C.textPrimary)
                ForEach(extras) { x in
                    let isOn = !off.contains(x.id)
                    HStack(alignment: .top, spacing: 8) {
                        // Two lines at most (a mask can list fifteen changes); the full list on hover.
                        Text(x.text).font(FX.T.caption).foregroundStyle(isOn ? FX.C.textPrimary : FX.C.textTertiary)
                            .lineLimit(2).truncationMode(.tail)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .help(x.text)
                        Toggle(isOn: Binding(get: { isOn }, set: { _ in toggle(x.id) })) { EmptyView() }
                            .toggleStyle(.checkbox).labelsHidden()
                            .accessibilityLabel("Use: \(x.text)")
                    }
                }
            }
            .padding(.horizontal, FX.S.s3 + 2).padding(.vertical, FX.S.s3)
            .background(RoundedRectangle(cornerRadius: FX.R.sm).fill(FX.C.accentSubtle.opacity(0.5)))
            .padding(.horizontal, FX.S.s2).padding(.top, FX.S.s2)
        }
    }
}

/// The sticky bar at the bottom of the inspector while suggestions are showing.
struct AssistBar: View {
    @ObservedObject var model: DevelopModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let extras = model.extraSuggestions
        let total = (model.assist.proposal?.changes.count ?? 0) + extras.count
        let on = model.assist.accepted.count + extras.filter { !model.assist.off.contains($0.id) }.count
        VStack(spacing: 8) {

            HStack {
                Text("\(on) of \(total) suggestion\(total == 1 ? "" : "s")").font(FX.T.caption).foregroundStyle(FX.C.textSecondary)
                Spacer()
                if let p = model.assist.proposal {
                    Text(p.model == "on device" ? "On this Mac" : "\(ClaudeSpend.format(p.costUsd)) · \(ClaudeModel(rawValue: p.model)?.name ?? p.model)")
                        .font(FX.T.value).foregroundStyle(FX.C.textTertiary)
                        .padding(.horizontal, 6).frame(height: 18)
                        .background(Capsule().fill(FX.C.glassControl))
                        .help("What this request cost")
                }
            }
            HStack(spacing: 8) {
                Button("Discard") { model.discardAssist(); model.clearSelection() }
                    .buttonStyle(FXButtonStyle(kind: .neutral, small: true)).frame(maxWidth: .infinity)
                    .keyboardShortcut(.cancelAction)
                Button("Apply \(on)") { model.applyAssist(reduceMotion: reduceMotion) }
                    .buttonStyle(FXButtonStyle(kind: .primary, small: true)).frame(maxWidth: .infinity)
                    .disabled(on == 0)
            }
        }
        .padding(FX.S.s3)
        .background(FX.C.barSunken)
        .overlay(alignment: .top) { Rectangle().fill(FX.C.borderSubtle).frame(height: 1) }
    }
}
