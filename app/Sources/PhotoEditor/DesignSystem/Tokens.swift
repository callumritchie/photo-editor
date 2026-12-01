import SwiftUI

/// Fixtone design tokens (Floating direction). Names mirror docs/design/tokens.json one to one;
/// change a value there and here together. Views take colours, type, spacing and motion from
/// here only — no raw `Color(...)` or `Color.white.opacity` in view code.
enum FX {
    // MARK: Colour
    enum C {
        /// The flat neutral backdrop: photo surround and the ground glass panels float over.
        static let canvas = Color(hex: 0x161618)
        static let surface1 = Color(hex: 0x141415)
        static let surface2 = Color(hex: 0x1B1B1D)
        static let surface3 = Color(hex: 0x242427)
        static let surface4 = Color(hex: 0x2E2E32)
        static let glassFallback = surface3
        static let glassEdge = Color.white.opacity(0x1C / 255)
        static let glassControl = Color.white.opacity(0x14 / 255)
        static let sliderTrack = Color.white.opacity(0x29 / 255)
        static let sliderThumb = Color.white

        static let borderSubtle = Color.white.opacity(0x12 / 255)
        static let borderDefault = Color.white.opacity(0x1F / 255)
        static let borderStrong = Color.white.opacity(0x3D / 255)

        static let textPrimary = Color(hex: 0xEDEDEF)
        static let textSecondary = Color(hex: 0xA8A8B0)
        static let textTertiary = Color(hex: 0x8E8E96)
        static let textOnAccent = Color(hex: 0x1A0B00)

        static let accent = Color(hex: 0xFF8A2B)
        static let accentHover = Color(hex: 0xFF9E4D)
        static let accentPressed = Color(hex: 0xE87416)
        static let accentSubtle = Color(hex: 0xFF8A2B).opacity(0x29 / 255)
        /// Brand mark only (BrandMark): the small form's unlit half and the three-step tone ramp. Never text.
        static let latent = Color(hex: 0x5A5A62)
        static let toneShadow = Color(hex: 0x3A3A40)
        static let toneMid = Color(hex: 0x8E8E96)
        static let toneLight = Color(hex: 0xC4C4CA)
        /// A value Assist suggests (a light tint of the accent, not a second accent).
        static let suggestion = Color(hex: 0xFFB27A)

        static let success = Color(hex: 0x3DD68C)
        static let warning = Color(hex: 0xF5C044)
        static let danger = Color(hex: 0xFF5A52)
        static let ratingStar = textPrimary

        // Marks drawn over the photo (crop and mask tools). White reads on any photo; black dims behind it.
        static let onPhotoLine = Color.white
        static let onPhotoLineSoft = Color.white.opacity(0xB3 / 255)
        static let onPhotoGuide = Color.white.opacity(0x73 / 255)
        static let onPhotoDim = Color.black.opacity(0x80 / 255)
        static let cropScrim = Color.black.opacity(0x8C / 255)
        static let photoShadow = Color.black.opacity(0x80 / 255)
        /// Not a design token: an invisible fill that makes an empty area receive clicks and drags.
        static let hitTarget = Color.white.opacity(0.001)
        static let scrim = Color.black.opacity(0xA6 / 255)
        /// The sticky bar at the foot of the inspector (Assist's Apply/Discard): a shelf below the glass.
        static let barSunken = Color.black.opacity(0x2E / 255)
        /// Clipping overlay on the photo (data colours, never interface colours). They differ in
        /// lightness as well as hue, so they stay apart without colour vision.
        static let clipHigh = Color(hex: 0xFF3B6B)
        static let clipShadow = Color(hex: 0x3D7BFF)
        /// Channel curves in the tone curve editor (data colours: they name the channel being edited).
        static let curveRed = Color(hex: 0xFF6B6B)
        static let curveGreen = Color(hex: 0x6BD980)
        static let curveBlue = Color(hex: 0x739EFF)

        static func label(_ name: String) -> Color {
            switch name {
            case "red": return Color(hex: 0xE5484D)
            case "yellow": return Color(hex: 0xF2C94C)
            case "green": return Color(hex: 0x46B97A)
            case "blue": return Color(hex: 0x4C8DFF)
            default: return Color(hex: 0xA57CFF)
            }
        }
    }

    // MARK: Type (SF Pro / SF Mono, sizes in points)
    enum T {
        static let display = Font.system(size: 28, weight: .semibold)
        static let title = Font.system(size: 17, weight: .semibold)
        static let section = Font.system(size: 13, weight: .semibold)
        static let body = Font.system(size: 13)
        static let label = Font.system(size: 12, weight: .medium)
        static let caption = Font.system(size: 11)
        static let micro = Font.system(size: 10, weight: .semibold)
        static let value = Font.system(size: 11.5, weight: .medium, design: .monospaced).monospacedDigit()
    }

    // MARK: Spacing, radius, size
    enum S {
        static let s1: CGFloat = 4, s2: CGFloat = 8, s3: CGFloat = 12, s4: CGFloat = 16, s6: CGFloat = 24, s8: CGFloat = 32
        static let panelInset: CGFloat = 12
        static let inspectorWidth: CGFloat = 300
        static let dockHeight: CGFloat = 88
        static let controlMD: CGFloat = 30
        static let controlSM: CGFloat = 22
        static let sliderTrack: CGFloat = 4
        static let sliderThumb: CGFloat = 16
    }
    enum R {
        static let xs: CGFloat = 3, sm: CGFloat = 5, md: CGFloat = 8, lg: CGFloat = 12
        static let thumb: CGFloat = 10, panel: CGFloat = 16, dock: CGFloat = 20
    }

    // MARK: Motion (strong ease-out from the design system; keyboard actions never animate)
    enum M {
        static let easeOut = Animation.timingCurve(0.23, 1, 0.32, 1, duration: 0.25)
        static let quick = Animation.timingCurve(0.23, 1, 0.32, 1, duration: 0.15)
        static let press = Animation.timingCurve(0.23, 1, 0.32, 1, duration: 0.16)
        /// Hover feedback and late-arriving content (tens of times a day: near-imperceptible).
        static let hover = Animation.timingCurve(0.23, 1, 0.32, 1, duration: 0.12)
        /// Toast enter (exit is a plain fade).
        static let enter = Animation.timingCurve(0.23, 1, 0.32, 1, duration: 0.2)
        /// On-photo HUD leaving (it appears instantly on the press).
        static let hudExit = Animation.timingCurve(0.23, 1, 0.32, 1, duration: 0.1)
        /// First-run entrances only (the delight budget).
        static let entrance = Animation.timingCurve(0.23, 1, 0.32, 1, duration: 0.3)
        /// Returns nil (no animation) when Reduce Motion is on.
        static func gated(_ a: Animation, reduce: Bool) -> Animation? { reduce ? nil : a }
    }
}

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255, opacity: opacity)
    }
}

/// Keep the start and the extension of a long file name: "DSC_2026_11_27_wedd…approval.NEF".
func middleTruncated(_ s: String, max: Int = 40) -> String {
    guard s.count > max else { return s }
    let tail = Swift.max(8, max * 35 / 100)
    let head = max - tail - 1
    return String(s.prefix(head)) + "…" + String(s.suffix(tail))
}
