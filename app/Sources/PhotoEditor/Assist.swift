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
}

extension AssistProposal {
    init(changes: [AssistChange], explanation: String, model: String, costUsd: Double, local: Bool) {
        self.changes = changes; self.explanation = explanation; self.model = model; self.costUsd = costUsd
    }
}

private struct AssistFailure: Decodable { let error: String; let kind: String? }

/// Something the edit coach noticed, tied to a panel section.
struct CoachObservation: Decodable, Hashable {
    let text: String
    let section: String
    /// "highlightClipping", "shadowClipping" or "none".
    let evidence: String
}

private struct CoachResult: Decodable {
    let observations: [CoachObservation]
    let proposal: AssistProposal
}

/// A coach line shown under a section header, with an eye button when there is evidence to show.
struct SectionNote: Identifiable, Hashable {
    let text: String
    let showsClipping: Bool
    var id: String { text }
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
                                  "model": ClaudeModel.selected.rawValue]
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
                ClaudeSpend.record(dollars: c.proposal.costUsd)
                assist.proposal = c.proposal
                assist.observations = c.observations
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
            assist.phase = .result
            updateAssistPreview()
        }
    }

    /// Coach lines per panel section.
    var sectionNotes: [String: [SectionNote]] {
        guard assist.phase == .result else { return [:] }
        return Dictionary(grouping: assist.observations, by: \.section).mapValues { obs in
            obs.map { SectionNote(text: $0.text, showsClipping: $0.evidence != "none") }
        }
    }

    func ask(_ text: String) {
        let prompt = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty else { return }
        discardAssist()
        assist.prompt = prompt
        guard let key = ClaudeKey.current else {
            assist.phase = .failed("Add a Claude API key in Settings › AI to use Ask. Everything else in Fixtone works without one.")
            return
        }
        guard let req = requestJSON(prompt) else { return }
        let jpeg = previewJPEG()
        assist.generation += 1
        let g = assist.generation
        assist.phase = .thinking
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
            let data = Data(raw.utf8)
            if let fail = try? JSONDecoder().decode(AssistFailure.self, from: data) {
                assist.phase = .failed(Self.message(kind: fail.kind, detail: fail.error))
            } else if let p = try? JSONDecoder().decode(AssistProposal.self, from: data) {
                ClaudeSpend.record(dollars: p.costUsd)
                assist.proposal = p
                assist.phase = p.changes.isEmpty ? .failed(p.explanation.isEmpty ? "Nothing to change: this already matches." : p.explanation) : .result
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

    /// Settings with the accepted suggestions applied (temperature/tint make white balance custom).
    private func proposedSettings() -> DevelopSettings? {
        let accepted = assist.accepted
        guard !accepted.isEmpty, let req = requestJSON(assist.prompt),
              let cj = try? JSONSerialization.data(withJSONObject: accepted.map { ["key": $0.key, "to": $0.to] }),
              let changes = String(data: cj, encoding: .utf8),
              let p = pe_assist_apply_json(req, changes) else { return nil }
        defer { pe_string_free(p) }
        return try? JSONDecoder().decode(DevelopSettings.self, from: Data(String(cString: p).utf8))
    }

    private func updateAssistPreview() { assistPreview = assist.phase == .result ? proposedSettings() : nil }

    func toggleSuggestion(_ key: String) {
        if assist.off.contains(key) { assist.off.remove(key) } else { assist.off.insert(key) }
        updateAssistPreview()
    }

    func applyAssist(reduceMotion: Bool) {
        guard let new = proposedSettings() else { return }
        let label = "Assist: \(assist.prompt)"
        assistPreview = nil
        assist = AssistState(generation: assist.generation + 1)
        // Sliders move to their new values together (220 ms ease-out); the photo re-renders as they go.
        withAnimation(FX.M.gated(FX.M.easeOut, reduce: reduceMotion)) { settings = new }
        commit(label: label)
    }

    func discardAssist() {
        assistPreview = nil
        assist = AssistState(generation: assist.generation + 1)
    }

    var sliderProposals: [String: SliderProposal] {
        guard assist.phase == .result, let p = assist.proposal else { return [:] }
        var out: [String: SliderProposal] = [:]
        for c in p.changes {
            out[c.key] = SliderProposal(to: c.to, on: !assist.off.contains(c.key)) { [weak self] in self?.toggleSuggestion(c.key) }
        }
        return out
    }

    /// Snapshot aid (dev only): PE_ASSIST_FIXTURE=<proposal.json> shows a saved answer for the prompt in
    /// PE_START_ASSIST, with no request made.
    func loadAssistFixtureIfRequested() {
        let env = ProcessInfo.processInfo.environment
        guard let path = env["PE_ASSIST_FIXTURE"], let data = FileManager.default.contents(atPath: path) else { return }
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
        assist.phase = .result
        updateAssistPreview()
        // PE_ASSIST_APPLY=1: press Apply a moment later (smoke tests of the commit).
        if env["PE_ASSIST_APPLY"] != nil {
            Task { try? await Task.sleep(for: .seconds(2)); applyAssist(reduceMotion: false) }
        }
    }

    /// Panel sections holding suggestions (opened when suggestions arrive).
    var suggestionSections: Set<String> {
        Set(assist.proposal?.changes.map(\.section) ?? []).union(assist.observations.map(\.section))
    }
}

// MARK: - Views

/// The Ask field at the top of the inspector. ⌘K focuses it; there is no panel to open or close.
struct AskField: View {
    @ObservedObject var model: DevelopModel
    @FocusState.Binding var focused: Bool
    @State private var text = ""

    private var thinking: Bool { model.assist.phase == .thinking }
    private var active: Bool { thinking || model.assist.phase == .result }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "sparkle").font(.system(size: 12)).foregroundStyle(FX.C.textSecondary)
                TextField("Describe an edit…", text: $text)
                    .textFieldStyle(.plain)
                    .font(FX.T.body)
                    .focused($focused)
                    .onSubmit { if model.assist.phase == .result { model.applyAssist(reduceMotion: false) } else { model.ask(text) } }
                    .onExitCommand { model.discardAssist(); focused = false }
                    .accessibilityLabel("Describe an edit for Claude")
                Text("⌘K").font(FX.T.micro).foregroundStyle(FX.C.textTertiary)
            }
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(Capsule().fill(FX.C.glassControl))
            .overlay(Capsule().strokeBorder(active ? FX.C.accent.opacity(0.6) : .clear))
            if thinking {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.mini)
                    Text("Reading the photo…").font(FX.T.caption).foregroundStyle(FX.C.textSecondary)
                    Spacer()
                    Button("Cancel") { model.discardAssist() }.buttonStyle(FXButtonStyle(kind: .ghost, small: true))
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
            } else if model.assist.phase == .idle {
                HStack(spacing: 4) {
                    Button("What would improve this?") { model.coach() }
                        .help("Ask the edit coach (Claude) for up to three observations and suggested changes")
                    Button("Auto (my style)") { model.autoMyStyle() }
                        .help("Suggest settings learnt from photos you've edited (on this Mac)")
                }
                .buttonStyle(FXButtonStyle(kind: .ghost, small: true))
            } else if model.assist.phase == .result, model.assist.observations.isEmpty, let p = model.assist.proposal {
                Text(p.explanation).font(FX.T.caption).foregroundStyle(FX.C.textSecondary)
                    .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4)
            }
        }
        .onChange(of: model.assist.phase, initial: true) { _, phase in
            // Show what was asked while its answer is on screen; clear when it's applied or discarded.
            if phase == .idle { text = "" } else if text.isEmpty, model.assist.prompt != "What would improve this?",
                                                    model.assist.prompt != "Auto (my style)" { text = model.assist.prompt }
        }
    }
}

/// The sticky bar at the bottom of the inspector while suggestions are showing.
struct AssistBar: View {
    @ObservedObject var model: DevelopModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let total = model.assist.proposal?.changes.count ?? 0
        let on = model.assist.accepted.count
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
                Button("Discard") { model.discardAssist() }
                    .buttonStyle(FXButtonStyle(kind: .neutral, small: true)).frame(maxWidth: .infinity)
                    .keyboardShortcut(.cancelAction)
                Button("Apply \(on)") { model.applyAssist(reduceMotion: reduceMotion) }
                    .buttonStyle(FXButtonStyle(kind: .primary, small: true)).frame(maxWidth: .infinity)
                    .disabled(on == 0)
            }
        }
        .padding(FX.S.s3)
        .background(Color.black.opacity(0.18))
        .overlay(alignment: .top) { Rectangle().fill(FX.C.borderSubtle).frame(height: 1) }
    }
}
