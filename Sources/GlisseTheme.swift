import AppKit
import CoreGraphics
import Foundation
import SwiftUI

// MARK: - Canonical Glisse Proposal D Geometry Tokens (MagicSpeak 2026-12-08)

enum GlisseMetrics {
    static let glassGap: CGFloat = 0
    static let modalRadius: CGFloat = 18
    static let cardRadius: CGFloat = 16
    static let subCardRadius: CGFloat = 12
    static let controlRadius: CGFloat = 9
    static let railWidth: CGFloat = 56
    static let topBandHeight: CGFloat = 52
    static let toolbarHeight: CGFloat = 52
    static let scrollBodyTop: CGFloat = 60
    static let railDividerTop: CGFloat = 56
    static let railDividerBottom: CGFloat = 16
    static let railDividerFade: CGFloat = 24
    static let trafficLightX: CGFloat = 18
    static let trafficLightGap: CGFloat = 16
    static let trafficLightFallbackSpan: CGFloat = 60 // Tahoe 3x14 + 2x9
    static let defaultClearance: CGFloat = trafficLightX + trafficLightFallbackSpan - railWidth + trafficLightGap // 38 DIP
    static let splitSidebarWidth: CGFloat = 204
}

// MARK: - Appearance Preference

enum GlisseAppearanceMode: String, CaseIterable, Identifiable {
    case system = ""
    case light = "light"
    case dark = "dark"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "浅色"
        case .dark: return "深色"
        }
    }

    var nsAppearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }

    var swiftUIColorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    static let defaultsKey = "glisseAppearance"

    static func load() -> GlisseAppearanceMode {
        let raw = UserDefaults.standard.string(forKey: defaultsKey) ?? ""
        return GlisseAppearanceMode(rawValue: raw) ?? .system
    }

    func save() {
        UserDefaults.standard.set(rawValue, forKey: Self.defaultsKey)
    }
}

// MARK: - Color Hex Helper

extension Color {
    init(glisseHex: UInt32, alpha: Double = 1.0) {
        let r = Double((glisseHex >> 16) & 0xFF) / 255.0
        let g = Double((glisseHex >> 8) & 0xFF) / 255.0
        let b = Double(glisseHex & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: alpha)
    }

    static func glisseRGBA(_ r: Double, _ g: Double, _ b: Double, _ a: Double) -> Color {
        Color(.sRGB, red: r / 255.0, green: g / 255.0, blue: b / 255.0, opacity: a)
    }
}

// MARK: - Exact MagicSpeak Glisse Palette (theme.go + glisse.go)

struct GlissePalette {
    let dark: Bool
    let highContrast: Bool

    let background: Color
    let surface: Color
    let surfaceHover: Color
    let text: Color
    let textMuted: Color
    let accent: Color
    let accentHover: Color
    let accentPressed: Color
    let danger: Color
    let warning: Color
    let success: Color

    let sidebarBg: Color
    let sidebarBorder: Color
    let mainBg: Color
    let mainOverviewBg: Color
    let cardBg: Color
    let cardHover: Color
    let cardBorder: Color
    let cardHairline: Color
    let cardTopHighlight: Color
    let subBg: Color
    let fieldBg: Color
    let fieldHover: Color
    let pillBg: Color
    let pillBorder: Color
    let activeBg: Color
    let popoverBg: Color
    let popoverBorder: Color
    let dialogBg: Color
    let dialogOverlay: Color
    let railSep: Color
    let rowHover: Color
    let rowActive: Color
    let segTrack: Color
    let segBorder: Color
    let segThumb: Color
    let segHover: Color
    let segHighlight: Color
    let inkSecondary: Color
    let inkMuted: Color
    let accentSoft: Color
    let accentSoftFg: Color
    let mint: Color
    let mintBg: Color
    let mintFg: Color
    let successBg: Color
    let warningBg: Color
    let dangerBg: Color
    let live: Color
    let topRim: Color
    let shadow: Color
    let shadowStrong: Color
    let segThumbShadow: Color

    var hairline: CGFloat { highContrast ? 1.0 : 0.5 }

