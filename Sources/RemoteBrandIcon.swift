// Copyright (c) 2026 Skylance. All rights reserved.
import AppKit
import SwiftUI

// MARK: - Custom Chromecast G9N9N Menu-Bar Status Icon (18x18 pt crisp vector)

enum RemoteMenuBarState: Equatable {
    case connected
    case streaming
    case mouseMode
    case paused
    case disconnected
}

enum RemoteMenuBarIcon {
    /// Generates a resolution-independent 18×18 pt menu-bar icon modeled on the G9N9N pebble remote.
    static func image(state: RemoteMenuBarState, isDarkMenuBar: Bool = true) -> NSImage {
        let size = NSSize(width: 20, height: 18)
        let isTemplate = (state != .streaming)
        let img = NSImage(size: size, flipped: false) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.setAllowsAntialiasing(true)
            ctx.setShouldAntialias(true)

            let ink: NSColor
            if isTemplate {
                switch state {
                case .connected, .mouseMode: ink = .black
                case .paused: ink = .black.withAlphaComponent(0.72)
                case .disconnected: ink = .black.withAlphaComponent(0.55)
                case .streaming: ink = .black
                }
            } else {
                ink = isDarkMenuBar ? .white : .black
            }

            let centerX: CGFloat
            switch state {
            case .streaming: centerX = 7.4
            case .mouseMode: centerX = 7.6
            case .connected, .paused, .disconnected: centerX = 9.6
            }

            let pillW: CGFloat = 8.4
            let pillH: CGFloat = 15.4
            let pillRect = CGRect(
                x: centerX - pillW / 2,
                y: (18.0 - pillH) / 2,
                width: pillW,
                height: pillH
            )
            let pillRadius = pillW / 2

            switch state {
            case .connected, .streaming, .mouseMode:
                drawSolidPebble(in: ctx, rect: pillRect, radius: pillRadius, ink: ink, showRocker: state != .streaming)
            case .paused, .disconnected:
                drawOutlinedPebble(in: ctx, rect: pillRect, radius: pillRadius, ink: ink)
            }

            if state == .streaming {
                let coral = NSColor(srgbRed: 0.937, green: 0.267, blue: 0.267, alpha: 1.0)
                ctx.setFillColor(coral.cgColor)
                // Glowing red voice beacon dot centered slightly right of voice key
                let dotRect = CGRect(x: centerX + 5.1, y: 11.1, width: 3.8, height: 3.8)
                ctx.fillEllipse(in: dotRect)

                // Twin crisp acoustic arcs radiating out from the voice zone
                ctx.setStrokeColor(coral.withAlphaComponent(0.92).cgColor)
                ctx.setLineCap(.round)
                ctx.setLineWidth(1.25)
                ctx.addArc(center: CGPoint(x: centerX + 2.2, y: 7.4), radius: 4.5,
                           startAngle: -.pi * 0.30, endAngle: .pi * 0.22, clockwise: false)
                ctx.strokePath()

                ctx.setStrokeColor(coral.withAlphaComponent(0.55).cgColor)
                ctx.setLineWidth(1.15)
                ctx.addArc(center: CGPoint(x: centerX + 2.2, y: 7.4), radius: 6.9,
                           startAngle: -.pi * 0.34, endAngle: .pi * 0.24, clockwise: false)
                ctx.strokePath()
            } else if state == .mouseMode {
                // Crisp diagonal pointer arrow badge at bottom-right
                let arrow = CGMutablePath()
                arrow.move(to: CGPoint(x: centerX + 4.8, y: 8.7))
                arrow.addLine(to: CGPoint(x: centerX + 4.8, y: 2.3))
                arrow.addLine(to: CGPoint(x: centerX + 6.7, y: 4.1))
                arrow.addLine(to: CGPoint(x: centerX + 9.4, y: 4.1))
                arrow.closeSubpath()
                ctx.setFillColor(ink.cgColor)
                ctx.addPath(arrow)
                ctx.fillPath()
            } else if state == .paused {
                // Clean diagonal pause slash with knockout gap
                ctx.saveGState()
                ctx.setBlendMode(.clear)
                ctx.setLineWidth(2.6)
                ctx.setLineCap(.round)
                ctx.move(to: CGPoint(x: centerX - 5.4, y: 3.1))
                ctx.addLine(to: CGPoint(x: centerX + 5.4, y: 14.9))
                ctx.strokePath()
                ctx.restoreGState()

                ctx.setStrokeColor(ink.cgColor)
                ctx.setLineWidth(1.35)
                ctx.setLineCap(.round)
                ctx.move(to: CGPoint(x: centerX - 5.2, y: 3.3))
                ctx.addLine(to: CGPoint(x: centerX + 5.2, y: 14.7))
                ctx.strokePath()
            }

            return true
        }
        img.isTemplate = isTemplate
        img.accessibilityDescription = "Chromecast Remote"
        return img
    }

    private static func drawSolidPebble(in ctx: CGContext, rect: CGRect, radius: CGFloat, ink: NSColor, showRocker: Bool) {
        let cx = rect.midX
        let path = CGMutablePath()
        // Outer rounded pebble capsule
        path.addRoundedRect(in: rect, cornerWidth: radius, cornerHeight: radius)

        // Upper circular D-pad channel cutout + solid center OK dome (even-odd)
        let dpadY = rect.maxY - 4.35
        let outerR: CGFloat = 2.75
        let innerR: CGFloat = 1.25
        path.addEllipse(in: CGRect(x: cx - outerR, y: dpadY - outerR, width: outerR * 2, height: outerR * 2))
        path.addEllipse(in: CGRect(x: cx - innerR, y: dpadY - innerR, width: innerR * 2, height: innerR * 2))

        // Row 1: Back (left) + slightly larger Voice Assistant key (right)
        let row1Y = rect.minY + 7.45
        path.addEllipse(in: CGRect(x: cx - 1.5 - 0.85, y: row1Y - 0.85, width: 1.7, height: 1.7))
        path.addEllipse(in: CGRect(x: cx + 1.5 - 1.0, y: row1Y - 1.0, width: 2.0, height: 2.0))

        // Row 2: Home + Mute micro dots
        let row2Y = rect.minY + 4.75
        path.addEllipse(in: CGRect(x: cx - 1.5 - 0.72, y: row2Y - 0.72, width: 1.44, height: 1.44))
        path.addEllipse(in: CGRect(x: cx + 1.5 - 0.72, y: row2Y - 0.72, width: 1.44, height: 1.44))

        // Bottom status capsule
        path.addRoundedRect(in: CGRect(x: cx - 1.55, y: rect.minY + 2.25, width: 3.1, height: 1.15), cornerWidth: 0.57, cornerHeight: 0.57)

        ctx.setFillColor(ink.cgColor)
        ctx.addPath(path)
        ctx.fillPath(using: .evenOdd)

        if showRocker {
            let rocker = CGRect(x: rect.maxX - 0.2, y: rect.maxY - 7.1, width: 1.1, height: 3.2)
            let rPath = CGPath(roundedRect: rocker, cornerWidth: 0.55, cornerHeight: 0.55, transform: nil)
            ctx.addPath(rPath)
            ctx.fillPath()
        }
    }

    private static func drawOutlinedPebble(in ctx: CGContext, rect: CGRect, radius: CGFloat, ink: NSColor) {
        let inset = rect.insetBy(dx: 0.65, dy: 0.65)
        let cx = rect.midX
        ctx.setStrokeColor(ink.cgColor)
        ctx.setFillColor(ink.cgColor)
        ctx.setLineWidth(1.25)
        let body = CGPath(roundedRect: inset, cornerWidth: inset.width / 2, cornerHeight: inset.width / 2, transform: nil)
        ctx.addPath(body)
        ctx.strokePath()

        // Inner D-pad ring + center dot
        let dpadY = rect.maxY - 4.35
        ctx.setLineWidth(1.0)
        ctx.strokeEllipse(in: CGRect(x: cx - 2.05, y: dpadY - 2.05, width: 4.1, height: 4.1))
        ctx.fillEllipse(in: CGRect(x: cx - 0.65, y: dpadY - 0.65, width: 1.3, height: 1.3))

        // Minimal voice/back dots
        let row1Y = rect.minY + 6.9
        ctx.fillEllipse(in: CGRect(x: cx - 1.45 - 0.65, y: row1Y - 0.65, width: 1.3, height: 1.3))
        ctx.fillEllipse(in: CGRect(x: cx + 1.45 - 0.78, y: row1Y - 0.78, width: 1.56, height: 1.56))

        let row2Y = rect.minY + 4.35
        ctx.fillEllipse(in: CGRect(x: cx - 1.45 - 0.55, y: row2Y - 0.55, width: 1.1, height: 1.1))
        ctx.fillEllipse(in: CGRect(x: cx + 1.45 - 0.55, y: row2Y - 0.55, width: 1.1, height: 1.1))
    }
}

