import SpriteKit
import UIKit

/// Procedurally drawn, original effect textures (silhouettes, sparkles, confetti, bubble, rays,
/// the jar glass and its faint backdrop motifs). Nothing round is ever drawn behind a character:
/// particles are stars, diamonds and strips.
final class TextureFactory {
    static let shared = TextureFactory()
    private var cache: [String: SKTexture] = [:]

    private func make(_ key: String, size: CGFloat, draw: (CGContext, CGFloat) -> Void) -> SKTexture {
        if let t = cache[key] { return t }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        let img = UIGraphicsImageRenderer(size: CGSize(width: size, height: size), format: format).image { ctx in
            draw(ctx.cgContext, size)
        }
        let t = SKTexture(image: img)
        cache[key] = t
        return t
    }

    /// Draws every small effect texture up front, so the first merge, landing or danger
    /// moment does not stall a frame.
    func prewarmEffects() {
        _ = sparkle()
        _ = star()
        _ = diamond()
        _ = strip()
        _ = streak()
        _ = dash()
        _ = band()
        _ = fade()
        _ = bat()
        _ = swirl()
    }

    /// Margin around silhouettes, as a fraction of the picture side.
    static let silhouettePad: CGFloat = 0.12

    /// White silhouette of a character, grown by `grow` and blurred by `soft` (fractions of
    /// the picture side), on a canvas padded by `silhouettePad` on every side. Tinted with
    /// colorBlendFactor = 1 it becomes the owner outline (versus) or the same-tier highlight:
    /// both follow the character's own shape, never a circle.
    func silhouette(_ info: CharacterInfo, grow: CGFloat, soft: CGFloat = 0) -> SKTexture {
        let key = "sil-\(info.file)-\(grow)-\(soft)"
        if let t = cache[key] { return t }
        let src = Catalog.shared.image(info)
        let side: CGFloat = 200
        let pad = Self.silhouettePad
        let canvas = side * (1 + 2 * pad)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        // Downsample the picture once, then stamp the small copy (much cheaper than scaling
        // the full-size picture for every stamp).
        let shrink = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format)
        let small: UIImage = shrink.image { (_: UIGraphicsImageRendererContext) in
            src.draw(in: CGRect(x: 0, y: 0, width: side, height: side))
        }
        let img = UIGraphicsImageRenderer(size: CGSize(width: canvas, height: canvas), format: format).image { ctx in
            let c = ctx.cgContext
            if soft > 0 { c.setShadow(offset: .zero, blur: soft * side, color: UIColor.white.cgColor) }
            c.beginTransparencyLayer(auxiliaryInfo: nil)
            let o = pad * side
            let g = grow * side
            small.draw(at: CGPoint(x: o, y: o))
            if g > 0 {
                for k in 0..<16 {
                    let a = CGFloat(k) / 16 * 2 * .pi
                    small.draw(at: CGPoint(x: o + cos(a) * g, y: o + sin(a) * g))
                }
            }
            c.setBlendMode(.sourceIn)
            c.setFillColor(UIColor.white.cgColor)
            c.fill(CGRect(x: 0, y: 0, width: canvas, height: canvas))
            c.endTransparencyLayer()
        }
        let t = SKTexture(image: img)
        cache[key] = t
        return t
    }

    // MARK: Jar glass

    /// Corner radii of the jar body: rounded at the floor, nearly square under the lip.
    static let jarBottomRadius: CGFloat = 28
    static let jarTopRadius: CGFloat = 6

    /// Outline of the jar body. `minYRadius` rounds the two corners at the rectangle's minY
    /// edge, `maxYRadius` the two at maxY (so it works both in SpriteKit, where minY is the
    /// floor, and in UIKit drawing, where maxY is).
    static func jarPath(_ r: CGRect, minYRadius: CGFloat, maxYRadius: CGFloat) -> CGPath {
        let p = CGMutablePath()
        p.move(to: CGPoint(x: r.midX, y: r.maxY))
        p.addArc(tangent1End: CGPoint(x: r.maxX, y: r.maxY), tangent2End: CGPoint(x: r.maxX, y: r.minY), radius: maxYRadius)
        p.addArc(tangent1End: CGPoint(x: r.maxX, y: r.minY), tangent2End: CGPoint(x: r.minX, y: r.minY), radius: minYRadius)
        p.addArc(tangent1End: CGPoint(x: r.minX, y: r.minY), tangent2End: CGPoint(x: r.minX, y: r.maxY), radius: minYRadius)
        p.addArc(tangent1End: CGPoint(x: r.minX, y: r.maxY), tangent2End: CGPoint(x: r.maxX, y: r.maxY), radius: maxYRadius)
        p.closeSubpath()
        return p
    }

    /// The jar body: a soft vertical gradient (airy at the top, warmer at the floor), slightly
    /// thicker-looking walls, a glossy highlight streak on the left wall, shade under the lip
    /// and a thick glass floor. Smooth gradients only, so a modest resolution is enough.
    func jarGlass(size: CGSize) -> SKTexture {
        let key = "jar-glass-\(Int(size.width))x\(Int(size.height))"
        if let t = cache[key] { return t }
        let w = size.width, h = size.height
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.5
        let img = UIGraphicsImageRenderer(size: size, format: format).image { (ctx: UIGraphicsImageRendererContext) in
            let c = ctx.cgContext
            c.addPath(Self.jarPath(CGRect(origin: .zero, size: size), minYRadius: Self.jarTopRadius,
                                   maxYRadius: Self.jarBottomRadius))
            c.clip()
            // Body: nearly opaque, so the app background's soft colour blobs never show as
            // circles behind the characters.
            Self.linear(c, [UIColor(hex: 0xFFFDF8, alpha: 0.92), UIColor(hex: 0xFFF5E8, alpha: 0.94),
                            UIColor(hex: 0xFFEAD3, alpha: 0.96)],
                        [0, 0.55, 1], from: .zero, to: CGPoint(x: 0, y: h))
            // Walls (light comes from the left, so the right wall is a touch darker).
            Self.linear(c, [UIColor(hex: 0xD9B89C, alpha: 0.26), UIColor(hex: 0xD9B89C, alpha: 0)],
                        [0, 1], from: .zero, to: CGPoint(x: 26, y: 0))
            Self.linear(c, [UIColor(hex: 0xC9A488, alpha: 0), UIColor(hex: 0xC9A488, alpha: 0.32)],
                        [0, 1], from: CGPoint(x: w - 30, y: 0), to: CGPoint(x: w, y: 0))
            // Shade under the lip.
            Self.linear(c, [UIColor(hex: 0xC9A488, alpha: 0.26), UIColor(hex: 0xC9A488, alpha: 0)],
                        [0, 1], from: CGPoint(x: 0, y: 5), to: CGPoint(x: 0, y: 24))
            // Floor: warm shading towards the bottom and a thick glass base under the pile.
            Self.linear(c, [UIColor(hex: 0xE9C9A8, alpha: 0), UIColor(hex: 0xE9C9A8, alpha: 0.5)],
                        [0, 1], from: CGPoint(x: 0, y: h - 90), to: CGPoint(x: 0, y: h))
            c.setFillColor(UIColor(hex: 0xE2BC98, alpha: 0.9).cgColor)
            c.fill(CGRect(x: 0, y: h - 4, width: w, height: 4))
            c.setFillColor(UIColor(white: 1, alpha: 0.7).cgColor)
            c.fill(CGRect(x: 0, y: h - 5.5, width: w, height: 1.5))
            // Glossy highlight streaks: a long one and a thin one on the left wall, a short one low on the right.
            Self.highlight(c, CGRect(x: 9, y: h * 0.08, width: 7, height: h * 0.56), alpha: 0.9)
            Self.highlight(c, CGRect(x: 19, y: h * 0.12, width: 3, height: h * 0.22), alpha: 0.75)
            Self.highlight(c, CGRect(x: w - 15, y: h * 0.62, width: 4, height: h * 0.2), alpha: 0.6)
        }
        let t = SKTexture(image: img)
        cache[key] = t
        return t
    }

    /// Paints a linear gradient across the current clip, between `from` and `to` only.
    private static func linear(_ c: CGContext, _ colors: [UIColor], _ locations: [CGFloat], from: CGPoint, to: CGPoint) {
        let cg: [CGColor] = colors.map { (u: UIColor) -> CGColor in u.cgColor }
        guard let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: cg as CFArray, locations: locations)
        else { return }
        c.drawLinearGradient(g, start: from, end: to, options: [])
    }

    /// A vertical capsule of white that fades in and out along its length.
    private static func highlight(_ c: CGContext, _ r: CGRect, alpha: CGFloat) {
        c.saveGState()
        c.addPath(UIBezierPath(roundedRect: r, cornerRadius: r.width / 2).cgPath)
        c.clip()
        linear(c, [UIColor(white: 1, alpha: 0), UIColor(white: 1, alpha: alpha), UIColor(white: 1, alpha: alpha * 0.8),
                   UIColor(white: 1, alpha: 0)],
               [0, 0.25, 0.7, 1], from: CGPoint(x: 0, y: r.minY), to: CGPoint(x: 0, y: r.maxY))
        c.restoreGState()
    }

    /// Soft band, opaque in the middle and clear at the top and bottom (the danger-line glow).
    func band() -> SKTexture {
        make("band", size: 32) { c, s in
            Self.linear(c, [UIColor(white: 1, alpha: 0), UIColor.white, UIColor(white: 1, alpha: 0)],
                        [0, 0.5, 1], from: .zero, to: CGPoint(x: 0, y: s))
        }
    }

    /// Opaque at the top, clear at the bottom (the danger vignette and the hero colour wash).
    func fade() -> SKTexture {
        make("fade", size: 32) { c, s in
            Self.linear(c, [UIColor.white, UIColor(white: 1, alpha: 0.35), UIColor(white: 1, alpha: 0)],
                        [0, 0.45, 1], from: .zero, to: CGPoint(x: 0, y: s))
        }
    }

    // MARK: Backdrop motifs (white; tinted and kept very faint by the scene)

    /// The faint motifs printed on the glass for a character set. Only pointed or straight-edged
    /// shapes: a part-hidden round motif would read as an arc hugging a character.
    func motifs(for set: String) -> [SKTexture] {
        switch set {
        case "A": return [star(), sparkle(), diamond()] // pajama party: a starry night sky
        case "B": return [bat(), star(), sparkle()]     // spooky night
        default: return [swirl(), sparkle(), diamond()] // snack shop: steam and sparkle
        }
    }

    /// Five-pointed star with softly rounded tips.
    func star() -> SKTexture {
        make("star5", size: 48) { c, s in
            let center = CGPoint(x: s / 2, y: s * 0.53)
            let outer = s * 0.44, inner = s * 0.2
            let path = CGMutablePath()
            for k in 0..<10 {
                let r = k % 2 == 0 ? outer : inner
                let a = -CGFloat.pi / 2 + CGFloat(k) * CGFloat.pi / 5
                let pt = CGPoint(x: center.x + cos(a) * r, y: center.y + sin(a) * r)
                if k == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
            }
            path.closeSubpath()
            c.setFillColor(UIColor.white.cgColor)
            c.setStrokeColor(UIColor.white.cgColor)
            c.setLineJoin(.round)
            c.setLineWidth(s * 0.06)
            c.addPath(path)
            c.drawPath(using: .fillStroke)
        }
    }

    /// Little bat with scalloped wings.
    func bat() -> SKTexture {
        make("bat", size: 48) { c, s in
            let pts: [(CGFloat, CGFloat)] = [
                (0.50, 0.40), (0.55, 0.30), (0.58, 0.40), (0.74, 0.32), (0.98, 0.38),
                (0.86, 0.50), (0.78, 0.47), (0.70, 0.60), (0.62, 0.54), (0.50, 0.70),
                (0.38, 0.54), (0.30, 0.60), (0.22, 0.47), (0.14, 0.50), (0.02, 0.38),
                (0.26, 0.32), (0.42, 0.40), (0.45, 0.30),
            ]
            let path = CGMutablePath()
            for (k, p) in pts.enumerated() {
                let pt = CGPoint(x: p.0 * s, y: p.1 * s)
                if k == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
            }
            path.closeSubpath()
            c.setFillColor(UIColor.white.cgColor)
            c.setStrokeColor(UIColor.white.cgColor)
            c.setLineJoin(.round)
            c.setLineWidth(s * 0.04)
            c.addPath(path)
            c.drawPath(using: .fillStroke)
        }
    }

    /// A rising wisp of steam.
    func swirl() -> SKTexture {
        make("swirl", size: 48) { c, s in
            let p = CGMutablePath()
            p.move(to: CGPoint(x: s * 0.42, y: s * 0.92))
            p.addCurve(to: CGPoint(x: s * 0.46, y: s * 0.5), control1: CGPoint(x: s * 0.2, y: s * 0.78),
                       control2: CGPoint(x: s * 0.66, y: s * 0.66))
            p.addCurve(to: CGPoint(x: s * 0.56, y: s * 0.08), control1: CGPoint(x: s * 0.26, y: s * 0.34),
                       control2: CGPoint(x: s * 0.78, y: s * 0.22))
            c.setStrokeColor(UIColor.white.cgColor)
            c.setLineWidth(s * 0.11)
            c.setLineCap(.round)
            c.addPath(p)
            c.strokePath()
        }
    }

    // MARK: Particles

    /// Small gold shield badge for pieces protected by 狮萨's guard.
    func shieldBadge() -> SKTexture {
        make("shield-badge", size: 64) { c, s in
            let path = UIBezierPath()
            path.move(to: CGPoint(x: s / 2, y: s * 0.06))
            path.addCurve(to: CGPoint(x: s * 0.9, y: s * 0.22), controlPoint1: CGPoint(x: s * 0.66, y: s * 0.16),
                          controlPoint2: CGPoint(x: s * 0.8, y: s * 0.18))
            path.addCurve(to: CGPoint(x: s / 2, y: s * 0.95), controlPoint1: CGPoint(x: s * 0.9, y: s * 0.62),
                          controlPoint2: CGPoint(x: s * 0.72, y: s * 0.82))
            path.addCurve(to: CGPoint(x: s * 0.1, y: s * 0.22), controlPoint1: CGPoint(x: s * 0.28, y: s * 0.82),
                          controlPoint2: CGPoint(x: s * 0.1, y: s * 0.62))
            path.addCurve(to: CGPoint(x: s / 2, y: s * 0.06), controlPoint1: CGPoint(x: s * 0.2, y: s * 0.18),
                          controlPoint2: CGPoint(x: s * 0.34, y: s * 0.16))
            path.close()
            c.setFillColor(UIColor(hex: 0xFFC83D).cgColor)
            c.addPath(path.cgPath)
            c.fillPath()
            c.setStrokeColor(UIColor.white.cgColor)
            c.setLineWidth(s * 0.07)
            c.addPath(path.cgPath)
            c.strokePath()
        }
    }

    /// Four-pointed twinkle.
    func sparkle() -> SKTexture {
        make("sparkle", size: 48) { c, s in
            let m = s / 2
            let path = UIBezierPath()
            path.move(to: CGPoint(x: m, y: 2))
            path.addQuadCurve(to: CGPoint(x: s - 2, y: m), controlPoint: CGPoint(x: m + 4, y: m - 4))
            path.addQuadCurve(to: CGPoint(x: m, y: s - 2), controlPoint: CGPoint(x: m + 4, y: m + 4))
            path.addQuadCurve(to: CGPoint(x: 2, y: m), controlPoint: CGPoint(x: m - 4, y: m + 4))
            path.addQuadCurve(to: CGPoint(x: m, y: 2), controlPoint: CGPoint(x: m - 4, y: m - 4))
            c.setFillColor(UIColor.white.cgColor)
            c.addPath(path.cgPath)
            c.fillPath()
        }
    }

    /// Confetti diamond (also the dust kicked up by hard landings).
    func diamond() -> SKTexture {
        make("diamond", size: 32) { c, s in
            let p = CGMutablePath()
            p.move(to: CGPoint(x: s / 2, y: s * 0.04))
            p.addLine(to: CGPoint(x: s * 0.8, y: s / 2))
            p.addLine(to: CGPoint(x: s / 2, y: s * 0.96))
            p.addLine(to: CGPoint(x: s * 0.2, y: s / 2))
            p.closeSubpath()
            c.setFillColor(UIColor.white.cgColor)
            c.addPath(p)
            c.fillPath()
        }
    }

    /// Confetti strip (a narrow upright bar in the middle of a square, so it spins nicely).
    func strip() -> SKTexture {
        make("strip", size: 32) { c, s in
            let r = CGRect(x: s * 0.36, y: s * 0.06, width: s * 0.28, height: s * 0.88)
            c.setFillColor(UIColor.white.cgColor)
            c.addPath(UIBezierPath(roundedRect: r, cornerRadius: s * 0.06).cgPath)
            c.fillPath()
        }
    }

    /// Speed line: clear at the top, solid at the bottom. Stretched thin by the sprite size.
    func streak() -> SKTexture {
        make("streak", size: 32) { c, s in
            c.addPath(UIBezierPath(roundedRect: CGRect(x: 0, y: 0, width: s, height: s), cornerRadius: s * 0.3).cgPath)
            c.clip()
            Self.linear(c, [UIColor(white: 1, alpha: 0), UIColor.white], [0, 1], from: .zero, to: CGPoint(x: 0, y: s))
        }
    }

    /// Aim-guide dash: a short upright capsule, drawn at the guide's proportions so its round
    /// ends stay round when the sprite is sized (about 2.6 × 7 pt).
    func dash() -> SKTexture {
        let key = "dash"
        if let t = cache[key] { return t }
        let size = CGSize(width: 10, height: 26)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        let img = UIGraphicsImageRenderer(size: size, format: format).image { (ctx: UIGraphicsImageRendererContext) in
            ctx.cgContext.setFillColor(UIColor.white.cgColor)
            ctx.cgContext.addPath(UIBezierPath(roundedRect: CGRect(origin: .zero, size: size),
                                               cornerRadius: size.width / 2).cgPath)
            ctx.cgContext.fillPath()
        }
        let t = SKTexture(image: img)
        cache[key] = t
        return t
    }

    func dot() -> SKTexture {
        make("dot", size: 32) { c, s in
            c.setFillColor(UIColor.white.cgColor)
            c.fillEllipse(in: CGRect(x: 2, y: 2, width: s - 4, height: s - 4))
        }
    }

    /// Sweat drop shown on characters in danger (generic teardrop).
    func drop() -> SKTexture {
        make("sweat", size: 32) { c, s in
            let p = UIBezierPath()
            p.move(to: CGPoint(x: s / 2, y: 2))
            p.addQuadCurve(to: CGPoint(x: s / 2, y: s - 2), controlPoint: CGPoint(x: s + 2, y: s * 0.8))
            p.addQuadCurve(to: CGPoint(x: s / 2, y: 2), controlPoint: CGPoint(x: -2, y: s * 0.8))
            c.setFillColor(UIColor(hex: 0x7CC8FF).cgColor)
            c.addPath(p.cgPath)
            c.fillPath()
            c.setFillColor(UIColor.white.withAlphaComponent(0.8).cgColor)
            c.fillEllipse(in: CGRect(x: s * 0.36, y: s * 0.5, width: s * 0.16, height: s * 0.2))
        }
    }

    /// Rainbow bubble (the wildcard piece).
    func bubble() -> SKTexture {
        make("bubble", size: 128) { c, s in
            let rect = CGRect(x: 4, y: 4, width: s - 8, height: s - 8)
            let center = CGPoint(x: s / 2, y: s / 2)
            let colors = [UIColor.white.withAlphaComponent(0.15).cgColor, UIColor(hex: 0xC8F0FF, alpha: 0.35).cgColor,
                          UIColor(hex: 0xFFD6F5, alpha: 0.6).cgColor] as CFArray
            if let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 0.7, 1]) {
                c.saveGState()
                c.addEllipse(in: rect)
                c.clip()
                c.drawRadialGradient(g, startCenter: center, startRadius: 0, endCenter: center, endRadius: s / 2, options: [])
                c.restoreGState()
            }
            c.setLineWidth(6)
            let segments = 36
            for k in 0..<segments {
                let a0 = CGFloat(k) / CGFloat(segments) * 2 * .pi
                let a1 = CGFloat(k + 1) / CGFloat(segments) * 2 * .pi + 0.02
                c.setStrokeColor(UIColor(hue: CGFloat(k) / CGFloat(segments), saturation: 0.6, brightness: 1, alpha: 0.95).cgColor)
                c.addArc(center: center, radius: rect.width / 2 - 2, startAngle: a0, endAngle: a1, clockwise: false)
                c.strokePath()
            }
            c.setFillColor(UIColor.white.withAlphaComponent(0.85).cgColor)
            c.fillEllipse(in: CGRect(x: s * 0.26, y: s * 0.22, width: s * 0.22, height: s * 0.14))
            c.fillEllipse(in: CGRect(x: s * 0.22, y: s * 0.40, width: s * 0.07, height: s * 0.07))
        }
    }

    /// Radial rays for the hero entrance: wide coloured rays alternating with thin white ones.
    /// Cached by the colour's components, so the texture prewarmed when a game starts is reused.
    func rays(color: UIColor) -> SKTexture {
        make("rays-\(Self.colorKey(color))", size: 512) { c, s in
            let center = CGPoint(x: s / 2, y: s / 2)
            let count = 24
            for k in 0..<count {
                let a = CGFloat(k) / CGFloat(count) * 2 * .pi
                let half: CGFloat = k % 2 == 0 ? 0.075 : 0.04
                let p = UIBezierPath()
                p.move(to: center)
                p.addLine(to: CGPoint(x: center.x + cos(a - half) * s, y: center.y + sin(a - half) * s))
                p.addLine(to: CGPoint(x: center.x + cos(a + half) * s, y: center.y + sin(a + half) * s))
                p.close()
                c.setFillColor((k % 2 == 0 ? color.withAlphaComponent(0.6) : UIColor(white: 1, alpha: 0.42)).cgColor)
                c.addPath(p.cgPath)
                c.fillPath()
            }
        }
    }

    private static func colorKey(_ color: UIColor) -> String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        _ = color.getRed(&r, green: &g, blue: &b, alpha: &a)
        return "\(Int((r * 255).rounded()))-\(Int((g * 255).rounded()))-\(Int((b * 255).rounded()))"
    }
}