    init(dark: Bool, highContrast: Bool = false) {
        self.dark = dark
        self.highContrast = highContrast

        if dark {
            background = Color(glisseHex: 0x111110)
            surface = Color(glisseHex: 0x191918)
            surfaceHover = Color(glisseHex: 0x292A2D)
            text = Color(glisseHex: 0xEEEEEC)
            textMuted = highContrast ? Color(glisseHex: 0xD4D4D0) : Color(glisseHex: 0xB5B3AD)
            accent = highContrast ? Color(glisseHex: 0x525AE0) : Color(glisseHex: 0x5C64E4)
            accentHover = highContrast ? Color(glisseHex: 0x464ECE) : Color(glisseHex: 0x525AE0)
            accentPressed = highContrast ? Color(glisseHex: 0x3840BA) : Color(glisseHex: 0x464ECE)
            danger = Color(glisseHex: 0xFF9592)
            warning = Color(glisseHex: 0xFFCA16)
            success = Color(glisseHex: 0x3DD68C)

            let hcLine = Color(glisseHex: 0x8C8C88)
            sidebarBg = highContrast ? Color(glisseHex: 0x1B1C20) : .glisseRGBA(255, 255, 255, 0.042)
            sidebarBorder = highContrast ? hcLine : .glisseRGBA(255, 255, 255, 0.09)
            mainBg = highContrast ? Color(glisseHex: 0x141518) : .glisseRGBA(18, 20, 27, 0.44)
            mainOverviewBg = highContrast ? Color(glisseHex: 0x141518) : .glisseRGBA(22, 24, 30, 0.28)
            cardBg = highContrast ? Color(glisseHex: 0x202126) : .glisseRGBA(255, 255, 255, 0.055)
            cardHover = highContrast ? Color(glisseHex: 0x2A2B31) : .glisseRGBA(255, 255, 255, 0.088)
            cardBorder = highContrast ? hcLine : .glisseRGBA(255, 255, 255, 0.10)
            cardHairline = highContrast ? hcLine : .glisseRGBA(255, 255, 255, 0.08)
            cardTopHighlight = highContrast ? .clear : .glisseRGBA(255, 255, 255, 0.115)
            subBg = highContrast ? Color(glisseHex: 0x1C1D22) : .glisseRGBA(255, 255, 255, 0.04)
            fieldBg = highContrast ? Color(glisseHex: 0x202126) : .glisseRGBA(255, 255, 255, 0.065)
            fieldHover = highContrast ? Color(glisseHex: 0x2A2B31) : .glisseRGBA(255, 255, 255, 0.105)
            pillBg = highContrast ? Color(glisseHex: 0x202126) : .glisseRGBA(30, 34, 46, 0.62)
            pillBorder = highContrast ? hcLine : .glisseRGBA(255, 255, 255, 0.12)
            activeBg = highContrast ? Color(glisseHex: 0x34353C) : .glisseRGBA(255, 255, 255, 0.15)
            popoverBg = highContrast ? Color(glisseHex: 0x202126) : .glisseRGBA(24, 27, 36, 0.72)
            popoverBorder = highContrast ? hcLine : .glisseRGBA(255, 255, 255, 0.16)
            dialogBg = highContrast ? Color(glisseHex: 0x202126) : .glisseRGBA(26, 30, 42, 0.94)
            dialogOverlay = .glisseRGBA(4, 7, 15, 0.56)
            railSep = highContrast ? .glisseRGBA(255, 255, 255, 0.40) : .glisseRGBA(255, 255, 255, 0.09)
            rowHover = highContrast ? .glisseRGBA(255, 255, 255, 0.12) : .glisseRGBA(255, 255, 255, 0.06)
            rowActive = highContrast ? .glisseRGBA(255, 255, 255, 0.20) : .glisseRGBA(255, 255, 255, 0.11)
            segTrack = highContrast ? Color(glisseHex: 0x1C1D22) : .glisseRGBA(255, 255, 255, 0.06)
            segBorder = highContrast ? hcLine : .glisseRGBA(255, 255, 255, 0.10)
            segThumb = highContrast ? Color(glisseHex: 0x3A3B42) : .glisseRGBA(255, 255, 255, 0.16)
            segHover = .glisseRGBA(255, 255, 255, 0.06)
            segHighlight = .glisseRGBA(255, 255, 255, 0.08)
            inkSecondary = highContrast ? text : .glisseRGBA(238, 238, 236, 0.76)
            inkMuted = highContrast ? textMuted : .glisseRGBA(238, 238, 236, 0.56)
            accentSoft = Color(glisseHex: 0x1D2144)
            accentSoftFg = Color(glisseHex: 0xB0B6FF)
            mint = Color(glisseHex: 0x5BE0C2)
            mintBg = .glisseRGBA(91, 224, 194, 0.14)
            mintFg = Color(glisseHex: 0x6EF0D2)
            successBg = Color(glisseHex: 0x132D21)
            warningBg = Color(glisseHex: 0x302008)
            dangerBg = Color(glisseHex: 0x3B1219)
            live = Color(glisseHex: 0xEF4444)
            topRim = highContrast ? .clear : .glisseRGBA(255, 255, 255, 0.125)
            shadow = .glisseRGBA(0, 0, 0, 0.30)
            shadowStrong = .glisseRGBA(0, 0, 0, 0.62)
            segThumbShadow = .glisseRGBA(0, 0, 0, 0.18)
        } else {
            background = Color(glisseHex: 0xFDFDFC)
            surface = Color(glisseHex: 0xFFFFFF)
            surfaceHover = Color(glisseHex: 0xEBECEE)
            text = Color(glisseHex: 0x21201C)
            textMuted = highContrast ? Color(glisseHex: 0x3F3F3C) : Color(glisseHex: 0x63635E)
            accent = Color(glisseHex: 0x525AE0)
            accentHover = Color(glisseHex: 0x434BCE)
            accentPressed = Color(glisseHex: 0x3840BA)
            danger = Color(glisseHex: 0xCE2C31)
            warning = Color(glisseHex: 0xAB6400)
            success = Color(glisseHex: 0x218358)

            let hcLine = Color(glisseHex: 0x6B6B66)
            sidebarBg = highContrast ? Color(glisseHex: 0xF2F3F6) : .glisseRGBA(255, 255, 255, 0.48)
            sidebarBorder = highContrast ? hcLine : .glisseRGBA(255, 255, 255, 0.84)
            mainBg = highContrast ? Color(glisseHex: 0xFBFBFC) : .glisseRGBA(255, 255, 255, 0.34)
            mainOverviewBg = highContrast ? Color(glisseHex: 0xFBFBFC) : .glisseRGBA(255, 255, 255, 0.26)
            cardBg = highContrast ? .white : .glisseRGBA(255, 255, 255, 0.56)
            cardHover = highContrast ? Color(glisseHex: 0xF4F5F7) : .glisseRGBA(255, 255, 255, 0.76)
            cardBorder = highContrast ? hcLine : .glisseRGBA(255, 255, 255, 0.86)
            cardHairline = highContrast ? hcLine : .glisseRGBA(30, 41, 82, 0.08)
            cardTopHighlight = highContrast ? .clear : .glisseRGBA(255, 255, 255, 0.94)
            subBg = highContrast ? Color(glisseHex: 0xF1F2F4) : .glisseRGBA(255, 255, 255, 0.42)
            fieldBg = highContrast ? .white : .glisseRGBA(255, 255, 255, 0.62)
            fieldHover = highContrast ? Color(glisseHex: 0xF4F5F7) : .glisseRGBA(255, 255, 255, 0.84)
            pillBg = highContrast ? .white : .glisseRGBA(255, 255, 255, 0.64)
            pillBorder = highContrast ? hcLine : .glisseRGBA(255, 255, 255, 0.90)
            activeBg = highContrast ? .white : .glisseRGBA(255, 255, 255, 0.88)
            popoverBg = highContrast ? .white : .glisseRGBA(246, 249, 255, 0.72)
            popoverBorder = highContrast ? hcLine : .glisseRGBA(255, 255, 255, 0.94)
            dialogBg = highContrast ? .white : .glisseRGBA(252, 253, 255, 0.94)
            dialogOverlay = .glisseRGBA(18, 24, 42, 0.24)
            railSep = highContrast ? .glisseRGBA(0, 0, 0, 0.40) : .glisseRGBA(33, 32, 28, 0.08)
            rowHover = highContrast ? .glisseRGBA(0, 0, 0, 0.08) : .glisseRGBA(33, 32, 28, 0.045)
            rowActive = highContrast ? .glisseRGBA(0, 0, 0, 0.15) : .glisseRGBA(33, 32, 28, 0.08)
            segTrack = highContrast ? Color(glisseHex: 0xE6E7EA) : .glisseRGBA(255, 255, 255, 0.56)
            segBorder = highContrast ? hcLine : .glisseRGBA(255, 255, 255, 0.88)
            segThumb = highContrast ? .white : .glisseRGBA(255, 255, 255, 0.96)
            segHover = .glisseRGBA(255, 255, 255, 0.44)
            segHighlight = .glisseRGBA(255, 255, 255, 0.95)
            inkSecondary = highContrast ? text : .glisseRGBA(33, 32, 28, 0.72)
            inkMuted = highContrast ? textMuted : .glisseRGBA(33, 32, 28, 0.54)
            accentSoft = Color(glisseHex: 0xEEF0FE)
            accentSoftFg = Color(glisseHex: 0x4349C2)
            mint = Color(glisseHex: 0x1EB59A)
            mintBg = Color(glisseHex: 0xE5F8F4)
            mintFg = Color(glisseHex: 0x117A67)
            successBg = Color(glisseHex: 0xE6F6EB)
            warningBg = Color(glisseHex: 0xFFF7C2)
            dangerBg = Color(glisseHex: 0xFEEBEC)
            live = Color(glisseHex: 0xEF4444)
            topRim = highContrast ? .clear : .glisseRGBA(255, 255, 255, 0.72)
            shadow = .glisseRGBA(30, 41, 82, 0.11)
            shadowStrong = .glisseRGBA(20, 30, 68, 0.22)
            segThumbShadow = .glisseRGBA(30, 41, 82, 0.09)
        }
    }
}

// MARK: - Ambient Aurora Bitmap Renderer (exact port of MagicSpeak glisse.go:renderAmbient)

enum GlisseAmbientCache {
    private struct Glow {
        let cx, cy, rx, ry: Double
        let r, g, b: Double
        let a, stop: Double
    }

    private struct Stop {
        let at: Double
        let r, g, b: Double
    }

    static let lightImage: NSImage = render(dark: false, width: 240, height: 160)
    static let darkImage: NSImage = render(dark: true, width: 240, height: 160)

    static func image(dark: Bool) -> NSImage {
        dark ? darkImage : lightImage
    }