// MARK: - SwiftUI Left-Rail Pebble Glyph (replaces appletvremote.gen3)

struct RemoteMiniGlyph: View {
    var active: Bool = false
    var size: CGFloat = 17

    var body: some View {
        Canvas { context, canvasSize in
            let s = min(canvasSize.width, canvasSize.height)
            let pillW = s * 0.48
            let pillH = s * 0.90
            let rect = CGRect(
                x: (canvasSize.width - pillW) / 2,
                y: (canvasSize.height - pillH) / 2,
                width: pillW,
                height: pillH
            )
            let cx = rect.midX
            let dpadY = rect.minY + pillH * 0.285

            if active {
                var path = Path()
                path.addRoundedRect(in: rect, cornerSize: CGSize(width: pillW / 2, height: pillW / 2))
                let oR = pillW * 0.34
                let iR = pillW * 0.16
                path.addEllipse(in: CGRect(x: cx - oR, y: dpadY - oR, width: oR * 2, height: oR * 2))
                path.addEllipse(in: CGRect(x: cx - iR, y: dpadY - iR, width: iR * 2, height: iR * 2))

                let r1Y = rect.minY + pillH * 0.54
                let d1 = pillW * 0.19
                path.addEllipse(in: CGRect(x: cx - pillW * 0.18 - d1 / 2, y: r1Y - d1 / 2, width: d1, height: d1))
                let dv = pillW * 0.23
                path.addEllipse(in: CGRect(x: cx + pillW * 0.18 - dv / 2, y: r1Y - dv / 2, width: dv, height: dv))

                let r2Y = rect.minY + pillH * 0.71
                let d2 = pillW * 0.16
                path.addEllipse(in: CGRect(x: cx - pillW * 0.18 - d2 / 2, y: r2Y - d2 / 2, width: d2, height: d2))
                path.addEllipse(in: CGRect(x: cx + pillW * 0.18 - d2 / 2, y: r2Y - d2 / 2, width: d2, height: d2))
                context.fill(path, with: .foreground, style: FillStyle(eoFill: true))

                let rocker = CGRect(x: rect.maxX - 0.2, y: rect.minY + pillH * 0.25, width: s * 0.065, height: pillH * 0.20)
                context.fill(Path(roundedRect: rocker, cornerRadius: rocker.width / 2), with: .foreground)
            } else {
                let lw = max(1.15, s * 0.078)
                let inset = rect.insetBy(dx: lw / 2, dy: lw / 2)
                context.stroke(
                    Path(roundedRect: inset, cornerRadius: inset.width / 2),
                    with: .foreground,
                    lineWidth: lw
                )
                let oR = pillW * 0.255
                context.stroke(
                    Path(ellipseIn: CGRect(x: cx - oR, y: dpadY - oR, width: oR * 2, height: oR * 2)),
                    with: .foreground,
                    lineWidth: max(0.9, s * 0.058)
                )
                let iR = pillW * 0.09
                context.fill(Path(ellipseIn: CGRect(x: cx - iR, y: dpadY - iR, width: iR * 2, height: iR * 2)), with: .foreground)
                let r1Y = rect.minY + pillH * 0.56
                let d1 = pillW * 0.16
                context.fill(Path(ellipseIn: CGRect(x: cx - pillW * 0.17 - d1 / 2, y: r1Y - d1 / 2, width: d1, height: d1)), with: .foreground)
                let dv = pillW * 0.195
                context.fill(Path(ellipseIn: CGRect(x: cx + pillW * 0.17 - dv / 2, y: r1Y - dv / 2, width: dv, height: dv)), with: .foreground)
                let r2Y = rect.minY + pillH * 0.72
                let d2 = pillW * 0.14
                context.fill(Path(ellipseIn: CGRect(x: cx - pillW * 0.17 - d2 / 2, y: r2Y - d2 / 2, width: d2, height: d2)), with: .foreground)
                context.fill(Path(ellipseIn: CGRect(x: cx + pillW * 0.17 - d2 / 2, y: r2Y - d2 / 2, width: d2, height: d2)), with: .foreground)
            }
        }
        .frame(width: size, height: size)
    }
}

