import CPeFFI
import SwiftUI

// MARK: - Sidebar sections

struct CollectionsSection: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        Section {
            ForEach(state.collections.filter { $0.parentId == nil }) { c in row(c) }
        } header: {
            HStack {
                Text("Collections")
                Spacer()
                Menu {
                    Button("New Collection…") { state.collectionSheet = .create(kind: "collection", parentId: nil) }
                    Button("New Smart Collection…") { state.collectionSheet = .create(kind: "smart", parentId: nil) }
                    Button("New Collection Set…") { state.collectionSheet = .create(kind: "set", parentId: nil) }
                } label: { Image(systemName: "plus") }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("New collection")
            }
        }
    }

    private func row(_ c: CollectionItem) -> AnyView {
        // A leading emoji becomes the row's icon instead of sitting beside the kind icon.
        let (emoji, title) = splitLeadingEmoji(c.name)
        let label = HStack {
            if let emoji {
                Label { Text(title).lineLimit(1) } icon: { Text(emoji) }
            } else {
                Label { Text(c.name).lineLimit(1) } icon: { Image(systemName: c.icon) }
            }
            Spacer()
            if c.kind != "set" { SidebarCount(value: c.imageCount) }
        }
        .help(c.name)
        .tag(SidebarItem.collection(c.id))
        .contextMenu { menu(c) }
        .dropDestination(for: String.self) { items, _ in
            let ids = items.compactMap(Int64.init)
            guard c.kind == "collection", !ids.isEmpty else { return false }
            state.addToCollection(c.id, ids: ids)
            return true
        }
        let children = state.collections.filter { $0.parentId == c.id }
        if c.kind == "set" {
            return AnyView(DisclosureGroup {
                ForEach(children) { child in row(child) }
            } label: { label })
        }
        return AnyView(label)
    }

    @ViewBuilder private func menu(_ c: CollectionItem) -> some View {
        if c.kind == "set" {
            Button("New Collection Inside…") { state.collectionSheet = .create(kind: "collection", parentId: c.id) }
            Button("New Smart Collection Inside…") { state.collectionSheet = .create(kind: "smart", parentId: c.id) }
            Button("New Set Inside…") { state.collectionSheet = .create(kind: "set", parentId: c.id) }
            Divider()
        }
        if c.kind == "smart" { Button("Edit Rules…") { state.collectionSheet = .edit(c) } }
        if c.kind == "collection" {
            Button("Add Selected Photos") { state.addToCollection(c.id, ids: state.exportTargets) }
                .disabled(state.exportTargets.isEmpty)
        }
        Button("Rename…") { state.collectionSheet = .rename(c) }
        Menu("Move To") {
            Button("Top Level") { state.moveCollection(c.id, to: nil) }
            ForEach(state.collections.filter { $0.kind == "set" && $0.id != c.id }) { s in
                Button(s.name) { state.moveCollection(c.id, to: s.id) }
            }
        }
        Divider()
        Button("Delete", role: .destructive) { state.deleteCollection(c.id) }
    }
}

struct KeywordsSection: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        Section("Keywords") {
            if state.keywords.isEmpty {
                Text("No keywords yet").font(FX.T.caption).foregroundStyle(FX.C.textTertiary)
            }
            let totals = subtreeCounts(state.keywords)
            ForEach(state.keywords) { k in
                HStack(spacing: 6) {
                    // Only root keywords carry the icon, so deep trees stay quiet.
                    if k.depth == 0 {
                        Image(systemName: "tag").foregroundStyle(FX.C.textTertiary).frame(width: 16)
                    }
                    Text(k.name).lineLimit(1).truncationMode(.tail)
                    Spacer()
                    SidebarCount(value: totals[k.id] ?? k.imageCount)
                }
                .padding(.leading, CGFloat(k.depth) * 12)
                .help(k.imageCount == (totals[k.id] ?? k.imageCount) ? k.path : "\(k.path)\nCount includes the keywords below it")
                .tag(SidebarItem.keyword(k.id))
                .contextMenu {
                    Button("Rename…") { state.keywordRename = k }
                    Button("Delete Keyword", role: .destructive) { state.deleteKeyword(k.id) }
                }
            }
        }
    }
}