    private static func render(dark: Bool, width: Int, height: Int) -> NSImage {
        let angle: Double = dark ? 155.0 : 150.0
        let stops: [Stop] = dark
            ? [
                Stop(at: 0.0, r: 0x15, g: 0x17, b: 0x1D),
                Stop(at: 0.48, r: 0x18, g: 0x1A, b: 0x22),
                Stop(at: 1.0, r: 0x14, g: 0x18, b: 0x1F),
            ]
            : [
                Stop(at: 0.0, r: 0xE9, g: 0xF0, b: 0xFB),
                Stop(at: 0.48, r: 0xED, g: 0xF1, b: 0xFA),
                Stop(at: 1.0, r: 0xE4, g: 0xF2, b: 0xFA),
            ]

        let glows: [Glow] = dark
            ? [
                Glow(cx: 0.10, cy: 0.08, rx: 0.54, ry: 0.48, r: 114, g: 142, b: 222, a: 0.14, stop: 0.68),
                Glow(cx: 0.90, cy: 0.14, rx: 0.48, ry: 0.46, r: 138, g: 128, b: 218, a: 0.11, stop: 0.66),
                Glow(cx: 0.44, cy: 0.46, rx: 0.52, ry: 0.46, r: 124, g: 148, b: 214, a: 0.06, stop: 0.66),
                Glow(cx: 0.80, cy: 0.92, rx: 0.56, ry: 0.52, r: 82, g: 174, b: 206, a: 0.11, stop: 0.68),
                Glow(cx: 0.16, cy: 0.88, rx: 0.48, ry: 0.44, r: 120, g: 140, b: 204, a: 0.07, stop: 0.64),
            ]
            : [
                Glow(cx: 0.10, cy: 0.08, rx: 0.54, ry: 0.48, r: 92, g: 142, b: 248, a: 0.23, stop: 0.68),
                Glow(cx: 0.90, cy: 0.14, rx: 0.48, ry: 0.46, r: 128, g: 138, b: 244, a: 0.17, stop: 0.66),
                Glow(cx: 0.44, cy: 0.46, rx: 0.52, ry: 0.46, r: 116, g: 156, b: 248, a: 0.13, stop: 0.66),
                Glow(cx: 0.76, cy: 0.52, rx: 0.46, ry: 0.44, r: 64, g: 194, b: 246, a: 0.14, stop: 0.64),
                Glow(cx: 0.78, cy: 0.92, rx: 0.56, ry: 0.52, r: 56, g: 189, b: 248, a: 0.19, stop: 0.68),
                Glow(cx: 0.18, cy: 0.86, rx: 0.48, ry: 0.44, r: 210, g: 176, b: 224, a: 0.055, stop: 0.64),
            ]

        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        let fw = Double(width)
        let fh = Double(height)
        let rad = angle * Double.pi / 180.0
        let dx = sin(rad)
        let dy = -cos(rad)
        let length = abs(fw * dx) + abs(fh * dy)

        func gradientAt(_ rawT: Double) -> (Double, Double, Double) {
            let t = min(max(rawT, 0), 1)
            for i in 1..<stops.count {
                let a = stops[i - 1]
                let b = stops[i]
                if t <= b.at {
                    let f = b.at > a.at ? (t - a.at) / (b.at - a.at) : 0
                    return (
                        (a.r + (b.r - a.r) * f) / 255.0,
                        (a.g + (b.g - a.g) * f) / 255.0,
                        (a.b + (b.b - a.b) * f) / 255.0
                    )
                }
            }
            let last = stops[stops.count - 1]
            return (last.r / 255.0, last.g / 255.0, last.b / 255.0)
        }

        for y in 0..<height {
            for x in 0..<width {
                let px = Double(x) + 0.5
                let py = Double(y) + 0.5
                let t = ((px - fw / 2.0) * dx + (py - fh / 2.0) * dy) / length + 0.5
                var (cr, cg, cb) = gradientAt(t)
                for gl in glows.reversed() {
                    let ex = (px / fw - gl.cx) / gl.rx
                    let ey = (py / fh - gl.cy) / gl.ry
                    let d = hypot(ex, ey)
                    if d >= gl.stop { continue }
                    let a = gl.a * (1.0 - d / gl.stop)
                    cr += (gl.r / 255.0 - cr) * a
                    cg += (gl.g / 255.0 - cg) * a
                    cb += (gl.b / 255.0 - cb) * a
                }
                let offset = (y * width + x) * 4
                pixels[offset] = UInt8(min(max(cr, 0), 1) * 255.0 + 0.5)
                pixels[offset + 1] = UInt8(min(max(cg, 0), 1) * 255.0 + 0.5)
                pixels[offset + 2] = UInt8(min(max(cb, 0), 1) * 255.0 + 0.5)
                pixels[offset + 3] = 255
            }
        }

        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
        let data = Data(pixels)
        guard let provider = CGDataProvider(data: data as CFData),
              let cg = CGImage(
                width: width,
                height: height,
                bitsPerComponent: 8,
                bitsPerPixel: 32,
                bytesPerRow: width * 4,
                space: colorSpace,
                bitmapInfo: bitmapInfo,
                provider: provider,
                decode: nil,
                shouldInterpolate: true,
                intent: .defaultIntent
              ) else {
            return NSImage(size: NSSize(width: width, height: height))
        }
        return NSImage(cgImage: cg, size: NSSize(width: width, height: height))
    }
}

// MARK: - Native Traffic Lights Positioning & Continuous Frame Pin (Tahoe 14 DIP / Sequoia 12 DIP)

enum GlisseTrafficLights {
    /// Repositions the three native NSWindow standard buttons so close starts at `x`
    /// (18 DIP) and all three center vertically inside `bandHeight` (52 DIP -> midY = 26 DIP).
    /// Also stretches NSTitlebarView itself to `bandHeight` so AppKit never clips or offsets buttons.
    @discardableResult
    static func layout(
        window: NSWindow,
        x: CGFloat = GlisseMetrics.trafficLightX,
        bandHeight: CGFloat = GlisseMetrics.topBandHeight
    ) -> CGFloat {
        if window.styleMask.contains(.fullScreen) {
            return 20
        }
        guard let closeBtn = window.standardWindowButton(.closeButton),
              let miniBtn = window.standardWindowButton(.miniaturizeButton),
              let titlebarView = closeBtn.superview,
              let container = titlebarView.superview else {
            return GlisseMetrics.defaultClearance
        }

        let cFrame = closeBtn.frame
        let mFrame = miniBtn.frame
        let rawStep = mFrame.origin.x - cFrame.origin.x
        let step: CGFloat = rawStep > 10 ? rawStep : (cFrame.size.height >= 13.5 ? 23.0 : 20.0)
        guard cFrame.size.height > 0 else {
            return GlisseMetrics.defaultClearance
        }

        let targetContY = window.frame.size.height - bandHeight
        var cf = container.frame
        if abs(cf.size.height - bandHeight) > 0.25 || abs(cf.origin.y - targetContY) > 0.25 {
            cf.size.height = bandHeight
            cf.origin.y = targetContY
            container.frame = cf
        }

        var tbf = titlebarView.frame
        if abs(tbf.size.height - bandHeight) > 0.25 || abs(tbf.origin.y) > 0.25 {
            tbf.origin.y = 0
            tbf.size.height = bandHeight
            titlebarView.frame = tbf
        }

        // Exact vertical midpoint y = bandHeight / 2 (26.0 DIP from top of window).
        let btnY = round(max(0, (bandHeight - cFrame.size.height) / 2.0))
        let types: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
        for (idx, type) in types.enumerated() {
            guard let btn = window.standardWindowButton(type) else { continue }
            let target = NSPoint(x: x + CGFloat(idx) * step, y: btnY)
            if abs(btn.frame.origin.x - target.x) > 0.25 || abs(btn.frame.origin.y - target.y) > 0.25 {
                btn.setFrameOrigin(target)
            }
        }

        let span = step * 2.0 + cFrame.size.width
        let clearance = x + span - GlisseMetrics.railWidth + GlisseMetrics.trafficLightGap
        return max(20, ceil(clearance))
    }
}

/// Continuously locks native traffic lights against AppKit `_tileTitlebarAndRedisplay:` resets
/// that occur during hover, SwiftUI state updates, window moves, or menu popups on macOS 26/27.
final class GlisseTrafficLightPin {
    private weak var window: NSWindow?
    private var observers: [NSObjectProtocol] = []
    private var isAdjusting = false
    private let onClearanceChanged: (CGFloat) -> Void

