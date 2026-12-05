// The AI assist tab (decided on the "Assist panel directions" board, refined B): the inspector has two
// tabs, Adjust (the sliders, with Claude's suggestions as ghost thumbs) and AI assist. AI assist holds
// the conversation card (your requests as bubbles, Claude's replies, the changes, Amount, a follow-up
// field, Discard and Apply) and, apart from it, "Worth trying next": numbered suggestions on the photo
// that this answer does not make. They never enter the thread; Try sends one as your next request, and
// it builds on the unapplied draft, so one Apply commits everything as one undo step.

import SwiftUI

enum InspectorTab: Equatable { case adjust, assist }

/// Adjust | AI assist, with the number of changes waiting on the AI assist side.
struct InspectorTabs: View, Equatable {
    let tab: InspectorTab
    let pending: Int
    let select: (InspectorTab) -> Void

    static func == (a: Self, b: Self) -> Bool { a.tab == b.tab && a.pending == b.pending }

    var body: some View {
        HStack(spacing: 0) {
            segment("Adjust", .adjust)
            segment("AI assist", .assist, count: pending)
        }
        .padding(3)
        .background(Capsule().fill(FX.C.glassControl))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Inspector")
    }

    private func segment(_ title: String, _ t: InspectorTab, count: Int = 0) -> some View {
        let on = tab == t
        return Button { select(t) } label: {
            HStack(spacing: 6) {
                Text(title).font(on ? FX.T.label.weight(.semibold) : FX.T.label)
                if count > 0 {
                    Text("\(count)").font(FX.T.micro).monospacedDigit()
                        .foregroundStyle(FX.C.textOnAccent)
                        .padding(.horizontal, 4).frame(minWidth: 16, minHeight: 16)
                        .background(Capsule().fill(FX.C.accent))
                }
            }
            .foregroundStyle(on ? FX.C.textPrimary : FX.C.textSecondary)
            .frame(maxWidth: .infinity, minHeight: 26)
            .background(Capsule().fill(on ? FX.C.glassControl : .clear))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? [.isSelected] : [])
        .help(t == .assist ? "AI assist (⌘K)" : "Adjust")
        .demoAnchor(t == .assist ? "tab.assist" : "tab.adjust")
    }
}

/// The AI assist tab: the conversation card, then "Worth trying next".
struct AssistPanel: View {
    @ObservedObject var model: DevelopModel
    @ObservedObject var markers: MarkerState
    @FocusState.Binding var focused: Bool

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: FX.S.s3) {
                    AssistConversation(model: model, focused: $focused)
                    if model.assist.phase == .result, !model.assistMarkers.isEmpty {
                        WorthTryingSection(model: model, live: markers)
                    }
                }
                .padding(FX.S.s3)
            }
            .scrollIndicators(.never)
            // A pin clicked on the photo brings its row into view.
            .onChange(of: markers.open) { _, n in
                guard let n else { return }
                proxy.scrollTo("note-\(n)")
            }
        }
    }
}

