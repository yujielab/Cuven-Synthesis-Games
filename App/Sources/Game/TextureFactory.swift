import SpriteKit
import UIKit

/// Procedurally drawn, original effect textures (silhouettes, sparkles, bubble, rays).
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

    /// Radial rays for the hero entrance.
    func rays(color: UIColor) -> SKTexture {
        make("rays-\(color.hashValue)", size: 512) { c, s in
            let center = CGPoint(x: s / 2, y: s / 2)
            for k in 0..<18 {
                let a = CGFloat(k) / 18 * 2 * .pi
                let p = UIBezierPath()
                p.move(to: center)
                p.addLine(to: CGPoint(x: center.x + cos(a - 0.08) * s, y: center.y + sin(a - 0.08) * s))
                p.addLine(to: CGPoint(x: center.x + cos(a + 0.08) * s, y: center.y + sin(a + 0.08) * s))
                p.close()
                c.setFillColor((k % 2 == 0 ? color : UIColor.white).withAlphaComponent(0.55).cgColor)
                c.addPath(p.cgPath)
                c.fillPath()
            }
        }
    }
}
