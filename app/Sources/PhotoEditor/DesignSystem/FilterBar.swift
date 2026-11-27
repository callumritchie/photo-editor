import SwiftUI

/// Library filter bar above the grid (audit 12): rating, flag and label as direct toggles, so the
/// active filter is always visible. Replaces the toolbar's rating picker and filter menu.
struct FilterBar: View {
    @EnvironmentObject var state: AppState

    private var active: Bool { state.minRating > 0 || state.flagFilter != nil || state.labelFilter != nil }

    var body: some View {
        HStack(spacing: FX.S.s3) {
            group("Rating") {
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
            group("Flag") {
                chip("Picked", "flag.fill", on: state.flagFilter == 1) { state.flagFilter = state.flagFilter == 1 ? nil : 1 }
                chip("Rejected", "xmark", on: state.flagFilter == -1) { state.flagFilter = state.flagFilter == -1 ? nil : -1 }
            }
            separator
            group("Label") {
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
            Spacer(minLength: 0)
            if active {
                Button("Clear Filters") { state.minRating = 0; state.flagFilter = nil; state.labelFilter = nil }
                    .buttonStyle(FXButtonStyle(kind: .ghost, small: true))
                    .keyboardShortcut("l", modifiers: [.command, .option])
            }
        }
        .padding(.horizontal, FX.S.s4)
        .frame(height: 40)
        .background(FX.C.canvas.opacity(0.92))
    }

    private var separator: some View { Rectangle().fill(FX.C.borderSubtle).frame(width: 1, height: 16) }

    private func group<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        HStack(spacing: FX.S.s1) {
            Text(title).font(FX.T.caption).foregroundStyle(FX.C.textTertiary).padding(.trailing, 2)
            content()
        }
    }

    private func chip(_ title: String, _ icon: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(on ? FX.C.textPrimary : FX.C.textSecondary)
                .padding(.horizontal, 8)
                .frame(height: FX.S.controlSM)
                .background(RoundedRectangle(cornerRadius: FX.R.sm).fill(on ? FX.C.accentSubtle : .clear))
                .overlay(RoundedRectangle(cornerRadius: FX.R.sm).strokeBorder(on ? FX.C.accent : FX.C.borderDefault))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