/// Your requests and Claude's replies in one card, with the draft's footer while suggestions show.
struct AssistConversation: View {
    @ObservedObject var model: DevelopModel
    @FocusState.Binding var focused: Bool
    @State private var showEarlier = false
    @State private var changesOpen = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var a: AssistState { model.assist }
    private var thinking: Bool { a.phase == .thinking || a.refining }
    private var result: Bool { a.phase == .result }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if a.turns.isEmpty && !thinking {
                start
            } else {
                thread
                if thinking { progress }
                if case .failed(let message) = a.phase { failure(message) }
                if result && !DevFlags.perfOff.contains("refine") { amount }
            }
            AssistComposer(model: model, focused: $focused)
            if result { footer }
        }
        .padding(FX.S.s3)
        .background(RoundedRectangle(cornerRadius: FX.R.lg).fill(FX.C.surface2))
        .overlay(RoundedRectangle(cornerRadius: FX.R.lg).strokeBorder(FX.C.borderSubtle))
    }

    // MARK: Start

    @ViewBuilder private var start: some View {
        Text("Describe an edit, or ask what would improve this photo. Suggestions land on the sliders; nothing changes until you apply.")
            .font(FX.T.caption).foregroundStyle(FX.C.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
        if a.phase == .idle && !DevFlags.perfOff.contains("chips") {
            AssistStartChips(chips: model.promptChips, coach: { [weak model] in model?.coach() },
                             style: { [weak model] in model?.autoMyStyle() }, send: { [weak model] in model?.ask($0) })
                .equatable()
        }
        if case .failed(let message) = a.phase { failure(message) }
    }

    // MARK: Thread

    @ViewBuilder private var thread: some View {
        let hidden = showEarlier ? 0 : max(0, a.turns.count - 2)
        if hidden > 0 {
            Button("Show \(hidden) earlier") { showEarlier = true }
                .buttonStyle(FXButtonStyle(kind: .ghost, small: true))
        }
        ForEach(Array(a.turns.enumerated().dropFirst(hidden)), id: \.offset) { i, t in
            let last = i == a.turns.count - 1
            AssistBubble(text: t.prompt, selection: t.selection, fromSuggestion: t.fromSuggestion)
            reply(t, first: i == hidden, last: last)
        }
        // The request on its way, before it has an answer.
        if thinking {
            AssistBubble(text: a.prompt, selection: model.selection?.label, fromSuggestion: nil)
        }
    }

    private func reply(_ t: AssistTurn, first: Bool, last: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "sparkle").font(.system(size: 11)).foregroundStyle(FX.C.accent)
                Text("AI assist").font(FX.T.caption).foregroundStyle(FX.C.textSecondary)
                Spacer(minLength: 0)
                if first {
                    Button("New thread") { model.newAssistThread(); showEarlier = false }
                        .buttonStyle(FXButtonStyle(kind: .ghost, small: true))
                        .help("Start again: the next request won't refer to these")
                }
            }
            if !t.explanation.isEmpty {
                Text(t.explanation)
                    .font(FX.T.body).lineSpacing(3)
                    .foregroundStyle(last ? FX.C.textPrimary : FX.C.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            if last && result {
                HStack(spacing: 2) {
                    ThumbButtons(vote: a.vote, up: "Good answer", down: "Not helpful") { [weak model] v in model?.voteAnswer(v) }
                        .demoAnchor("thumbs")
                    Spacer(minLength: 0)
                    let n = changeCount
                    if n > 0 {
                        Button { changesOpen.toggle() } label: {
                            HStack(spacing: 4) {
                                Text("\(n) change\(n == 1 ? "" : "s")")
                                Image(systemName: changesOpen ? "chevron.up" : "chevron.down").font(.system(size: 9, weight: .semibold))
                            }
                        }
                        .buttonStyle(FXButtonStyle(kind: .neutral, small: true))
                        .accessibilityLabel(changesOpen ? "Hide the changes" : "Show the \(n) changes")
                    }
                }
                if changesOpen { AssistChangesList(model: model) }
            }
        }
        .padding(.leading, 2)
    }

    private var changeCount: Int { (a.proposal?.changes.count ?? 0) + model.extraSuggestions.count }

    private var progress: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.mini)
            Text(a.refining ? "Working on your follow-up…" : "Reading the photo…").font(FX.T.caption).foregroundStyle(FX.C.textSecondary)
            Spacer()
            Button("Cancel") {
                if a.refining { model.assist.refining = false; model.assist.generation += 1 } else { model.discardAssist() }
            }
            .buttonStyle(FXButtonStyle(kind: .ghost, small: true))
        }
    }

    private func failure(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Text(message).font(FX.T.caption).foregroundStyle(FX.C.textSecondary).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button { model.discardAssist() } label: { Image(systemName: "xmark") }
                .buttonStyle(.plain).foregroundStyle(FX.C.textTertiary).accessibilityLabel("Dismiss")
        }
    }

    // MARK: Amount and footer

    private var amount: some View {
        let v = a.amount
        return HStack(spacing: 6) {
            PromptChip("Subtler", local: true) { model.setAssistAmount(v - 0.25) }.help("Scale the suggestions down. No request.")
            Slider(value: Binding(get: { v }, set: { model.setAssistAmount(($0 * 20).rounded() / 20) }), in: 0...1.5)
                .controlSize(.mini)
                .help("Amount of the suggestions (\(Int((v * 100).rounded()))%)")
                .accessibilityLabel("Amount of the suggestions")
                .accessibilityValue("\(Int((v * 100).rounded())) percent")
            PromptChip("Stronger", local: true) { model.setAssistAmount(v + 0.25) }.help("Scale the suggestions up. No request.")
        }
    }

    private var footer: some View {
        let extras = model.extraSuggestions
        let on = a.accepted.count + extras.filter { !a.off.contains($0.id) }.count
        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Not applied yet").font(FX.T.caption.weight(.medium)).foregroundStyle(FX.C.textPrimary)
                Text(a.draftRequests > 1 ? "\(a.draftRequests) requests · \(on) change\(on == 1 ? "" : "s")" : "\(on) change\(on == 1 ? "" : "s")")
                    .font(FX.T.caption).foregroundStyle(FX.C.textTertiary)
            }
            Spacer(minLength: 4)
            Button("Discard") { model.discardAssist(); model.clearSelection() }
                .buttonStyle(FXButtonStyle(kind: .neutral, small: true))
                .keyboardShortcut(.cancelAction)
            Button("Apply \(on)") { model.applyAssist(reduceMotion: reduceMotion) }
                .buttonStyle(FXButtonStyle(kind: .primary, small: true))
                .disabled(on == 0)
                .demoAnchor("apply")
        }
        .padding(.top, 10)
        .overlay(alignment: .top) { Rectangle().fill(FX.C.borderSubtle).frame(height: 1) }
    }
}