    init(window: NSWindow, onClearanceChanged: @escaping (CGFloat) -> Void) {
        self.window = window
        self.onClearanceChanged = onClearanceChanged
        installObservers()
        apply()
    }

    deinit {
        for obs in observers {
            NotificationCenter.default.removeObserver(obs)
        }
    }

    func apply() {
        guard !isAdjusting, let win = window else { return }
        isAdjusting = true
        let clearance = GlisseTrafficLights.layout(window: win)
        isAdjusting = false
        onClearanceChanged(clearance)
    }

    private func installObservers() {
        guard let win = window else { return }
        let nc = NotificationCenter.default
        if let closeBtn = win.standardWindowButton(.closeButton),
           let titlebarView = closeBtn.superview,
           let container = titlebarView.superview {
            for targetView in [container, titlebarView, closeBtn] {
                targetView.postsFrameChangedNotifications = true
                let token = nc.addObserver(
                    forName: NSView.frameDidChangeNotification,
                    object: targetView,
                    queue: .main
                ) { [weak self] _ in
                    self?.apply()
                }
                observers.append(token)
            }
        }
        let winEvents: [Notification.Name] = [
            NSWindow.didBecomeKeyNotification,
            NSWindow.didResignKeyNotification,
            NSWindow.didResizeNotification,
            NSWindow.didMoveNotification,
            NSWindow.didEndLiveResizeNotification,
            NSWindow.didExitFullScreenNotification,
            NSWindow.didChangeScreenNotification,
            NSWindow.didUpdateNotification,
        ]
        for name in winEvents {
            let token = nc.addObserver(forName: name, object: win, queue: .main) { [weak self] _ in
                self?.apply()
            }
            observers.append(token)
        }
    }
}

// MARK: - Shared Glisse Surfaces & Controls

struct GlisseAuroraBackground: View {
    let palette: GlissePalette
    var showTopRim: Bool = true

    var body: some View {
        ZStack(alignment: .top) {
            if palette.highContrast {
                (palette.dark ? Color(glisseHex: 0x0F1013) : Color(glisseHex: 0xE9EBEF))
            } else {
                Image(nsImage: GlisseAmbientCache.image(dark: palette.dark))
                    .resizable()
                    .interpolation(.high)
            }
            if showTopRim && !palette.highContrast {
                Rectangle()
                    .fill(palette.topRim)
                    .frame(height: 0.5)
            }
        }
        .ignoresSafeArea()
    }
}

struct GlisseFadedRailDivider: View {
    let palette: GlissePalette

    var body: some View {
        GeometryReader { geo in
            if palette.highContrast {
                Rectangle()
                    .fill(palette.railSep)
                    .frame(width: 1, height: max(0, geo.size.height - GlisseMetrics.topBandHeight))
                    .offset(x: geo.size.width - 1, y: GlisseMetrics.topBandHeight)
            } else {
                let top = GlisseMetrics.railDividerTop
                let bot = max(top, geo.size.height - GlisseMetrics.railDividerBottom)
                let span = bot - top
                let fade = span > 0 ? min(GlisseMetrics.railDividerFade / span, 0.45) : 0
                Rectangle()
                    .fill(
                        LinearGradient(
                            stops: [
                                .init(color: .clear, location: 0),
                                .init(color: palette.railSep, location: fade),
                                .init(color: palette.railSep, location: max(fade, 1 - fade)),
                                .init(color: .clear, location: 1),
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(width: 0.5, height: max(0, span))
                    .offset(x: geo.size.width - 0.5, y: top)
            }
        }
        .allowsHitTesting(false)
    }
}

struct GlisseCardSurface: ViewModifier {
    let palette: GlissePalette
    var radius: CGFloat = GlisseMetrics.cardRadius
    var elevated: Bool = true
    var hovered: Bool = false

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background(
                ZStack {
                    shape.fill(hovered ? palette.cardHover : palette.cardBg)
                    if !palette.highContrast {
                        // Subtle top inner specular highlight matching applyGlassSurface
                        shape
                            .stroke(
                                LinearGradient(
                                    colors: [palette.cardTopHighlight, .clear],
                                    startPoint: .top,
                                    endPoint: UnitPoint(x: 0.5, y: 0.22)
                                ),
                                lineWidth: 1.0
                            )
                            .clipShape(shape)
                    }
                }
            )
            .overlay(shape.stroke(palette.cardBorder, lineWidth: palette.hairline))
            .overlay(
                shape.stroke(palette.highContrast ? .clear : palette.cardHairline, lineWidth: 0.5)
            )
            .shadow(
                color: (elevated && !palette.highContrast) ? palette.shadow.opacity(palette.dark ? 0.85 : 0.72) : .clear,
                radius: elevated ? (palette.dark ? 14 : 12) : 0,
                x: 0,
                y: elevated ? 6 : 0
            )
    }
}

extension View {
    func glisseCard(_ palette: GlissePalette, radius: CGFloat = GlisseMetrics.cardRadius, elevated: Bool = true, hovered: Bool = false) -> some View {
        modifier(GlisseCardSurface(palette: palette, radius: radius, elevated: elevated, hovered: hovered))
    }

    func glisseSubCard(_ palette: GlissePalette, radius: CGFloat = GlisseMetrics.subCardRadius) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return self
            .background(shape.fill(palette.subBg))
            .overlay(shape.stroke(palette.cardHairline, lineWidth: palette.hairline))
    }

    func glissePill(_ palette: GlissePalette, height: CGFloat = 36, padX: CGFloat = 12) -> some View {
        self
            .frame(height: height)
            .padding(.horizontal, padX)
            .background(
                ZStack {
                    Capsule().fill(palette.pillBg)
                    if !palette.highContrast {
                        Capsule()
                            .stroke(
                                LinearGradient(
                                    colors: [palette.segHighlight, .clear],
                                    startPoint: .top,
                                    endPoint: .center
                                ),
                                lineWidth: 0.85
                            )
                            .clipShape(Capsule())
                    }
                }
            )
            .overlay(Capsule().stroke(palette.pillBorder, lineWidth: palette.hairline))
            .overlay(Capsule().stroke(palette.highContrast ? .clear : palette.cardHairline, lineWidth: 0.5))
            .shadow(
                color: palette.highContrast ? .clear : palette.shadow.opacity(0.62),
                radius: 8,
                x: 0,
                y: 3
            )
    }
}

// MARK: - Window Drag Region (for hidden-titlebar top band & empty spaces)

struct WindowDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        DraggableNSView()
    }
    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class DraggableNSView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }
        override func mouseDown(with event: NSEvent) {
            window?.performDrag(with: event)
        }
    }
}

// MARK: - Gliding Capsule Segmented Control (glisse_segmented.go)

struct GlisseSegmentedOption<T: Hashable>: Identifiable {
    let value: T
    let title: String
    var id: T { value }
}

struct GlisseSegmentedControl<T: Hashable>: View {
    let palette: GlissePalette
    @Binding var selection: T
    let options: [GlisseSegmentedOption<T>]
    var flushInPill: Bool = false
    var compact: Bool = false

    @Namespace private var thumbNS
    @State private var hoveredValue: T?

