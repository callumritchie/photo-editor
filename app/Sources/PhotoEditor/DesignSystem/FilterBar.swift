import SwiftUI

/// Library filter bar above the grid (audit 12): rating, flag and label as direct toggles, so the
/// active filter is always visible. Replaces the toolbar's rating picker and filter menu.
struct FilterBar: View {
    @EnvironmentObject var state: AppState

    private var active: Bool { state.minRating > 0 || state.flagFilter != nil || state.labelFilter != nil || state.aiFilter != nil }

    /// Full labels when there is room, icons only when the keywords inspector narrows the grid.
    var body: some View {
        ViewThatFits(in: .horizontal) {
            bar(compact: false)
            bar(compact: true)
        }
        .padding(.horizontal, FX.S.s4)
        .frame(height: 40)
        .background(FX.C.canvas.opacity(0.92))
    }

    private func bar(compact: Bool) -> some View {
        HStack(spacing: FX.S.s3) {
            group("Rating", compact) {
                HStack(spacing: 1) {
                    ForEach(1...5, id: \.self) { i in
                        Button { state.minRating = state.minRating == i ? 0 : i } label: {
                            Image(systemName: i <= state.minRating ? "star.fill" : "star")
                                .font(.system(size: 11))
                                .foregroundStyle(i <= state.minRating ? FX.C.ratingStar : FX.C.textTertiary)
                                .frame(width: 16, height: 22)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(i == 1 ? "At least 1 star" : "At least \(i) stars")
                        .demoAnchor(compact ? "filter.compact.star.\(i)" : "filter.star.\(i)")
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Minimum rating")
                .accessibilityValue("\(state.minRating) stars")
                .accessibilityAdjustableAction { d in
                    state.minRating = max(0, min(5, state.minRating + (d == .increment ? 1 : -1)))
                }
            }
            separator
            group("Flag", compact) {
                chip("Picked", "flag.fill", compact, on: state.flagFilter == 1) { state.flagFilter = state.flagFilter == 1 ? nil : 1 }
                chip("Rejected", "xmark", compact, on: state.flagFilter == -1) { state.flagFilter = state.flagFilter == -1 ? nil : -1 }
            }
            separator
            group("Label", compact) {
                ForEach(["red", "yellow", "green", "blue", "purple"], id: \.self) { l in
                    let on = state.labelFilter == l
                    Button { state.labelFilter = on ? nil : l } label: {
                        LabelDot(label: l)
                            .frame(width: FX.S.controlSM, height: FX.S.controlSM)
                            .background(RoundedRectangle(cornerRadius: FX.R.sm).fill(on ? FX.C.accentSubtle : .clear))
                            .overlay(RoundedRectangle(cornerRadius: FX.R.sm).strokeBorder(on ? FX.C.accent : .clear))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("\(l.capitalized) label")
                    .accessibilityLabel("\(l) label")
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            separator
            group("Culling", compact) {
                ai("Eyes closed", "eye.slash", "eyesClosed", compact)
                ai("Soft focus", "camera.metering.unknown", "softFocus", compact)
                ai("Best picks", "crown", "bestPick", compact)
                ai("Not analysed", "hourglass", "notAnalysed", compact)
            }
            Spacer(minLength: 0)
            if active {
                Button(compact ? "Clear" : "Clear Filters") { state.clearFilters() }
                    .buttonStyle(FXButtonStyle(kind: .ghost, small: true))
                    .keyboardShortcut("l", modifiers: [.command, .option])
                    .help("Clear filters (⌥⌘L)")
            }
        }
    }

    /// Culling filters from photo analysis; one at a time, like the flag filter.
    private func ai(_ title: String, _ icon: String, _ id: String, _ compact: Bool) -> some View {
        chip(title, icon, compact, on: state.aiFilter == id) { state.aiFilter = state.aiFilter == id ? nil : id }
    }

    private var separator: some View { Rectangle().fill(FX.C.borderSubtle).frame(width: 1, height: 16) }

    private func group<C: View>(_ title: String, _ compact: Bool, @ViewBuilder _ content: () -> C) -> some View {
        HStack(spacing: FX.S.s1) {
            if !compact { Text(title).font(FX.T.caption).foregroundStyle(FX.C.textTertiary).padding(.trailing, 2) }
            content()
        }
    }

    private func chip(_ title: String, _ icon: String, _ compact: Bool, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .labelStyle(CompactLabelStyle(compact: compact))
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(on ? FX.C.textPrimary : FX.C.textSecondary)
                .padding(.horizontal, 8)
                .frame(height: FX.S.controlSM)
                .background(RoundedRectangle(cornerRadius: FX.R.sm).fill(on ? FX.C.accentSubtle : .clear))
                .overlay(RoundedRectangle(cornerRadius: FX.R.sm).strokeBorder(on ? FX.C.accent : FX.C.borderDefault))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityLabel(title)
        .accessibilityAddTraits(on ? .isSelected : [])
        // ViewThatFits builds both variants; separate names keep the hidden one from clearing these.
        .demoAnchor(compact ? "filter.compact.\(title)" : "filter.\(title)")
    }
}

private struct CompactLabelStyle: LabelStyle {
    let compact: Bool
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon
            if !compact { configuration.title }
        }
    }
}