/// One of your requests: a bubble on the right, so it reads as a message, not a control.
struct AssistBubble: View {
    let text: String
    let selection: String?
    let fromSuggestion: Int?

    var body: some View {
        VStack(alignment: .trailing, spacing: 4) {
            if let n = fromSuggestion {
                HStack(spacing: 4) {
                    MarkerBadge(number: n, size: 14)
                    Text("From a suggestion").font(FX.T.caption).foregroundStyle(FX.C.textTertiary)
                }
            } else if let sel = selection {
                Text(sel).font(FX.T.caption.weight(.medium)).foregroundStyle(FX.C.suggestion)
                    .padding(.horizontal, 7).frame(height: 18)
                    .background(Capsule().fill(FX.C.accentSubtle))
                    .accessibilityLabel("About the selection: \(sel)")
            } else {
                Text("You").font(FX.T.caption).foregroundStyle(FX.C.textTertiary)
            }
            Text(text)
                .font(FX.T.body).foregroundStyle(FX.C.textPrimary)
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(UnevenRoundedRectangle(topLeadingRadius: 14, bottomLeadingRadius: 14, bottomTrailingRadius: 4, topTrailingRadius: 14)
                    .fill(FX.C.toneShadow))
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.leading, 28)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("You asked: \(text)")
    }
}

/// The answer's changes, opened in place: by section, from → to, each with its own tick.
struct AssistChangesList: View {
    @ObservedObject var model: DevelopModel