    var body: some View {
        let trackH: CGFloat = flushInPill ? 28 : (compact ? 28 : 32)
        let padX: CGFloat = flushInPill ? 12 : (compact ? 10 : 13)
        let fontSize: CGFloat = flushInPill || compact ? 12 : 12.5

        HStack(spacing: 2) {
            ForEach(options) { opt in
                let isSelected = selection == opt.value
                let isHovered = hoveredValue == opt.value && !isSelected
                Button {
                    withAnimation(.spring(response: 0.26, dampingFraction: 0.84)) {
                        selection = opt.value
                    }
                } label: {
                    Text(opt.title)
                        .font(.system(size: fontSize, weight: isSelected ? .medium : .regular))
                        .foregroundStyle(isSelected ? palette.text : (isHovered ? palette.text : palette.inkMuted))
                        .lineLimit(1)
                        .padding(.horizontal, padX)
                        .frame(height: flushInPill ? 28 : trackH - 4)
                        .background {
                            if isSelected {
                                Capsule()
                                    .fill(palette.segThumb)
                                    .overlay(
                                        Capsule().stroke(
                                            palette.highContrast ? palette.segBorder : palette.segHighlight.opacity(palette.dark ? 0.55 : 0.9),
                                            lineWidth: palette.hairline
                                        )
                                    )
                                    .shadow(color: palette.highContrast ? .clear : palette.segThumbShadow, radius: 4, x: 0, y: 1.5)
                                    .matchedGeometryEffect(id: "segThumb", in: thumbNS)
                            } else if isHovered {
                                Capsule().fill(palette.segHover)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .onHover { inside in
                    hoveredValue = inside ? opt.value : (hoveredValue == opt.value ? nil : hoveredValue)
                }
            }
        }
        .padding(flushInPill ? 0 : 2)
        .frame(height: trackH)
        .background {
            if !flushInPill {
                Capsule()
                    .fill(palette.segTrack)
                    .overlay(Capsule().stroke(palette.segBorder, lineWidth: palette.hairline))
            }
        }
    }
}

// MARK: - Tactile Glisse Switch (zero focus-ring bugs, MagicSpeak indigo)

struct GlisseSwitch: View {
    let palette: GlissePalette
    @Binding var isOn: Bool
    var disabled: Bool = false
    var compact: Bool = false

    @State private var isHovered = false

    var body: some View {
        let w: CGFloat = compact ? 30 : 36
        let h: CGFloat = compact ? 17 : 20
        let knob: CGFloat = h - 4
        let trackColor: Color = {
            if isOn {
                return isHovered ? palette.accentHover : palette.accent
            }
            return palette.dark
                ? Color.white.opacity(isHovered ? 0.18 : 0.13)
                : Color.black.opacity(isHovered ? 0.15 : 0.11)
        }()

        Button {
            guard !disabled else { return }
            withAnimation(.spring(response: 0.22, dampingFraction: 0.80)) {
                isOn.toggle()
            }
        } label: {
            ZStack(alignment: isOn ? .trailing : .leading) {
                Capsule()
                    .fill(trackColor)
                    .overlay(
                        Capsule().stroke(
                            isOn ? Color.white.opacity(palette.dark ? 0.14 : 0.22) : palette.cardHairline,
                            lineWidth: 0.5
                        )
                    )
                Circle()
                    .fill(Color.white)
                    .shadow(color: Color.black.opacity(isOn ? 0.22 : 0.16), radius: 1.8, x: 0, y: 1)
                    .frame(width: knob, height: knob)
                    .padding(2)
            }
            .frame(width: w, height: h)
            .opacity(disabled ? 0.42 : 1.0)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .onHover { isHovered = $0 }
    }
}

// MARK: - Luminous Indigo Primary Pill Button (matching MagicSpeak 开始记录 / 登录)

struct GlissePrimaryPillButton: View {
    let palette: GlissePalette
    let title: String
    var systemImage: String? = nil
    var dotColor: Color? = nil
    var tintOverride: Color? = nil
    var height: CGFloat = 34
    var padX: CGFloat = 14
    var fontSize: CGFloat = 12.5
    var disabled: Bool = false
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        let base = tintOverride ?? palette.accent
        let fill = isHovered && !disabled ? (tintOverride?.opacity(0.88) ?? palette.accentHover) : base

        Button(action: action) {
            HStack(spacing: 6) {
                if let dot = dotColor {
                    Circle()
                        .fill(dot)
                        .frame(width: 6.5, height: 6.5)
                } else if let icon = systemImage {
                    Image(systemName: icon)
                        .font(.system(size: fontSize - 1, weight: .semibold))
                }
                Text(title)
                    .font(.system(size: fontSize, weight: .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, padX)
            .frame(height: height)
            .background(
                ZStack {
                    Capsule().fill(fill)
                    if !palette.highContrast && !disabled {
                        Capsule()
                            .stroke(
                                LinearGradient(
                                    colors: [Color.white.opacity(0.32), .clear],
                                    startPoint: .top,
                                    endPoint: .center
                                ),
                                lineWidth: 0.75
                            )
                            .clipShape(Capsule())
                    }
                }
            )
            .shadow(
                color: (!palette.highContrast && !disabled) ? fill.opacity(0.38) : .clear,
                radius: 7,
                x: 0,
                y: 2.5
            )
            .opacity(disabled ? 0.45 : 1.0)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .onHover { isHovered = $0 }
    }
}

// MARK: - Neutral Glass Button & Round Ghost Icon Button

struct GlisseGlassButton: View {
    let palette: GlissePalette
    let title: String
    var systemImage: String? = nil
    var trailingImage: String? = nil
    var height: CGFloat = 30
    var padX: CGFloat = 12
    var fontSize: CGFloat = 12
    var capsule: Bool = true
    var highlighted: Bool = false
    var destructive: Bool = false
    var disabled: Bool = false
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        let fg: Color = {
            if disabled { return palette.inkMuted.opacity(0.55) }
            if destructive { return palette.danger }
            if highlighted { return palette.accentSoftFg }
            return palette.text
        }()
        let bg: Color = {
            if highlighted { return palette.accentSoft }
            if destructive && isHovered { return palette.dangerBg }
            return isHovered && !disabled ? palette.fieldHover : palette.fieldBg
        }()
        let radius: CGFloat = capsule ? height / 2 : GlisseMetrics.controlRadius

        Button(action: action) {
            HStack(spacing: 5) {
                if let icon = systemImage {
                    Image(systemName: icon)
                        .font(.system(size: fontSize - 1, weight: .medium))
                }
                Text(title)
                    .font(.system(size: fontSize, weight: .medium))
                    .lineLimit(1)
                if let trail = trailingImage {
                    Image(systemName: trail)
                        .font(.system(size: fontSize - 2.5, weight: .semibold))
                        .foregroundStyle(palette.inkMuted)
                }
            }
            .foregroundStyle(fg)
            .padding(.horizontal, padX)
            .frame(height: height)
            .background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(bg))
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .stroke(highlighted ? palette.accent.opacity(0.42) : palette.cardHairline, lineWidth: palette.hairline)
            )
            .contentShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .onHover { isHovered = $0 }
    }
}

struct GlisseIconButton: View {
    let palette: GlissePalette
    let systemImage: String
    var helpText: String = ""
    var size: CGFloat = 28
    var iconSize: CGFloat = 13
    var active: Bool = false
    var bordered: Bool = false
    var disabled: Bool = false
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        let bg: Color = {
            if disabled { return bordered ? palette.fieldBg.opacity(0.5) : .clear }
            if active { return palette.activeBg }
            if isHovered { return bordered ? palette.fieldHover : palette.rowHover }
            return bordered ? palette.fieldBg : .clear
        }()
        let fg: Color = {
            if disabled { return palette.inkMuted.opacity(0.45) }
            return (active || isHovered) ? palette.text : palette.inkMuted
        }()

        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: iconSize, weight: .medium))
                .foregroundStyle(fg)
                .frame(width: size, height: size)
                .background(Circle().fill(bg))
                .overlay(
                    Circle().stroke(bordered ? palette.cardHairline : .clear, lineWidth: palette.hairline)
                )
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .help(helpText)
        .onHover { isHovered = $0 }
    }
}

// MARK: - Sculpted Apple-Style Physical Keycap (exact port of glisseKeycap)

enum GlisseKeycapTone {
    case normal
    case live
    case solidAccent
}

struct GlisseKeycap: View {
    let palette: GlissePalette
    let text: String
    var tone: GlisseKeycapTone = .normal
    var fontSize: CGFloat = 10.2
    var height: CGFloat = 20

