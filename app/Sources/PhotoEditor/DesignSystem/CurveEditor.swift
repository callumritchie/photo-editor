import SwiftUI

/// Point-curve editor (design system: CurveEditor). Press near a point to drag it (the grab offset is
/// kept); press elsewhere to add a point on the curve there and drag it. A press that does not move
/// changes nothing. Double-click a point to remove it (the end points stay). Live updates while
/// dragging, one commit on release. Drags track 1:1 and never animate.
struct CurveEditor: View {
    /// (input, output) pairs on 0...255; empty means a straight line.
    @Binding var points: [[Double]]
    /// Input value under the pointer (targeted tool), drawn as a dashed line.
    var marker: Double? = nil
    /// Point being moved by a targeted drag on the photo.
    var activeIndex: Int? = nil
    /// Colour of the curve and its points (the channel being edited).
    var tint: Color = FX.C.textPrimary
    let onChange: () -> Void
    let onCommit: () -> Void

    @State private var drag: (index: Int, start: CGPoint, inserted: Bool, moved: Bool)?

    private var pts: [[Double]] {
        let p = ToneCurveShape.clean(points)
        return p.count >= 2 ? p : [[0, 0], [255, 255]]
    }

    var body: some View {
        GeometryReader { g in
            let size = g.size
            Canvas { ctx, size in
                let w = size.width, h = size.height
                var grid = Path()
                for k in 1...3 {
                    let x = w * CGFloat(k) / 4, y = h * CGFloat(k) / 4
                    grid.move(to: CGPoint(x: x, y: 0)); grid.addLine(to: CGPoint(x: x, y: h))
                    grid.move(to: CGPoint(x: 0, y: y)); grid.addLine(to: CGPoint(x: w, y: y))
                }
                ctx.stroke(grid, with: .color(FX.C.borderSubtle), lineWidth: 1)
                ctx.stroke(Path { $0.move(to: CGPoint(x: 0, y: h)); $0.addLine(to: CGPoint(x: w, y: 0)) },
                           with: .color(FX.C.borderDefault), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                if let marker {
                    let x = w * CGFloat(marker / 255)
                    ctx.stroke(Path { $0.move(to: CGPoint(x: x, y: 0)); $0.addLine(to: CGPoint(x: x, y: h)) },
                               with: .color(FX.C.textSecondary), style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
                }
                let shape = ToneCurveShape(pts)
                var curve = Path()
                for i in 0...64 {
                    let x = Double(i) / 64 * 255
                    let p = CGPoint(x: w * CGFloat(x / 255), y: h * (1 - CGFloat(min(255, max(0, shape(x))) / 255)))
                    if i == 0 { curve.move(to: p) } else { curve.addLine(to: p) }
                }
                ctx.stroke(curve, with: .color(tint), lineWidth: 1.5)
                for (i, p) in pts.enumerated() {
                    let active = i == activeIndex || i == drag?.index
                    let r: CGFloat = active ? 5 : 3.5
                    let c = view(p, size)
                    let dot = Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
                    ctx.fill(dot, with: .color(active ? FX.C.accent : tint))
                    ctx.stroke(dot, with: .color(FX.C.canvas), lineWidth: 1.5)
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { v in dragChanged(v, size) }
                .onEnded { _ in dragEnded() })
            .simultaneousGesture(SpatialTapGesture(count: 2).onEnded { v in removePoint(near: v.location, size) })
        }
        .aspectRatio(1.5, contentMode: .fit)
        .background(RoundedRectangle(cornerRadius: FX.R.sm).fill(FX.C.surface2))
        .clipShape(RoundedRectangle(cornerRadius: FX.R.sm))
        .help("Drag a point; click the curve to add one; double-click a point to remove it")
        .accessibilityElement()
        .accessibilityLabel("Tone curve")
        .accessibilityValue(points.count >= 2 ? "\(points.count - 2) points" : "Straight")
    }

    private func view(_ p: [Double], _ s: CGSize) -> CGPoint {
        CGPoint(x: s.width * CGFloat(p[0] / 255), y: s.height * (1 - CGFloat(p[1] / 255)))
    }

    private func nearest(_ loc: CGPoint, _ s: CGSize, within r: CGFloat) -> Int? {
        let d = pts.enumerated().map { ($0.offset, hypot(view($0.element, s).x - loc.x, view($0.element, s).y - loc.y)) }
        guard let best = d.min(by: { $0.1 < $1.1 }), best.1 <= r else { return nil }
        return best.0
    }

    private func dragChanged(_ v: DragGesture.Value, _ s: CGSize) {
        guard s.width > 0, s.height > 0 else { return }
        if drag == nil {
            var p = pts
            if let i = nearest(v.startLocation, s, within: 10) {
                drag = (i, CGPoint(x: p[i][0], y: p[i][1]), false, false)
            } else {
                let x = min(254, max(1, (Double(v.startLocation.x / s.width) * 255).rounded()))
                guard !p.contains(where: { abs($0[0] - x) < 2 }) else { return }
                let y = ToneCurveShape(p)(x).rounded()
                p.append([x, y])
                p.sort { $0[0] < $1[0] }
                points = p
                drag = (p.firstIndex { $0[0] == x }!, CGPoint(x: x, y: y), true, false)
            }
        }
        guard var d = drag else { return }
        let moved = abs(v.translation.width) + abs(v.translation.height) > 1
        guard moved || d.moved else { return }
        d.moved = true
        drag = d
        var p = pts
        let i = d.index
        // A point stays between its neighbours; the end points move freely within 0...255.
        let lo = i > 0 ? p[i - 1][0] + 1 : 0, hi = i < p.count - 1 ? p[i + 1][0] - 1 : 255
        p[i][0] = min(hi, max(lo, (d.start.x + Double(v.translation.width / s.width) * 255).rounded()))
        p[i][1] = min(255, max(0, (d.start.y - Double(v.translation.height / s.height) * 255).rounded()))
        points = p
        onChange()
    }

    private func dragEnded() {
        guard let d = drag else { return }
        drag = nil
        if d.moved {
            onCommit()
        } else if d.inserted {
            var p = pts
            p.remove(at: d.index)  // a click that did not move adds nothing
            points = p.count == 2 && p[0] == [0, 0] && p[1] == [255, 255] ? [] : p
            onChange()
        }
    }

    private func removePoint(near loc: CGPoint, _ s: CGSize) {
        guard let i = nearest(loc, s, within: 10), i > 0, i < pts.count - 1 else { return }
        var p = pts
        p.remove(at: i)
        points = p.count == 2 && p[0] == [0, 0] && p[1] == [255, 255] ? [] : p
        onChange()
        onCommit()
    }
}
