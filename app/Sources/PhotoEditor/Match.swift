// Match across a set (M11 stage 2): make the selected photos match one reference in exposure and
// white balance, measured over faces when there are some, else over the whole photo. Proposals are
// listed per photo with toggles; Apply changes only Exposure and White Balance, one history step each.

import SwiftUI

struct MatchProposal: Decodable, Identifiable, Hashable {
    let imageId: Int64
    let matched: String
    let exposureFrom: Double
    let exposure: Double
    let temperatureFrom: Double
    let temperature: Double
    let tintFrom: Double
    let tint: Double
    let residual: Double
    var id: Int64 { imageId }

    /// "+0.51 EV · 5136 → 4738 K · tint −13 → −16" (only what changes noticeably).
    var summary: String {
        var parts: [String] = []
        let de = exposure - exposureFrom
        if abs(de) >= 0.05 { parts.append("\(signed(de, digits: 2)) EV") }
        if abs(temperature - temperatureFrom) >= 25 {
            parts.append("\(Int(temperatureFrom.rounded())) → \(Int(temperature.rounded())) K")
        }
        if abs(tint - tintFrom) >= 1 { parts.append("tint \(signed(tintFrom, digits: 0)) → \(signed(tint, digits: 0))") }
        return parts.isEmpty ? "Already matches" : parts.joined(separator: " · ")
    }

    /// Too different to match well: the photos are probably of different scenes or lighting. Matching
    /// is for photos of one scene, so big or clamped corrections are flagged and start unticked.
    var poor: Bool {
        residual > 0.15 || abs(exposure - exposureFrom) > 2 || abs(tint - tintFrom) > 40
            || abs(temperature - temperatureFrom) > 3000 || temperature >= 24_900 || temperature <= 1700
            || abs(exposure) >= 4.95 || abs(tint) >= 149
    }
}

private func signed(_ v: Double, digits: Int) -> String {
    let s = String(format: "%.\(digits)f", abs(v))
    if Double(s) == 0 { return s }
    return (v > 0 ? "+" : "\u{2212}") + s
}

struct MatchSheet: View {
    @EnvironmentObject var state: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var reference: Int64 = 0
    @State private var faces = true
    @State private var proposals: [MatchProposal] = []
    @State private var off: Set<Int64> = []
    @State private var working = false
    @State private var error: String?

    private var selected: [ImageItem] { state.images.filter { state.selection.contains($0.id) } }
    private var referenceItem: ImageItem? { selected.first { $0.id == reference } }
    private var accepted: [MatchProposal] { proposals.filter { !off.contains($0.id) } }

    var body: some View {
        VStack(alignment: .leading, spacing: FX.S.s4) {
            Text("Match Exposure and Colour").font(FX.T.title)
            Text("Changes only Exposure and White Balance on the other \(max(0, selected.count - 1)) photos, so they look like the reference. Each photo gets one history step you can undo.")
                .font(FX.T.body).foregroundStyle(FX.C.textSecondary).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: FX.S.s4) {
                Picker("Reference", selection: $reference) {
                    ForEach(selected) { Text($0.displayName).tag($0.id) }
                }
                .frame(maxWidth: 320)
                Toggle("Match faces", isOn: $faces)
                    .help("Measure over faces when both photos have them; otherwise the whole photo")
            }
            Group {
                if working {
                    HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Measuring \(selected.count) photos…").font(FX.T.caption).foregroundStyle(FX.C.textSecondary) }
                        .frame(maxWidth: .infinity, minHeight: 120)
                } else if let error {
                    Text(error).font(FX.T.body).foregroundStyle(FX.C.textSecondary).frame(maxWidth: .infinity, minHeight: 120)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 2) { ForEach(proposals) { row($0) } }
                    }
                    .frame(minHeight: 120, maxHeight: 320)
                }
            }
            HStack {
                if !proposals.isEmpty { Text("\(accepted.count) of \(proposals.count) photos").font(FX.T.caption).foregroundStyle(FX.C.textTertiary) }
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(FXButtonStyle(kind: .neutral)).keyboardShortcut(.cancelAction)
                Button("Apply to \(accepted.count) Photo\(accepted.count == 1 ? "" : "s")") {
                    state.applyMatch(accepted, referenceName: referenceItem?.displayName ?? "reference")
                    dismiss()
                }
                .buttonStyle(FXButtonStyle(kind: .primary)).keyboardShortcut(.defaultAction)
                .disabled(accepted.isEmpty || working)
            }
        }
        .padding(FX.S.s6)
        .frame(width: 600)
        .onAppear {
            reference = (state.focused.flatMap { f in selected.first { $0.id == f }?.id }) ?? selected.first?.id ?? 0
            faces = referenceItem?.analysis.map { $0.faces > 0 } ?? false
            run()
        }
        .onChange(of: reference) { run() }
        .onChange(of: faces) { run() }
    }

    private func row(_ p: MatchProposal) -> some View {
        let on = !off.contains(p.id)
        let item = state.images.first { $0.id == p.imageId }
        return HStack(spacing: 10) {
            Toggle("", isOn: Binding(get: { on }, set: { if $0 { off.remove(p.id) } else { off.insert(p.id) } }))
                .toggleStyle(.checkbox).labelsHidden()
                .accessibilityLabel("Match \(item?.displayName ?? "photo")")
            MatchThumb(id: p.imageId)
            VStack(alignment: .leading, spacing: 2) {
                Text(middleTruncated(item?.displayName ?? "", max: 36)).font(FX.T.label).lineLimit(1)
                Text(p.summary).font(FX.T.value).foregroundStyle(on ? FX.C.textPrimary : FX.C.textTertiary)
            }
            Spacer(minLength: 4)
            if p.poor {
                Label("Too different", systemImage: "exclamationmark.triangle")
                    .font(FX.T.caption).foregroundStyle(FX.C.warning)
                    .help("This photo looks like a different scene or light, so matching would change it a lot. It's left unticked.")
            }
            Text(p.matched == "faces" ? "Faces" : "Photo").font(FX.T.caption).foregroundStyle(FX.C.textTertiary)
        }
        .padding(.vertical, 4).padding(.horizontal, 6)
        .background(RoundedRectangle(cornerRadius: FX.R.sm).fill(on ? FX.C.accentSubtle.opacity(0.5) : .clear))
    }

    /// Measure in the background; a newer request supersedes an older one.
    private func run() {
        guard let core = state.core, reference != 0 else { return }
        let ref = reference, useFaces = faces
        let targets = selected.map(\.id).filter { $0 != ref }
        working = true
        error = nil
        Task {
            let result: Result<[MatchProposal], Error> = await Task.detached(priority: .userInitiated) {
                Result { try core.analysis(["command": "match", "reference": ref, "targets": targets, "faces": useFaces]) }
            }.value
            guard ref == reference, useFaces == faces else { return }
            working = false
            switch result {
            case .success(let p):
                proposals = p
                off = Set(p.filter(\.poor).map(\.id))
                if p.isEmpty { error = "None of the other photos could be read. They may be offline." }
            case .failure(let e): error = e.localizedDescription
            }
        }
    }
}

private struct MatchThumb: View {
    @EnvironmentObject var state: AppState
    let id: Int64
    @State private var image: NSImage?
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: FX.R.xs).fill(FX.C.surface2)
            if let image { Image(nsImage: image).resizable().scaledToFill() }
        }
        .frame(width: 56, height: 38)
        .clipShape(RoundedRectangle(cornerRadius: FX.R.xs))
        .task(id: id) { image = await state.thumbnail(id) }
    }
}
