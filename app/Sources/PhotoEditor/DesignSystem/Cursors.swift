import AppKit

// On-photo tool cursors (design system: cursors). Drawn white with a dark halo so they read on any photo.

extension NSCursor {
    /// White glyph with a dark halo so it reads on any photo.
    private static func onPhoto(_ size: CGFloat, hotSpot: NSPoint, draw: @escaping (CGContext) -> Void) -> NSCursor {
        let img = NSImage(size: NSSize(width: size, height: size), flipped: true) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.setShadow(offset: .zero, blur: 2, color: NSColor.black.withAlphaComponent(0.9).cgColor)
            ctx.setStrokeColor(NSColor.white.cgColor)
            ctx.setFillColor(NSColor.white.cgColor)
            ctx.setLineWidth(1.5)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            draw(ctx)
            return true
        }
        return NSCursor(image: img, hotSpot: hotSpot)
    }

    /// White-balance picker: an eyedropper whose tip (bottom left) is the sampled point.
    static let fixerEyedropper: NSCursor = onPhoto(24, hotSpot: NSPoint(x: 3, y: 21)) { ctx in
        ctx.move(to: CGPoint(x: 3, y: 21))
        ctx.addLine(to: CGPoint(x: 4, y: 17))
        ctx.addLine(to: CGPoint(x: 14, y: 7))
        ctx.addLine(to: CGPoint(x: 17, y: 10))
        ctx.addLine(to: CGPoint(x: 7, y: 20))
        ctx.closePath()
        ctx.strokePath()
        ctx.move(to: CGPoint(x: 12, y: 5)); ctx.addLine(to: CGPoint(x: 19, y: 12)); ctx.strokePath()
        ctx.fillEllipse(in: CGRect(x: 15, y: 2, width: 7, height: 7))
    }

    /// Targeted adjustment: a ring with up and down arrows ("drag vertically"); the centre is the point.
    static let fixerTarget: NSCursor = onPhoto(28, hotSpot: NSPoint(x: 14, y: 14)) { ctx in
        ctx.strokeEllipse(in: CGRect(x: 9, y: 9, width: 10, height: 10))
        ctx.fillEllipse(in: CGRect(x: 12.75, y: 12.75, width: 2.5, height: 2.5))
        for (tip, base) in [(CGFloat(2), CGFloat(6)), (CGFloat(26), CGFloat(22))] {
            ctx.move(to: CGPoint(x: 14, y: tip))
            ctx.addLine(to: CGPoint(x: 11, y: base))
            ctx.addLine(to: CGPoint(x: 17, y: base))
            ctx.closePath()
            ctx.fillPath()
        }
    }
}