    var body: some View {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        let isFn = trimmed.lowercased() == "fn"
        let shape = RoundedRectangle(cornerRadius: 5.5, style: .continuous)

        let fg: Color = {
            switch tone {
            case .solidAccent: return .white
            case .live: return palette.accentSoftFg
            case .normal: return palette.dark ? palette.inkSecondary : .glisseRGBA(33, 32, 28, 0.72)
            }
        }()

        let border: Color = {
            switch tone {
            case .solidAccent: return Color.white.opacity(0.22)
            case .live: return palette.accent.opacity(0.42)
            case .normal: return palette.dark ? .glisseRGBA(255, 255, 255, 0.14) : .glisseRGBA(33, 32, 28, 0.14)
            }
        }()

        let lip: Color = palette.dark ? .glisseRGBA(0, 0, 0, 0.55) : .glisseRGBA(33, 32, 28, 0.13)
        let topHi: Color = palette.dark ? .glisseRGBA(255, 255, 255, 0.16) : .glisseRGBA(255, 255, 255, 0.92)

        HStack(spacing: 3) {
            if isFn {
                Image(systemName: "globe")
                    .font(.system(size: fontSize - 0.8, weight: .semibold))
            }
            Text(trimmed)
                .font(.system(size: fontSize, weight: .semibold, design: .monospaced))
                .lineLimit(1)
        }
        .foregroundStyle(fg)
        .padding(.horizontal, 6)
        .frame(minWidth: 20, minHeight: height, maxHeight: height)
        .background {
            if tone == .solidAccent {
                shape.fill(palette.accent)
            } else if palette.highContrast {
                shape.fill(palette.fieldBg)
            } else {
                shape.fill(
                    LinearGradient(
                        colors: palette.dark
                            ? [.glisseRGBA(255, 255, 255, 0.12), .glisseRGBA(255, 255, 255, 0.055)]
                            : [Color.white, Color(glisseHex: 0xF2F3F8)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
            }
        }
        .overlay {
            if !palette.highContrast {
                shape
                    .stroke(
                        LinearGradient(colors: [topHi, .clear], startPoint: .top, endPoint: .center),
                        lineWidth: 0.6
                    )
                    .clipShape(shape)
            }
        }
        .overlay(shape.stroke(border, lineWidth: palette.hairline))
        .shadow(color: palette.highContrast ? .clear : lip, radius: 0, x: 0, y: 1)
        .fixedSize()
    }
}

// MARK: - Semantic Status Badge & Pulsing Live Dot

struct GlisseBadge: View {
    let text: String
    let background: Color
    let foreground: Color
    var border: Color = .clear
    var systemImage: String? = nil
    var dotColor: Color? = nil
    var height: CGFloat = 22

    var body: some View {
        HStack(spacing: 5) {
            if let dot = dotColor {
                Circle().fill(dot).frame(width: 6, height: 6)
            } else if let icon = systemImage {
                Image(systemName: icon).font(.system(size: 10, weight: .semibold))
            }
            Text(text)
                .font(.system(size: 11, weight: .medium))
                .lineLimit(1)
        }
        .foregroundStyle(foreground)
        .padding(.horizontal, 8.5)
        .frame(height: height)
        .background(Capsule().fill(background))
        .overlay(Capsule().stroke(border, lineWidth: 0.5))
        .fixedSize()
    }
}

struct GlisseLiveDot: View {
    let color: Color
    var size: CGFloat = 6.5
    var pulse: Bool = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var breathing = false

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: size, height: size)
            .opacity(pulse && !reduceMotion && breathing ? 0.42 : 1.0)
            .scaleEffect(pulse && !reduceMotion && breathing ? 0.80 : 1.0)
            .onAppear { startPulseIfNeeded() }
            .onChange(of: pulse) { _, _ in startPulseIfNeeded() }
    }

    private func startPulseIfNeeded() {
        if pulse && !reduceMotion {
            withAnimation(.easeInOut(duration: 0.75).repeatForever(autoreverses: true)) {
                breathing = true
            }
        } else {
            withAnimation(.easeOut(duration: 0.15)) {
                breathing = false
            }
        }
    }
}

// MARK: - Native Backdrop Blur Helper

struct GlisseVisualEffectBlur: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .popover
    var blendingMode: NSVisualEffectView.BlendingMode = .behindWindow
    var cornerRadius: CGFloat = 14
    var dark: Bool

    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.state = .active
        v.wantsLayer = true
        v.layer?.cornerRadius = cornerRadius
        v.layer?.masksToBounds = true
        updateNSView(v, context: context)
        return v
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
        nsView.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        nsView.layer?.cornerRadius = cornerRadius
    }
}

// MARK: - MagicSpeak Standard Glisse Glass Dropdown Panel (exact port of select.go & dictionary.go)

enum GlisseMenuEntry: Identifiable {
    case item(
        id: String = UUID().uuidString,
        title: String,
        systemImage: String? = nil,
        checked: Bool = false,
        disabled: Bool = false,
        destructive: Bool = false,
        action: () -> Void
    )
    case separator(id: String = UUID().uuidString)

    var id: String {
        switch self {
        case let .item(id, _, _, _, _, _, _): return id
        case let .separator(id): return id
        }
    }

    var isSelectable: Bool {
        switch self {
        case let .item(_, _, _, _, disabled, _, _): return !disabled
        case .separator: return false
        }
    }

    var isChecked: Bool {
        switch self {
        case let .item(_, _, _, checked, _, _, _): return checked
        case .separator: return false
        }
    }
}

enum GlisseDropdownStyle {
    case select  // MagicSpeak select.go: 34-36 DIP rows, trailing indigo checkmark
    case action  // MagicSpeak dictionary.go ··· popover: 32 DIP rows, leading icon
}

/// Manages a single active frosted floating glass panel at a time (anchored as a child window
/// so it floats cleanly above scroll views, cards, and bottom window bounds without clipping).
final class GlisseDropdownCoordinator {
    static let shared = GlisseDropdownCoordinator()

    private var activePanel: NSPanel?
    private weak var activeParent: NSWindow?
    private weak var activeOwner: AnyObject?
    private var localMouseMonitor: Any?
    private var globalMouseMonitor: Any?
    private var localKeyMonitor: Any?
    private var windowObservers: [NSObjectProtocol] = []
    private var onDismissCallback: (() -> Void)?

    func isOpen(for owner: AnyObject) -> Bool {
        activePanel != nil && activeOwner === owner
    }

    func dismiss() {
        if let m = localMouseMonitor { NSEvent.removeMonitor(m); localMouseMonitor = nil }
        if let m = globalMouseMonitor { NSEvent.removeMonitor(m); globalMouseMonitor = nil }
        if let m = localKeyMonitor { NSEvent.removeMonitor(m); localKeyMonitor = nil }
        for obs in windowObservers { NotificationCenter.default.removeObserver(obs) }
        windowObservers.removeAll()

        if let panel = activePanel {
            activeParent?.removeChildWindow(panel)
            panel.orderOut(nil)
            activePanel = nil
        }
        activeParent = nil
        activeOwner = nil
        let cb = onDismissCallback
        onDismissCallback = nil
        cb?()
    }

