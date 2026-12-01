import SwiftUI

/// The outcome of importing one or more preset files.
struct PresetImportResult: Identifiable {
    struct Row: Identifiable {
        let id = UUID()
        let name: String
        let approximated: [String]
        let leftOut: [String]
    }
    struct Failure: Identifiable {
        let id = UUID()
        let file: String
        let message: String
    }
    let id = UUID()
    var rows: [Row] = []
    var failures: [Failure] = []

    /// Every preset carried over exactly and nothing failed: a toast is enough.
    var isClean: Bool { failures.isEmpty && rows.allSatisfy { $0.approximated.isEmpty && $0.leftOut.isEmpty } }

    var title: String {
        let n = rows.count
        let head = n == 0 ? "No presets imported" : "Imported \(n.formatted()) preset\(n == 1 ? "" : "s")"
        return failures.isEmpty || n == 0 ? head : "\(head), \(failures.count.formatted()) failed"
    }

    /// Most serious first: something left out, then approximated, then exact (import order within each).
    var sortedRows: [Row] {
        func rank(_ r: Row) -> Int { !r.leftOut.isEmpty ? 0 : !r.approximated.isEmpty ? 1 : 2 }
        return rows.enumerated().sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }.map(\.element)
    }
}

/// Summary after importing presets with something approximated, left out or failed
/// (design system: sheet on surface-2, one row per preset, plain-language reasons).
struct PresetImportSheet: View {
    let result: PresetImportResult
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: FX.S.s3) {
            VStack(alignment: .leading, spacing: FX.S.s1) {
                Text(result.title).font(FX.T.title).foregroundStyle(FX.C.textPrimary)
                Text("Fixtone renders in its own way, so imported presets look similar rather than identical.")
                    .font(FX.T.caption).foregroundStyle(FX.C.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(result.failures) { f in failureView(f) }
                    ForEach(result.sortedRows) { row in rowView(row) }
                }
            }
            .frame(maxHeight: 360)
            .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Done") { dismiss() }
                    .buttonStyle(FXButtonStyle(kind: .primary))
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(FX.S.s6)
        .frame(width: 460)
        .background(FX.C.surface2)
    }

    @ViewBuilder private func rowView(_ row: PresetImportResult.Row) -> some View {
        let lost = !row.leftOut.isEmpty
        let changed = !row.approximated.isEmpty
        line(icon: lost ? "exclamationmark.circle.fill" : changed ? "arrow.triangle.swap" : "checkmark.circle.fill",
             tint: lost ? FX.C.warning : changed ? FX.C.textSecondary : FX.C.success,
             title: row.name,
             details: [changed ? "Approximated: \(row.approximated.joined(separator: ", "))" : nil,
                       lost ? "Left out: \(row.leftOut.joined(separator: ", "))" : nil,
                       !lost && !changed ? "Everything carried over" : nil].compactMap { $0 })
    }

    @ViewBuilder private func failureView(_ f: PresetImportResult.Failure) -> some View {
        line(icon: "xmark.octagon.fill", tint: FX.C.danger, title: f.file, details: ["Not imported: \(f.message)"])
    }

    private func line(icon: String, tint: Color, title: String, details: [String]) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: FX.S.s2) {
            Image(systemName: icon).foregroundStyle(tint).font(FX.T.label)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(FX.T.label).foregroundStyle(FX.C.textPrimary)
                    .lineLimit(1).truncationMode(.middle).help(title)
                ForEach(details, id: \.self) { d in
                    Text(d).font(FX.T.caption).foregroundStyle(FX.C.textSecondary)
                        .lineLimit(3).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, FX.S.s2)
        .overlay(alignment: .bottom) { Rectangle().fill(FX.C.borderSubtle).frame(height: 1) }
        .accessibilityElement(children: .combine)
    }
}
