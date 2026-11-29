import AppKit
import SwiftUI

enum ToastKind { case progress, success, error, info }

/// Transient status (design system: Toast) on bg-surface-4 with shadow-float.
struct Toast<Trailing: View>: View {
    let kind: ToastKind
    let title: String
    var detail: String? = nil
    var progress: Double? = nil
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 10) {
            icon
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(FX.T.label).foregroundStyle(FX.C.textPrimary)
                if let detail { Text(detail).font(FX.T.caption).foregroundStyle(FX.C.textSecondary).lineLimit(2) }
                if let progress {
                    ProgressView(value: progress).progressViewStyle(.linear).tint(FX.C.accent).frame(width: 220)
                }
            }
            trailing
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(minWidth: 260, maxWidth: 440, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: FX.R.md).fill(FX.C.surface4))
        .overlay(RoundedRectangle(cornerRadius: FX.R.md).strokeBorder(.white.opacity(0.08)))
        .shadow(color: .black.opacity(0.5), radius: 12, y: 8)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(kind == .error ? [] : .updatesFrequently)
    }

    @ViewBuilder private var icon: some View {
        switch kind {
        case .progress: ProgressView().controlSize(.small)
        case .success: Image(systemName: "checkmark.circle.fill").foregroundStyle(FX.C.success)
        case .error: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(FX.C.danger)
        case .info: Image(systemName: "photo.on.rectangle").foregroundStyle(FX.C.textSecondary)
        }
    }
}

extension Toast where Trailing == EmptyView {
    init(kind: ToastKind, title: String, detail: String? = nil, progress: Double? = nil) {
        self.init(kind: kind, title: title, detail: detail, progress: progress) { EmptyView() }
    }
}

/// One toast slot at the top centre of the content (never over the filmstrip dock). A newer status
/// replaces an older one; progress updates in place. Enter: 12 pt rise + fade (200 ms ease-out);
/// exit: fade (150 ms). Reduce Motion: fade only.
struct ToastCenter: View {
    @EnvironmentObject var state: AppState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum Slot: Equatable { case importing, exporting, rendering, exported, imported, presets, none }

    private var slot: Slot {
        if state.importProgress != nil { return .importing }
        if state.exportProgress != nil { return .exporting }
        if state.pendingRenders > 0 { return .rendering }
        if state.lastExport != nil { return .exported }
        if state.lastReport != nil { return .imported }
        if state.presetImport?.isClean == true { return .presets }
        return .none
    }

    var body: some View {
        ZStack {
            content
                .id(slot)
                .transition(.toast(reduceMotion: reduceMotion))
        }
        .animation(reduceMotion ? .easeOut(duration: 0.15) : FX.M.enter, value: slot)
        .padding(.top, FX.S.s2)
    }

    @ViewBuilder private var content: some View {
        switch slot {
        case .importing:
            let p = state.importProgress!
            Toast(kind: .progress, title: p.total == 0 ? "Scanning for photos…" : "Importing \(p.done.formatted()) of \(p.total.formatted())",
                  progress: p.total == 0 ? nil : Double(p.done) / Double(max(p.total, 1)))
        case .exporting:
            let p = state.exportProgress!
            Toast(kind: .progress, title: "Exporting \(min(p.done + 1, p.total).formatted()) of \(p.total.formatted())",
                  progress: Double(p.done) / Double(max(p.total, 1)))
        case .rendering:
            Toast(kind: .progress, title: "Rendering previews", detail: "\(state.pendingRenders.formatted()) left")
        case .exported:
            let r = state.lastExport!
            let failed = !r.failed.isEmpty
            Toast(kind: failed ? .error : .success,
                  title: "Exported \(r.written.count.formatted()) photo\(r.written.count == 1 ? "" : "s")",
                  detail: [r.skipped.isEmpty ? nil : "\(r.skipped.count) skipped",
                           failed ? "\(r.failed.count) failed: \(r.failed.first?.joined(separator: ": ") ?? "")" : nil]
                    .compactMap { $0 }.joined(separator: " · ").nilIfEmpty) {
                if !r.written.isEmpty {
                    Button("Show") { NSWorkspace.shared.activateFileViewerSelecting(r.written.map { URL(fileURLWithPath: $0) }) }
                        .buttonStyle(FXButtonStyle(kind: .ghost, small: true))
                }
                FXIconButton(systemImage: "xmark", label: "Dismiss", small: true) { state.lastExport = nil }
            }
        case .imported:
            let r = state.lastReport!
            Toast(kind: r.failed.isEmpty ? .success : .error,
                  title: "Imported \(r.imported.formatted()) photo\(r.imported == 1 ? "" : "s")",
                  detail: ["\(r.duplicates) duplicates skipped", "\(r.alreadyInCatalog) already in the library",
                           r.failed.isEmpty ? nil : "\(r.failed.count) could not be read"].compactMap { $0 }.joined(separator: " · "))
                .onTapGesture { state.lastReport = nil }
                .task { try? await Task.sleep(for: .seconds(r.failed.isEmpty ? 4 : 10)); state.lastReport = nil }
        case .presets:
            Toast(kind: .success, title: state.presetImport!.title, detail: "Everything carried over")
                .onTapGesture { state.presetImport = nil }
                .task { try? await Task.sleep(for: .seconds(4)); state.presetImport = nil }
        case .none:
            EmptyView()
        }
    }
}

extension AnyTransition {
    /// Toast: rise 12 pt + fade in (200 ms); fade out faster (150 ms) so a departing status gets out of
    /// the way before the next arrives. Reduce Motion fades only.
    static func toast(reduceMotion: Bool) -> AnyTransition {
        reduceMotion ? .opacity
            : .asymmetric(insertion: .opacity.combined(with: .offset(y: -12)),
                          removal: .opacity.animation(.timingCurve(0.23, 1, 0.32, 1, duration: 0.15)))
    }
}

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