// MARK: - Live Miniature Tactile G9N9N Remote (for Menu-Bar Hero Card)

struct LiveMiniRemoteView: View {
    let palette: GlissePalette
    let connected: Bool
    let isStreaming: Bool
    let isMouseMode: Bool
    let activeCode: String?

    private func isLit(_ code: String) -> Bool { activeCode == code }

    var body: some View {
        ZStack {
            // Squircle ambient aurora emblem behind the miniature remote (echoes AppIcon A)
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: isStreaming
                            ? [Color(glisseHex: 0x8F1D26), Color(glisseHex: 0xDC2626), Color(glisseHex: 0xEF4444)]
                            : (connected
                               ? [Color(glisseHex: 0x262D7B), Color(glisseHex: 0x4A52DC), Color(glisseHex: 0x6A73F5)]
                               : (palette.dark
                                  ? [Color(glisseHex: 0x1E2233), Color(glisseHex: 0x2A3046)]
                                  : [Color(glisseHex: 0xDCE2F2), Color(glisseHex: 0xCBD3EA)])),
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .overlay(
                    RadialGradient(
                        colors: [
                            (isStreaming ? Color.white : palette.mint).opacity(connected || isStreaming ? 0.34 : 0.0),
                            Color.clear
                        ],
                        center: .topTrailing,
                        startRadius: 2,
                        endRadius: 42
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 15, style: .continuous)
                        .stroke(Color.white.opacity(palette.dark ? 0.22 : 0.65), lineWidth: 0.75)
                )
                .shadow(
                    color: (isStreaming ? palette.live : (connected ? palette.accent : Color.black)).opacity(connected || isStreaming ? 0.28 : 0.08),
                    radius: 8,
                    x: 0,
                    y: 3
                )

            // Subtle acoustic arc when connected / streaming
            if isStreaming || connected {
                Canvas { ctx, sz in
                    let color: Color = isStreaming ? .white.opacity(0.75) : Color(glisseHex: 0x5BE0C2).opacity(0.60)
                    let center = CGPoint(x: sz.width * 0.48, y: sz.height * 0.50)
                    var p1 = Path()
                    p1.addArc(center: center, radius: 14.5, startAngle: .degrees(-34), endAngle: .degrees(34), clockwise: false)
                    ctx.stroke(p1, with: .color(color), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                    if isStreaming {
                        var p2 = Path()
                        p2.addArc(center: center, radius: 19.0, startAngle: .degrees(-38), endAngle: .degrees(38), clockwise: false)
                        ctx.stroke(p2, with: .color(.white.opacity(0.42)), style: StrokeStyle(lineWidth: 1.3, lineCap: .round))
                    }
                }
            }

            // Miniature white ceramic G9N9N pebble chassis
            ZStack {
                // Side volume rocker
                let volLit = isLit("0x00E9") || isLit("0x00EA")
                Capsule()
                    .fill(volLit ? palette.mint : Color(glisseHex: 0xDDE4F3))
                    .frame(width: 2.6, height: 9.5)
                    .offset(x: 11.4, y: -5.5)

                // Body
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [Color.white, Color(glisseHex: 0xF0F4FB), Color(glisseHex: 0xD7DFF0)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .overlay(
                        Capsule().stroke(Color.white.opacity(0.9), lineWidth: 0.6)
                    )
                    .shadow(color: Color.black.opacity(0.32), radius: 3.5, x: 0, y: 2)

                // Hardware button layout (live-illuminated!)
                VStack(spacing: 2.6) {
                    // D-pad ring + OK dome
                    ZStack {
                        Circle()
                            .fill(Color(glisseHex: 0xD2DBEF))
                            .frame(width: 15.8, height: 15.8)
                        // Directional micro lights
                        Circle()
                            .fill(isLit("0x0042") ? palette.accent : (isMouseMode ? palette.accent.opacity(0.55) : Color(glisseHex: 0x8F9DC2)))
                            .frame(width: 2.0, height: 2.0)
                            .offset(y: -5.6)
                        Circle()
                            .fill(isLit("0x0043") ? palette.accent : (isMouseMode ? palette.accent.opacity(0.55) : Color(glisseHex: 0x8F9DC2)))
                            .frame(width: 2.0, height: 2.0)
                            .offset(y: 5.6)
                        Circle()
                            .fill(isLit("0x0044") ? palette.accent : (isMouseMode ? palette.accent.opacity(0.55) : Color(glisseHex: 0x8F9DC2)))
                            .frame(width: 2.0, height: 2.0)
                            .offset(x: -5.6)
                        Circle()
                            .fill(isLit("0x0045") ? palette.accent : (isMouseMode ? palette.accent.opacity(0.55) : Color(glisseHex: 0x8F9DC2)))
                            .frame(width: 2.0, height: 2.0)
                            .offset(x: 5.6)
                        Circle()
                            .fill(isLit("0x0041") ? palette.accent : Color.white)
                            .frame(width: 7.0, height: 7.0)
                            .shadow(color: Color.black.opacity(0.12), radius: 0.5, y: 0.4)
                    }
                    .padding(.top, 3.2)

                    // Row 1: Back + Voice Assistant
                    HStack(spacing: 2.8) {
                        Circle()
                            .fill(isLit("0x0224") ? palette.accent : Color(glisseHex: 0xCBD4EA))
                            .frame(width: 4.8, height: 4.8)
                        Circle()
                            .fill(isStreaming || isLit("voice") ? palette.live : Color(glisseHex: 0x1D2356))
                            .overlay(
                                Circle()
                                    .fill(isStreaming ? Color.white : palette.mint)
                                    .frame(width: 2.2, height: 2.2)
                            )
                            .frame(width: 5.4, height: 5.4)
                    }

                    // Row 2: Home + Mute
                    HStack(spacing: 3.0) {
                        Circle()
                            .fill(isLit("0x0223") ? palette.accent : Color(glisseHex: 0xCBD4EA))
                            .frame(width: 4.5, height: 4.5)
                        Circle()
                            .fill(isLit("0x00E2") ? palette.accent : Color(glisseHex: 0xCBD4EA))
                            .frame(width: 4.5, height: 4.5)
                    }

                    // Row 3: Two mini app capsules
                    HStack(spacing: 2.2) {
                        Capsule()
                            .fill(isLit("0x0077") ? palette.accent : Color(glisseHex: 0xCFD8EC))
                            .frame(width: 6.0, height: 3.1)
                        Capsule()
                            .fill(isLit("0x0078") ? palette.accent : Color(glisseHex: 0xCFD8EC))
                            .frame(width: 6.0, height: 3.1)
                    }

                    // Row 4: Power + Input
                    HStack(spacing: 3.6) {
                        Circle()
                            .fill(isLit("0x019E") ? palette.accent : Color(glisseHex: 0xC4CEE6))
                            .frame(width: 3.1, height: 3.1)
                        Circle()
                            .fill(isLit("0x0189") ? palette.accent : Color(glisseHex: 0xC4CEE6))
                            .frame(width: 3.1, height: 3.1)
                    }

                    // Tiny LED
                    Circle()
                        .fill(isStreaming ? palette.live : (connected ? palette.mint : Color(glisseHex: 0xA8B3CE)))
                        .frame(width: 2.1, height: 2.1)
                        .padding(.bottom, 2.0)
                }
            }
            .frame(width: 22.0, height: 48.0)
            .offset(x: (connected || isStreaming) ? -2.0 : 0)
        }
        .frame(width: 56, height: 56)
        .animation(.easeOut(duration: 0.14), value: activeCode)
        .animation(.easeOut(duration: 0.18), value: isStreaming)
    }
}
