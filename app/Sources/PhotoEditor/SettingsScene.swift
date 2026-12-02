// Settings window (⌘,). The AI tab follows the decided design (Settings board in the Assist core
// canvas): Claude key, model with its cost per request, spend this month, a plain privacy statement,
// on-device models, and background analysis.

import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var state: AppState
    var body: some View {
        TabView {
            AISettingsView(analysis: state.analysis).tabItem { Label("AI", systemImage: "sparkle") }
        }
        .frame(width: 640, height: 560)
        .preferredColorScheme(.dark)
        .tint(FX.C.accent)
    }
}

struct AISettingsView: View {
    @EnvironmentObject var state: AppState
    @ObservedObject var analysis: AnalysisService
    @State private var draft = ""
    @State private var savedKey = ClaudeKey.saved
    @State private var model = ClaudeModel.selected
    @State private var confirmReset = false
    @State private var keepLog = AssistTraceLog.enabled
    @State private var logSize = AssistTraceLog.sizeDescription
    @ObservedObject private var models = ModelStore.shared

    var body: some View {
        Form {
            Section {
                LabeledContent {
                    if let key = savedKey {
                        HStack {
                            Text(ClaudeKey.masked(key)).font(FX.T.value).foregroundStyle(FX.C.textSecondary)
                            Button("Remove") { ClaudeKey.remove(); savedKey = nil }
                        }
                    } else {
                        HStack {
                            SecureField("API key", text: $draft, prompt: Text("Paste a key: sk-ant-…"))
                                .labelsHidden()
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 220)
                            Button("Save") {
                                if ClaudeKey.save(draft) { savedKey = ClaudeKey.saved; draft = "" }
                            }
                            .disabled(draft.trimmingCharacters(in: .whitespaces).count < 20)
                        }
                    }
                } label: {
                    Text("API key")
                    Text(keyNote).font(FX.T.caption).foregroundStyle(FX.C.textSecondary)
                }
                Picker(selection: $model) {
                    ForEach(ClaudeModel.allCases) { m in
                        Text("\(m.name) · \(m.note) · \(m.estimate)").tag(m)
                    }
                } label: {
                    Text("Model")
                    Text("Estimates are per Ask request with a 1024 px preview.").font(FX.T.caption).foregroundStyle(FX.C.textSecondary)
                }
                .pickerStyle(.radioGroup)
                .onChange(of: model) { _, m in ClaudeModel.selected = m }
                LabeledContent {
                    Text(ClaudeSpend.format(ClaudeSpend.dollars)).font(FX.T.value)
                } label: {
                    Text("Spent this month")
                    Text("\(ClaudeSpend.requests.formatted()) request\(ClaudeSpend.requests == 1 ? "" : "s"). Set a monthly limit in the Anthropic Console.")
                        .font(FX.T.caption).foregroundStyle(FX.C.textSecondary)
                }
                Text("When you use Ask or the edit coach, Fixtone sends a 1024 px preview of the photo and its develop settings to Claude. It never sends file names, locations, faces or the rest of your catalogue. Nothing is sent until you ask.")
                    .font(FX.T.caption).foregroundStyle(FX.C.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            } header: { Text("Claude") }

            Section {
                Toggle(isOn: $keepLog) {
                    Text("Keep a log of Assist requests on this Mac")
                    Text("What you asked, Claude's answer and whether you applied it, for checking how well Assist works (evals). No images, no key, no folder names. It never leaves this Mac.")
                        .font(FX.T.caption).foregroundStyle(FX.C.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .onChange(of: keepLog) { _, on in AssistTraceLog.enabled = on }
                LabeledContent {
                    HStack(spacing: 8) {
                        Button("Show in Finder") { AssistTraceLog.reveal() }
                        Button("Clear") { AssistTraceLog.clear(); logSize = "Empty" }
                    }
                } label: {
                    Text("Log")
                    Text(logSize).font(FX.T.caption).foregroundStyle(FX.C.textSecondary)
                }
            } header: { Text("Assist log") }

            Section {
                ForEach(ModelStore.all) { m in ModelRow(info: m, store: models) }
                Text("Models run on this Mac and are kept in ~/Library/Application Support/Fixtone/Models. They come from Apple's Core ML conversions, pinned to a fixed version.")
                    .font(FX.T.caption).foregroundStyle(FX.C.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            } header: { Text("On-device models") }

            Section {
                Toggle(isOn: $analysis.enabled) {
                    Text("Analyse photos in the background")
                    Text("Finds faces, closed eyes, soft focus, similar shots and keywords for culling and search. Runs on this Mac.")
                        .font(FX.T.caption).foregroundStyle(FX.C.textSecondary)
                }
                LabeledContent {
                    Button("Re-analyse…") { confirmReset = true }
                } label: {
                    Text(progressText).font(FX.T.value)
                }
            } header: { Text("Analysis") }
        }
        .formStyle(.grouped)
        .confirmationDialog("Analyse every photo again?", isPresented: $confirmReset) {
            Button("Re-analyse") { state.reanalyse() }
        } message: {
            Text("Existing results, including best-pick marks, are discarded. Your flags, ratings and stacks are kept.")
        }
    }

    private var keyNote: String {
        if ClaudeKey.fromEnvironment { return "Using ANTHROPIC_API_KEY from the environment. Save a key to keep it in your Keychain." }
        return "Used for Ask, the edit coach and natural-language search. Stored in your Keychain."
    }

    private var progressText: String {
        guard let p = analysis.progress else { return "Not started" }
        if !analysis.enabled { return "Off · \(p.done.formatted()) of \(p.total.formatted()) analysed" }
        return "Analysed \(p.done.formatted()) of \(p.total.formatted()) photos"
    }
}

private struct ModelRow: View {
    let info: ModelInfo
    @ObservedObject var store: ModelStore

    var body: some View {
        LabeledContent {
            switch store.state(info) {
            case .notDownloaded:
                Button("Download") { Task { await store.download(info) } }
            case .downloading(let f):
                HStack { ProgressView(value: f).frame(width: 90); Text("\(Int(f * 100))%").font(FX.T.value) }
            case .ready:
                HStack {
                    Label("Ready", systemImage: "checkmark.circle.fill").foregroundStyle(FX.C.success).labelStyle(.titleAndIcon)
                    Button("Remove") { store.remove(info) }
                }
            case .failed(let why):
                HStack {
                    Text("Failed").foregroundStyle(FX.C.danger).help(why)
                    Button("Try Again") { Task { await store.download(info) } }
                }
            }
        } label: {
            Text(info.name)
            Text("\(info.purpose) · \(info.licence) · \(info.size)").font(FX.T.caption).foregroundStyle(FX.C.textSecondary)
        }
    }
}