    func toggle(
        owner: AnyObject,
        anchorView: NSView,
        palette: GlissePalette,
        entries: [GlisseMenuEntry],
        style: GlisseDropdownStyle,
        minWidth: CGFloat,
        maxHeight: CGFloat,
        alignTrailing: Bool,
        onDismiss: @escaping () -> Void
    ) {
        if isOpen(for: owner) {
            dismiss()
            return
        }
        dismiss()

        guard let parentWindow = anchorView.window else { return }
        let rectInWin = anchorView.convert(anchorView.bounds, to: nil)
        let anchorScreen = parentWindow.convertToScreen(rectInWin)

        let panelWidth = max(160, max(anchorScreen.width, minWidth))
        let rowH: CGFloat = (style == .action) ? 32 : 34
        let sepH: CGFloat = 9
        let contentInnerH = entries.reduce(CGFloat(0)) { acc, item in
            switch item {
            case .item: return acc + rowH + 1
            case .separator: return acc + sepH
            }
        }
        let bodyH = min(maxHeight, max(rowH, contentInnerH))
        let needsScroll = contentInnerH > maxHeight + 1
        let cardH = bodyH + 10 // 5 DIP top + 5 DIP bottom padding (select.go:130)

        // Reserve transparent shadow apron around the frosted glass card so our layered drop shadow never clips.
        let padX: CGFloat = 24
        let padTop: CGFloat = 10
        let padBottom: CGFloat = 34
        let totalW = panelWidth + padX * 2
        let totalH = cardH + padTop + padBottom

        let screenFrame = (parentWindow.screen ?? NSScreen.main)?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1920, height: 1080)

        var cardX = alignTrailing ? (anchorScreen.maxX - panelWidth) : anchorScreen.minX
        cardX = min(max(cardX, screenFrame.minX + 8), screenFrame.maxX - panelWidth - 8)

        let gap: CGFloat = 6 // exact Margin(6, 0, 0, 0) from select.go:130
        var cardTopY = anchorScreen.minY - gap
        var cardBottomY = cardTopY - cardH
        if cardBottomY < screenFrame.minY + 10 {
            // Flip upward above the trigger if there's more room above
            let flippedBottom = anchorScreen.maxY + gap
            if flippedBottom + cardH <= screenFrame.maxY - 10 {
                cardBottomY = flippedBottom
                cardTopY = flippedBottom + cardH
            } else {
                cardBottomY = max(screenFrame.minY + 10, cardBottomY)
            }
        }

        let panelFrame = NSRect(
            x: round(cardX - padX),
            y: round(cardBottomY - padBottom),
            width: ceil(totalW),
            height: ceil(totalH)
        )

        let state = GlisseDropdownState(entries: entries)
        let contentView = GlisseDropdownPanelView(
            palette: palette,
            entries: entries,
            style: style,
            width: panelWidth,
            bodyHeight: bodyH,
            rowHeight: rowH,
            needsScroll: needsScroll,
            padX: padX,
            padTop: padTop,
            padBottom: padBottom,
            state: state,
            onSelect: { [weak self] action in
                self?.dismiss()
                action()
            }
        )

        let hosting = NSHostingController(rootView: contentView)
        hosting.view.wantsLayer = true
        hosting.view.layer?.backgroundColor = NSColor.clear.cgColor

        let panel = NSPanel(
            contentRect: panelFrame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = parentWindow.level == .statusBar ? .popUpMenu : NSWindow.Level(rawValue: parentWindow.level.rawValue + 2)
        panel.collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = NSApp.isActive
        panel.isMovable = false
        panel.appearance = NSAppearance(named: palette.dark ? .darkAqua : .aqua)
        panel.contentViewController = hosting
        panel.setFrame(panelFrame, display: true)

        activePanel = panel
        activeParent = parentWindow
        activeOwner = owner
        onDismissCallback = onDismiss

        parentWindow.addChildWindow(panel, ordered: .above)
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            panel.alphaValue = 1.0
            panel.orderFront(nil)
        } else {
            panel.alphaValue = 0.0
            panel.orderFront(nil)
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.12
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().alphaValue = 1.0
            }
        }

        // Dismiss on outside click inside app (ignore click on the trigger itself so toggle closes cleanly)
        localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self, weak anchorView, weak panel] event in
            guard let self, let panel else { return event }
            if event.window === panel {
                return event
            }
            if let anchor = anchorView, event.window === anchor.window {
                let pt = anchor.convert(event.locationInWindow, from: nil)
                if anchor.bounds.contains(pt) {
                    self.dismiss()
                    return nil
                }
            }
            self.dismiss()
            return event
        }

        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            self?.dismiss()
        }

        // Full keyboard navigation (↑ / ↓ / Home / End / Return / Escape)
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            guard let self, self.activePanel != nil else { return event }
            switch event.keyCode {
            case 53: // Escape
                self.dismiss()
                return nil
            case 125: // Down arrow
                state.move(step: 1)
                return nil
            case 126: // Up arrow
                state.move(step: -1)
                return nil
            case 115: // Home
                state.moveToEdge(first: true)
                return nil
            case 119: // End
                state.moveToEdge(first: false)
                return nil
            case 36, 76: // Return / Enter
                if let action = state.focusedAction() {
                    self.dismiss()
                    action()
                    return nil
                }
                return event
            default:
                return event
            }
        }

        let nc = NotificationCenter.default
        for name in [NSWindow.didResizeNotification, NSWindow.didMoveNotification, NSWindow.willCloseNotification, NSWindow.didResignKeyNotification] {
            let tok = nc.addObserver(forName: name, object: parentWindow, queue: .main) { [weak self] _ in
                self?.dismiss()
            }
            windowObservers.append(tok)
        }
    }
}

final class GlisseDropdownState: ObservableObject {
    @Published var focusedIndex: Int?
    let entries: [GlisseMenuEntry]

    init(entries: [GlisseMenuEntry]) {
        self.entries = entries
        self.focusedIndex = entries.firstIndex(where: { $0.isChecked && $0.isSelectable })
    }

    func move(step: Int) {
        let count = entries.count
        guard count > 0 else { return }
        var cur = focusedIndex ?? (step > 0 ? -1 : 0)
        for _ in 0..<count {
            cur = (cur + step + count) % count
            if entries[cur].isSelectable {
                focusedIndex = cur
                return
            }
        }
    }

    func moveToEdge(first: Bool) {
        if first {
            focusedIndex = entries.firstIndex(where: { $0.isSelectable })
        } else {
            focusedIndex = entries.lastIndex(where: { $0.isSelectable })
        }
    }

    func focusedAction() -> (() -> Void)? {
        guard let idx = focusedIndex, idx >= 0, idx < entries.count else { return nil }
        if case let .item(_, _, _, _, disabled, _, action) = entries[idx], !disabled {
            return action
        }
        return nil
    }
}

struct GlisseDropdownPanelView: View {
    let palette: GlissePalette
    let entries: [GlisseMenuEntry]
    let style: GlisseDropdownStyle
    let width: CGFloat
    let bodyHeight: CGFloat
    let rowHeight: CGFloat
    let needsScroll: Bool
    let padX: CGFloat
    let padTop: CGFloat
    let padBottom: CGFloat
    @ObservedObject var state: GlisseDropdownState
    let onSelect: (@escaping () -> Void) -> Void

    @State private var hoveredIndex: Int?