/// Photos under each keyword including its descendants (audit 8: parents no longer show 0). A photo
/// tagged with two keywords in the same subtree is counted twice; the core has no distinct count yet.
func subtreeCounts(_ keywords: [KeywordItem]) -> [Int64: Int64] {
    var totals = Dictionary(uniqueKeysWithValues: keywords.map { ($0.id, $0.imageCount) })
    let parent = Dictionary(uniqueKeysWithValues: keywords.compactMap { k in k.parentId.map { (k.id, $0) } })
    for k in keywords where k.imageCount > 0 {
        var p = parent[k.id]
        while let id = p { totals[id, default: 0] += k.imageCount; p = parent[id] }
    }
    return totals
}

/// Right-aligned sidebar count: tabular figures in text-tertiary, so counts recede behind names.
struct SidebarCount: View {
    let value: Int64
    var body: some View { Text(value.formatted()).font(FX.T.value).foregroundStyle(FX.C.textTertiary) }
}

/// "🌅 Sunsets" → ("🌅", "Sunsets"); names without a leading emoji are returned whole.
func splitLeadingEmoji(_ name: String) -> (String?, String) {
    guard let first = name.first, first.unicodeScalars.first?.properties.isEmojiPresentation == true
            || (first.unicodeScalars.count > 1 && first.unicodeScalars.first?.properties.isEmoji == true) else { return (nil, name) }
    let rest = name.dropFirst().trimmingCharacters(in: .whitespaces)
    return rest.isEmpty ? (nil, name) : (String(first), rest)
}

// MARK: - Keyword panel (inspector)

struct KeywordPanel: View {
    @EnvironmentObject var state: AppState
    @State private var entry = ""

    var body: some View {
        let ids = state.exportTargets
        VStack(alignment: .leading, spacing: 10) {
            Text("Keywords").font(FX.T.title).foregroundStyle(FX.C.textPrimary)
            Text(ids.isEmpty ? "No photos selected" : "\(ids.count) photo\(ids.count == 1 ? "" : "s") selected")
                .font(FX.T.caption).foregroundStyle(FX.C.textTertiary)
            TextField("Add keywords (comma-separated, A > B for levels)", text: $entry)
                .onSubmit {
                    state.addKeywords(entry)
                    entry = ""
                }
                .disabled(ids.isEmpty)
            if !entry.isEmpty {
                let last = entry.split(separator: ",").last.map { $0.trimmingCharacters(in: .whitespaces).lowercased() } ?? ""
                let matches = state.keywords.filter { !last.isEmpty && $0.path.lowercased().contains(last) }.prefix(6)
                ForEach(Array(matches)) { k in
                    Button(k.path) {
                        var parts = entry.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                        parts.removeLast()
                        parts.append(k.path)
                        entry = parts.joined(separator: ", ") + ", "
                    }
                    .buttonStyle(.link)
                }
            }
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(state.selectionKeywords) { k in
                        // Leaf first, parents dimmed after it and truncated from the start (audit 7).
                        let parts = k.path.components(separatedBy: " > ")
                        HStack(spacing: 6) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(parts.last ?? k.path)
                                    .font(FX.T.label).foregroundStyle(FX.C.textPrimary)
                                    .lineLimit(1)
                                if parts.count > 1 {
                                    Text(parts.dropLast().joined(separator: " › "))
                                        .font(FX.T.caption).foregroundStyle(FX.C.textTertiary)
                                        .lineLimit(1).truncationMode(.head)
                                }
                            }
                            Spacer(minLength: 4)
                            if Int(k.imageCount) < ids.count {
                                Text("\(k.imageCount)/\(ids.count)").font(FX.T.value).foregroundStyle(FX.C.textTertiary)
                            }
                            FXIconButton(systemImage: "xmark", label: "Remove \(parts.last ?? k.path) from the selected photos", small: true) {
                                state.removeKeyword(k.id)
                            }
                        }
                        .help(parts.joined(separator: " › "))
                    }
                }
            }
            Spacer()
        }
        .padding(12)
        .frame(minWidth: 240)
        .task(id: ids) { state.refreshSelectionKeywords() }
    }
}