    var body: some View {
        let changes = model.assist.proposal?.changes ?? []
        let sections = changes.reduce(into: [String]()) { if !$0.contains($1.section) { $0.append($1.section) } }
        VStack(alignment: .leading, spacing: 2) {
            ForEach(sections, id: \.self) { s in
                Text(s).font(FX.T.caption).foregroundStyle(FX.C.textTertiary).padding(.top, 6)
                ForEach(changes.filter { $0.section == s }, id: \.key) { c in
                    let on = !model.assist.off.contains(c.key)
                    HStack(spacing: 8) {
                        Toggle(isOn: Binding(get: { on }, set: { _ in model.toggleSuggestion(c.key) })) { EmptyView() }
                            .toggleStyle(.checkbox).labelsHidden()
                            .accessibilityLabel("Keep \(c.label)")
                        Text(c.label).font(FX.T.label).foregroundStyle(on ? FX.C.textSecondary : FX.C.textTertiary)
                            .strikethrough(!on)
                        Spacer(minLength: 4)
                        Text("\(Self.format(c.key, c.from)) →").font(FX.T.value).foregroundStyle(FX.C.textTertiary)
                        Text(Self.format(c.key, model.scaledTarget(c))).font(FX.T.value)
                            .foregroundStyle(on ? FX.C.textPrimary : FX.C.textTertiary)
                            .frame(minWidth: 44, alignment: .trailing)
                    }
                    .frame(minHeight: 24)
                }
            }
            ForEach(model.extraSuggestions) { x in
                let on = !model.assist.off.contains(x.id)
                HStack(alignment: .top, spacing: 8) {
                    Toggle(isOn: Binding(get: { on }, set: { _ in model.toggleSuggestion(x.id) })) { EmptyView() }
                        .toggleStyle(.checkbox).labelsHidden()
                        .accessibilityLabel("Use: \(x.text)")
                    Text(x.text).font(FX.T.caption).foregroundStyle(on ? FX.C.textSecondary : FX.C.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, 6)
            }
            Button("See them on the sliders") { model.inspectorTab = .adjust }
                .buttonStyle(FXButtonStyle(kind: .ghost, small: true))
                .padding(.top, 4)
        }
        .padding(.top, 4)
        .overlay(alignment: .top) { Rectangle().fill(FX.C.borderSubtle).frame(height: 1) }
    }

    /// Slider values as the sliders show them: exposure in stops, temperature in kelvin, a true minus.
    static func format(_ key: String, _ v: Double) -> String {
        let s: String
        switch key {
        case "exposure": s = String(format: "%+.2f", v)
        case "temperature": s = String(format: "%.0f K", v)
        default: s = abs(v) < 0.5 ? "0" : String(format: "%+.0f", v)
        }
        return s.replacingOccurrences(of: "-", with: "\u{2212}")
    }
}

/// The follow-up field: it grows to four lines as you type. ↩ sends; with nothing typed while
/// suggestions show, ↩ applies them.
struct AssistComposer: View {
    @ObservedObject var model: DevelopModel
    @FocusState.Binding var focused: Bool
    @State private var text = ""

    private var result: Bool { model.assist.phase == .result }

    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField(placeholder, text: $text, axis: .vertical)
                .textFieldStyle(.plain)
                .font(FX.T.body)
                .lineLimit(1...4)
                .focused($focused)
                .onSubmit(submit)
                .onExitCommand { model.discardAssist(); focused = false }
                .accessibilityLabel(model.assist.turns.isEmpty ? "Describe an edit for Claude" : "Ask Claude a follow-up")
            if text.isEmpty {
                Text("⌘K").font(FX.T.micro).foregroundStyle(FX.C.textTertiary).padding(.bottom, 3)
            } else {
                Button(action: submit) {
                    Image(systemName: "arrow.up").font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(FX.C.textOnAccent)
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(FX.C.accent))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Send")
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .frame(minHeight: 44)
        .background(RoundedRectangle(cornerRadius: 10).fill(FX.C.canvas))
        .demoAnchor("composer")
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(focused ? FX.C.accent.opacity(0.7) : FX.C.borderStrong))
        .onChange(of: model.assist.phase) { _, phase in if phase != .thinking { text = "" } }
        .onChange(of: model.assist.demoTyping) { _, t in if let t { text = t } }
    }

    private var placeholder: String {
        if model.assist.turns.isEmpty { return "Describe an edit, e.g. “warmer, lift the shadows”…" }
        return "Ask a follow-up, e.g. “a bit less”, “keep the sky”…"
    }

    private func submit() {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { if result { model.applyAssist(reduceMotion: false) }; return }
        model.ask(t)
    }
}

/// Thumbs up and down. Choosing the same one again clears it.
struct ThumbButtons: View {
    let vote: Int?
    let up: String
    let down: String
    let set: (Int) -> Void

    var body: some View {
        HStack(spacing: 0) {
            thumb("hand.thumbsup", 1, up)
            thumb("hand.thumbsdown", -1, down)
        }
    }

    private func thumb(_ symbol: String, _ v: Int, _ label: String) -> some View {
        let on = vote == v
        return Button { set(v) } label: {
            Image(systemName: on ? symbol + ".fill" : symbol).font(.system(size: 11))
                .foregroundStyle(on ? FX.C.textPrimary : FX.C.textTertiary)
                .frame(width: 24, height: 24)
                .background(Circle().fill(on ? FX.C.glassControl : .clear))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
        .accessibilityAddTraits(on ? [.isSelected] : [])
    }
}
