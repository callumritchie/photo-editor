import SwiftUI

/// The floating filmstrip dock in Develop (design system: Dock + FilmThumb). Scrolls horizontally
/// and fades its trailing edge so a long strip always says there is more. Selection follows the
/// focused photo without animation (arrow keys are keyboard actions).
struct FilmstripDock: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        HStack(spacing: FX.S.s2) {
            Text("\(state.images.count.formatted()) photos")
                .font(FX.T.value)
                .foregroundStyle(FX.C.textTertiary)
                .fixedSize()
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: FX.S.s2) {
                        ForEach(state.images) { item in
                            FilmThumb(item: item, selected: state.focused == item.id)
                                .id(item.id)
                                .onTapGesture { state.select(item.id) }
                        }
                    }
                    .padding(.vertical, 4)
                }
                .mask(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.92),
                                             .init(color: .clear, location: 1)], startPoint: .leading, endPoint: .trailing))
                // No anchor: scroll only as far as needed, which never overscrolls at the ends.
                .onAppear { if let f = state.focused { proxy.scrollTo(f) } }
                .onChange(of: state.focused) { _, f in if let f { proxy.scrollTo(f) } }
            }
        }
        .padding(.horizontal, FX.S.s3)
        .frame(height: FX.S.dockHeight)
        .fxPanel(radius: FX.R.dock)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Filmstrip")
    }
}

struct FilmThumb: View {
    @EnvironmentObject var state: AppState
    let item: ImageItem
    let selected: Bool
    @State private var image: NSImage?

    var body: some View {
        ZStack {
            if let image {
                Image(nsImage: image).resizable().scaledToFill()
            } else {
                FX.C.surface4
            }
        }
        .frame(width: 90, height: 58)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .opacity(item.flag == "rejected" ? 0.32 : 1)
        .saturation(item.flag == "rejected" ? 0.2 : 1)
        .overlay(alignment: .bottomLeading) {
            HStack(spacing: 3) {
                LabelDot(label: item.label, size: 8)
                if item.stackId != nil && item.stackPosition == 0 { PhotoBadge { Text("\(item.stackSize)") } }
            }
            .padding(4)
        }
        .padding(3)
        .overlay(RoundedRectangle(cornerRadius: FX.R.thumb, style: .continuous)
            .strokeBorder(FX.C.accent, lineWidth: selected ? 2 : 0))
        .contentShape(Rectangle())
        .help(item.displayName)
        .accessibilityLabel(item.displayName)
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
        .task(id: "\(item.id)-\(state.thumbVersion[item.id, default: 0])") { image = await state.thumbnail(item.id) }
    }
}