    var body: some View {
        let p = palette
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        let hasAnyCheck = style == .select && entries.contains(where: { $0.isChecked })

        let listContent = VStack(alignment: .leading, spacing: 1) {
            ForEach(Array(entries.enumerated()), id: \.element.id) { idx, entry in
                switch entry {
                case .separator:
                    Rectangle()
                        .fill(p.railSep)
                        .frame(height: p.hairline)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 4)

                case let .item(_, title, icon, checked, disabled, destructive, action):
                    let isHovered = hoveredIndex == idx
                    let isFocused = state.focusedIndex == idx && hoveredIndex == nil
                    let bg: Color = {
                        if disabled { return .clear }
                        if checked && !isHovered { return p.rowActive }
                        if isHovered || isFocused { return destructive ? p.dangerBg : p.rowHover }
                        return .clear
                    }()
                    let fg: Color = {
                        if disabled { return p.inkMuted.opacity(0.45) }
                        if destructive { return p.danger }
                        return p.text
                    }()

                    Button {
                        guard !disabled else { return }
                        onSelect(action)
                    } label: {
                        HStack(spacing: style == .action ? 9 : 10) {
                            if let icon {
                                Image(systemName: icon)
                                    .font(.system(size: 13, weight: .regular))
                                    .foregroundStyle(destructive ? p.danger : (disabled ? p.inkMuted.opacity(0.45) : p.inkSecondary))
                                    .frame(width: 16, alignment: .center)
                            }
                            Text(title)
                                .font(.system(size: 12.8, weight: checked ? .medium : .regular))
                                .foregroundStyle(fg)
                                .lineLimit(1)
                                .truncationMode(.tail)
                                .frame(maxWidth: .infinity, alignment: .leading)

                            if style == .select && hasAnyCheck {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(p.accent)
                                    .opacity(checked ? 1 : 0)
                                    .frame(width: 14, alignment: .trailing)
                            }
                        }
                        .padding(.horizontal, 10)
                        .frame(maxWidth: .infinity)
                        .frame(height: rowHeight)
                        .background(
                            RoundedRectangle(cornerRadius: style == .action ? 9 : 8, style: .continuous)
                                .fill(bg)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: style == .action ? 9 : 8, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(disabled)
                    .id(idx)
                    .onHover { inside in
                        hoveredIndex = inside ? idx : (hoveredIndex == idx ? nil : hoveredIndex)
                        if inside { state.focusedIndex = idx }
                    }
                }
            }
        }

        Group {
            if needsScroll {
                ScrollViewReader { proxy in
                    ScrollView(.vertical, showsIndicators: true) {
                        listContent
                    }
                    .frame(height: bodyHeight)
                    .onAppear {
                        if let checkedIdx = entries.firstIndex(where: { $0.isChecked }) {
                            proxy.scrollTo(checkedIdx, anchor: .center)
                        }
                    }
                    .onChange(of: state.focusedIndex) { _, idx in
                        if let idx { proxy.scrollTo(idx) }
                    }
                }
            } else {
                listContent
            }
        }
        .padding(5)
        .frame(width: width)
        .background {
            ZStack {
                if !p.highContrast {
                    GlisseVisualEffectBlur(material: p.dark ? .hudWindow : .popover, cornerRadius: 14, dark: p.dark)
                }
                shape.fill(p.highContrast ? p.popoverBg : (p.dark ? Color.glisseRGBA(28, 32, 44, 0.78) : Color.glisseRGBA(255, 255, 255, 0.80)))
                if !p.highContrast {
                    shape
                        .stroke(
                            LinearGradient(
                                colors: [p.popoverBorder, .clear],
                                startPoint: .top,
                                endPoint: UnitPoint(x: 0.5, y: 0.25)
                            ),
                            lineWidth: 1.0
                        )
                        .clipShape(shape)
                }
            }
        }
        .overlay(shape.stroke(p.popoverBorder, lineWidth: p.hairline))
        .overlay(shape.stroke(p.highContrast ? .clear : p.cardHairline, lineWidth: 0.5))
        .shadow(color: p.highContrast ? .clear : p.shadowStrong.opacity(p.dark ? 0.85 : 0.72), radius: 18, x: 0, y: 10)
        .shadow(color: p.highContrast ? .clear : p.shadow.opacity(0.45), radius: 4, x: 0, y: 2)
        .padding(.horizontal, padX)
        .padding(.top, padTop)
        .padding(.bottom, padBottom)
    }
}

struct GlissePopupMenu<Label: View>: View {
    let palette: GlissePalette
    var style: GlisseDropdownStyle = .select
    var minWidth: CGFloat = 160
    var maxHeight: CGFloat = 330
    var disabled: Bool = false
    var alignTrailing: Bool = false
    var autoOpen: Bool = false
    let entries: () -> [GlisseMenuEntry]
    @ViewBuilder let label: (_ isHovered: Bool, _ isOpen: Bool) -> Label

    @State private var isHovered = false
    @State private var isOpen = false
    @State private var anchorBox = AnchorBox()
    @State private var didAutoOpen = false

    final class AnchorBox {
        weak var view: NSView?
    }

    private func openNow() {
        guard !disabled, let view = anchorBox.view else { return }
        let list = entries()
        isOpen = true
        GlisseDropdownCoordinator.shared.toggle(
            owner: anchorBox,
            anchorView: view,
            palette: palette,
            entries: list,
            style: style,
            minWidth: minWidth,
            maxHeight: maxHeight,
            alignTrailing: alignTrailing,
            onDismiss: { isOpen = false }
        )
    }

    var body: some View {
        Button {
            if GlisseDropdownCoordinator.shared.isOpen(for: anchorBox) {
                GlisseDropdownCoordinator.shared.dismiss()
                isOpen = false
            } else {
                openNow()
            }
        } label: {
            label(isHovered && !disabled, isOpen)
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .background(AnchorViewRepresentable(box: anchorBox))
        .onHover { isHovered = $0 }
        .onAppear {
            guard autoOpen, !didAutoOpen else { return }
            didAutoOpen = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                if !isOpen { openNow() }
            }
        }
        .onDisappear {
            if GlisseDropdownCoordinator.shared.isOpen(for: anchorBox) {
                GlisseDropdownCoordinator.shared.dismiss()
            }
        }
    }

    private struct AnchorViewRepresentable: NSViewRepresentable {
        let box: AnchorBox
        func makeNSView(context: Context) -> NSView {
            let v = NSView()
            box.view = v
            return v
        }
        func updateNSView(_ nsView: NSView, context: Context) {
            box.view = nsView
        }
    }
}

// MARK: - Scroll Offset Tracking for Pure Alpha Top Edge Fade

private struct GlisseScrollOffsetKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

struct GlisseScrollView<Content: View>: View {
    var topInset: CGFloat = GlisseMetrics.scrollBodyTop
    var bottomInset: CGFloat = 22
    var horizontalInset: CGFloat = 24
    var showFadeUnderToolbar: Bool = true
    @ViewBuilder let content: () -> Content

    @State private var scrollY: CGFloat = 0

    var body: some View {
        let fadeProgress = showFadeUnderToolbar ? min(max(scrollY / 18.0, 0), 1) : 0

        ScrollView(.vertical, showsIndicators: true) {
            VStack(spacing: 0) {
                GeometryReader { proxy in
                    Color.clear.preference(
                        key: GlisseScrollOffsetKey.self,
                        value: max(0, -proxy.frame(in: .named("glisseScrollSpace")).minY)
                    )
                }
                .frame(height: 0)

                content()
                    .padding(.horizontal, horizontalInset)
                    .padding(.top, topInset)
                    .padding(.bottom, bottomInset)
            }
        }
        .coordinateSpace(name: "glisseScrollSpace")
        .onPreferenceChange(GlisseScrollOffsetKey.self) { val in
            if abs(val - scrollY) > 0.5 {
                scrollY = val
            }
        }
        .mask {
            if fadeProgress > 0.02 {
                GeometryReader { geo in
                    let h = max(geo.size.height, 1)
                    let stopMid = min(38.0 / h, 0.35)
                    let stopFull = min(topInset / h, 0.45)
                    LinearGradient(
                        stops: [
                            .init(color: Color.black.opacity(1.0 - fadeProgress), location: 0),
                            .init(color: Color.black.opacity(1.0 - fadeProgress * 0.62), location: stopMid),
                            .init(color: .black, location: stopFull),
                            .init(color: .black, location: 1.0),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }
            } else {
                Rectangle().fill(Color.black)
            }
        }
    }
}