// MARK: - Collection sheets

enum CollectionSheet: Identifiable {
    case create(kind: String, parentId: Int64?)
    case edit(CollectionItem)
    case rename(CollectionItem)

    var id: String {
        switch self {
        case .create(let k, let p): return "create-\(k)-\(p ?? 0)"
        case .edit(let c): return "edit-\(c.id)"
        case .rename(let c): return "rename-\(c.id)"
        }
    }
}

struct CollectionSheetView: View {
    @EnvironmentObject var state: AppState
    @Environment(\.dismiss) private var dismiss
    let sheet: CollectionSheet
    @State private var name = ""
    @State private var rules = RuleSetModel(rules: [RuleField.named("rating").defaultRule()])
    @State private var addSelection = true
    @State private var describe = ""
    @State private var describing = false
    @State private var describeNote: String?

    private var kind: String {
        switch sheet {
        case .create(let k, _): return k
        case .edit(let c), .rename(let c): return c.kind
        }
    }
    private var editingRules: Bool {
        if case .rename = sheet { return false }
        return kind == "smart"
    }

    private func writeRules() {
        guard let core = state.core else { return }
        let text = describe, model = ClaudeModel.selected.rawValue
        guard let key = ClaudeKey.current else {
            describeNote = "Add a Claude API key in Settings › AI to describe collections in words."
            return
        }
        describing = true
        describeNote = nil
        let t0 = Date()
        Task {
            let raw: String = await Task.detached(priority: .userInitiated) {
                guard let p = pe_assist_rules_json(core.handlePointer, key, text, model) else { return "{}" }
                defer { pe_string_free(p) }
                return String(cString: p)
            }.value
            describing = false
            AssistTraceLog.request(kind: "collection", imageId: nil, fileName: nil, prompt: text, model: model, answer: raw,
                                   latency: Date().timeIntervalSince(t0))
            struct Answer: Decodable { let name: String; let rules: RuleSetModel; let count: Int; let costUsd: Double }
            struct Failure: Decodable { let error: String }
            let data = Data(raw.utf8)
            if let a = try? JSONDecoder().decode(Answer.self, from: data) {
                ClaudeSpend.record(dollars: a.costUsd)
                if a.rules.rules.isEmpty {
                    describeNote = "That can’t be expressed with these rules. Try describing ratings, flags, dates, cameras, keywords or what’s in the photos."
                    return
                }
                rules = a.rules
                if name.trimmingCharacters(in: .whitespaces).isEmpty { name = a.name }
                describeNote = "\(a.count.formatted()) photo\(a.count == 1 ? "" : "s") match · \(ClaudeSpend.format(a.costUsd)). Check the rules below before saving."
            } else if let f = try? JSONDecoder().decode(Failure.self, from: data) {
                describeNote = f.error
            } else {
                describeNote = "Claude’s answer couldn’t be read. Try again."
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(FX.T.title).foregroundStyle(FX.C.textPrimary)
            if case .edit = sheet {} else {
                TextField("Name", text: $name).frame(width: 320)
            }
            if case .create(let k, _) = sheet, k == "collection", !state.exportTargets.isEmpty {
                Toggle("Add the \(state.exportTargets.count) selected photos", isOn: $addSelection)
            }
            if editingRules {
                // Natural-language rules (Assist): Claude writes ordinary rule rows, checked by the
                // catalog and shown here for editing; nothing is hidden behind the description.
                HStack(spacing: 8) {
                    Image(systemName: "sparkle").foregroundStyle(FX.C.textSecondary)
                    TextField("Describe the photos… e.g. closed eyes from last Tuesday", text: $describe)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(writeRules)
                    Button(describing ? "Writing…" : "Write Rules", action: writeRules)
                        .disabled(describing || describe.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                if let describeNote {
                    Text(describeNote).font(FX.T.caption).foregroundStyle(FX.C.textSecondary)
                }
                RulesEditor(rules: $rules)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Save") {
                    if state.saveCollection(sheet, name: name, rules: editingRules ? rules : nil, addSelection: addSelection) {
                        dismiss()
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(needsName && name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        .frame(minWidth: editingRules ? 620 : 360)
        .onAppear {
            switch sheet {
            case .edit(let c):
                name = c.name
                rules = c.rules ?? RuleSetModel()
            case .rename(let c): name = c.name
            case .create: break
            }
        }
    }

    private var needsName: Bool { if case .edit = sheet { return false }; return true }

    private var title: String {
        switch sheet {
        case .create(let k, _): return k == "smart" ? "New Smart Collection" : k == "set" ? "New Collection Set" : "New Collection"
        case .edit(let c): return "Rules for “\(c.name)”"
        case .rename: return "Rename"
        }
    }
}

struct RulesEditor: View {
    @EnvironmentObject var state: AppState
    @Binding var rules: RuleSetModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Match")
                Picker("", selection: $rules.match) {
                    Text("all").tag("all")
                    Text("any").tag("any")
                    Text("none").tag("none")
                }
                .labelsHidden().fixedSize()
                Text("of the following rules:")
            }
            ForEach($rules.rules) { $row in
                HStack {
                    Picker("", selection: Binding(get: { row.field }, set: { row = RuleField.named($0).defaultRule() })) {
                        ForEach(RuleField.all, id: \.id) { Text($0.label).tag($0.id) }
                    }
                    .labelsHidden().frame(width: 150)
                    let field = RuleField.named(row.field)
                    Picker("", selection: $row.op) {
                        ForEach(field.ops, id: \.0) { Text($0.1).tag($0.0) }
                    }
                    .labelsHidden().frame(width: 150)
                    valueEditor(field, $row)
                    Spacer(minLength: 0)
                    Button { rules.rules.removeAll { $0.id == row.id } } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.plain)
                }
            }
            Button { rules.rules.append(RuleField.named("rating").defaultRule()) } label: { Label("Add Rule", systemImage: "plus.circle") }
                .buttonStyle(.plain)
        }
    }

    @ViewBuilder private func valueEditor(_ field: RuleField, _ row: Binding<RuleRow>) -> some View {
        let op = row.wrappedValue.op
        if op == "empty" || op == "notEmpty" {
            EmptyView()
        } else {
            switch field.kind {
            case .number, .date:
                let isDate: Bool = { if case .date = field.kind { return op != "inLast" }; return false }()
                textBinding(row, \.value, number: !isDate, placeholder: isDate ? "YYYY-MM-DD" : "value")
                if op == "between" {
                    Text("and")
                    textBinding(row, \.value2, number: !isDate, placeholder: isDate ? "YYYY-MM-DD" : "value")
                }
            case .text:
                textBinding(row, \.value, number: false, placeholder: "text")
            case .choice(let options):
                Picker("", selection: Binding(get: { row.wrappedValue.value.stringValue ?? "" },
                                              set: { row.wrappedValue.value = .string($0) })) {
                    ForEach(options, id: \.0) { Text($0.1).tag($0.0) }
                }
                .labelsHidden().frame(width: 140)
            case .bool:
                Picker("", selection: Binding(get: { row.wrappedValue.value != .bool(false) },
                                              set: { row.wrappedValue.value = .bool($0) })) {
                    Text("yes").tag(true)
                    Text("no").tag(false)
                }
                .labelsHidden().frame(width: 80)
            case .collection:
                Picker("", selection: Binding(get: { row.wrappedValue.value.double.map { Int64($0) } ?? -1 },
                                              set: { row.wrappedValue.value = .number(Double($0)) })) {
                    Text("Choose…").tag(Int64(-1))
                    ForEach(state.collections.filter { $0.kind != "set" }) { Text($0.name).tag($0.id) }
                }
                .labelsHidden().frame(width: 160)
            }
        }
    }

    private func textBinding(_ row: Binding<RuleRow>, _ key: WritableKeyPath<RuleRow, JSONValue>, number: Bool,
                             placeholder: String) -> some View {
        TextField(placeholder, text: Binding(
            get: {
                switch row.wrappedValue[keyPath: key] {
                case .number(let n): return n == n.rounded() ? String(Int(n)) : String(n)
                case .string(let s): return s
                default: return ""
                }
            },
            set: { s in
                if number, let n = Double(s) { row.wrappedValue[keyPath: key] = .number(n) }
                else { row.wrappedValue[keyPath: key] = .string(s) }
            }))
            .frame(width: 110)
    }
}

// MARK: - Grid context menu and badges

struct PhotoContextMenu: View {
    @EnvironmentObject var state: AppState
    let item: ImageItem

    var body: some View {
        let ids = state.targets(including: item.id)
        let statics = state.collections.filter { $0.kind == "collection" }
        Menu("Add to Collection") {
            if statics.isEmpty { Text("No collections") }
            ForEach(statics) { c in Button(c.name) { state.addToCollection(c.id, ids: ids) } }
            Divider()
            Button("New Collection…") { state.collectionSheet = .create(kind: "collection", parentId: nil) }
        }
        if case .collection(let cid) = state.sidebar, state.collections.first(where: { $0.id == cid })?.kind == "collection" {
            Button("Remove from This Collection") { state.removeFromCollection(cid, ids: ids) }
        }
        Button("Keywords…") { state.showKeywords = true }
        Menu("Apply Preset") {
            if state.presets.isEmpty { Text("No presets") }
            ForEach(state.presetFolders, id: \.self) { f in
                Menu(f) {
                    ForEach(state.presets.filter { $0.folder == f }) { p in Button(p.name) { state.applyPreset(p.id, to: ids) } }
                }
            }
            ForEach(state.presets.filter { $0.folder.isEmpty }) { p in Button(p.name) { state.applyPreset(p.id, to: ids) } }
        }
        Divider()
        Button("Create Virtual Copy") { state.createVirtualCopies(ids) }
        Divider()
        if ids.count > 1 { Button("Group into Stack") { state.stack(ids) } }
        if item.stackId != nil {
            Button(item.stackCollapsed ? "Expand Stack" : "Collapse Stack") { state.toggleStack(item) }
            if item.stackPosition != 0 { Button("Move to Top of Stack") { state.setStackTop(item.id) } }
            Button("Remove from Stack") { state.unstack(ids) }
        }
        Divider()
        Button("Remove from Library…", role: .destructive) { state.confirmRemove = ids }
    }
}

struct ThumbBadges: View {
    @EnvironmentObject var state: AppState
    let item: ImageItem

    var body: some View {
        HStack(spacing: 4) {
            if item.masterId != nil {
                PhotoBadge { Image(systemName: "doc.on.doc") }.help(item.copyName ?? "Virtual copy")
            }
            if item.stackId != nil && item.stackPosition == 0 {
                Button { state.toggleStack(item) } label: {
                    PhotoBadge { Image(systemName: "square.stack.3d.up"); Text("\(item.stackSize)").monospacedDigit() }
                }
                .buttonStyle(.plain)
                .help(item.stackCollapsed ? "Expand stack" : "Collapse stack")
            } else if item.stackId != nil {
                PhotoBadge { Text("\(item.stackPosition.map { $0 + 1 } ?? 0)/\(item.stackSize)").monospacedDigit() }
            }
        }
    }
}
