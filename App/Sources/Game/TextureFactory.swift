import SpriteKit
import UIKit

/// Procedurally drawn, original effect textures (rings, sparkles, bubble, rays).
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

    /// Body-circle disc: soft fill (seat colour in versus) + tier-coloured ring.
    func ring(tier: Int, seat: Int?, danger: Bool = false) -> SKTexture {
        make("ring-\(tier)-\(seat ?? -1)-\(danger)", size: 128) { c, s in
            let rect = CGRect(x: 6, y: 6, width: s - 12, height: s - 12)
            let fill: UIColor = seat.map { Theme.seatColor($0).withAlphaComponent(0.30) }
                ?? UIColor.white.withAlphaComponent(0.16)
            c.setFillColor(fill.cgColor)
            c.fillEllipse(in: rect)
            c.setLineWidth(7)
            if tier >= 12 {
                let center = CGPoint(x: s / 2, y: s / 2)
                let r = rect.width / 2
                let segments = 48
                for k in 0..<segments {
                    let a0 = CGFloat(k) / CGFloat(segments) * 2 * .pi
                    let a1 = CGFloat(k + 1) / CGFloat(segments) * 2 * .pi + 0.02
                    c.setStrokeColor(UIColor(hue: CGFloat(k) / CGFloat(segments), saturation: 0.75, brightness: 1, alpha: 1).cgColor)
                    c.addArc(center: center, radius: r, startAngle: a0, endAngle: a1, clockwise: false)
                    c.strokePath()
                }
            } else {
                c.setStrokeColor((danger ? UIColor.systemRed : Theme.tierColor(max(tier, 1))).cgColor)
                c.strokeEllipse(in: rect)
            }
            // thin inner highlight
            c.setLineWidth(2)
            c.setStrokeColor(UIColor.white.withAlphaComponent(0.55).cgColor)
            c.strokeEllipse(in: rect.insetBy(dx: 7, dy: 7))
        }
    }

    /// Soft fill under a character (seat colour in versus, faint white in solo).
    func disc(seat: Int?) -> SKTexture {
        make("disc-\(seat ?? -1)", size: 128) { c, s in
            let rect = CGRect(x: 6, y: 6, width: s - 12, height: s - 12)
            let fill: UIColor = seat.map { Theme.seatColor($0).withAlphaComponent(0.34) }
                ?? UIColor.white.withAlphaComponent(0.22)
            c.setFillColor(fill.cgColor)
            c.fillEllipse(in: rect)
        }
    }

    /// Tier-coloured outline drawn ON TOP of the character, exactly on its body circle,
    /// with a thin white halo so it reads on any sprite colour.
    func outline(tier: Int, seat: Int? = nil, danger: Bool = false) -> SKTexture {
        make("outline-\(tier)-\(seat ?? -1)-\(danger)", size: 160) { c, s in
            let rect = CGRect(x: 10, y: 10, width: s - 20, height: s - 20)
            // Outer band: owner colour in versus (blue = me, red = opponent), white halo in solo.
            if let seat {
                c.setLineWidth(15)
                c.setStrokeColor(Theme.seatColor(seat).cgColor)
                c.strokeEllipse(in: rect.insetBy(dx: -2, dy: -2))
                c.setLineWidth(3)
                c.setStrokeColor(UIColor.white.cgColor)
                c.strokeEllipse(in: rect.insetBy(dx: 3.5, dy: 3.5))
            } else {
                c.setLineWidth(9)
                c.setStrokeColor(UIColor.white.withAlphaComponent(0.85).cgColor)
                c.strokeEllipse(in: rect)
            }
            c.setLineWidth(5.5)
            if tier >= 12 && !danger {
                let center = CGPoint(x: s / 2, y: s / 2)
                let segments = 48
                for k in 0..<segments {
                    let a0 = CGFloat(k) / CGFloat(segments) * 2 * .pi
                    let a1 = CGFloat(k + 1) / CGFloat(segments) * 2 * .pi + 0.02
                    c.setStrokeColor(UIColor(hue: CGFloat(k) / CGFloat(segments), saturation: 0.8, brightness: 1, alpha: 1).cgColor)
                    c.addArc(center: center, radius: rect.width / 2, startAngle: a0, endAngle: a1, clockwise: false)
                    c.strokePath()
                }
            } else {
                c.setStrokeColor((danger ? UIColor.systemRed : Theme.tierColor(max(tier, 1))).cgColor)
                c.strokeEllipse(in: rect)
            }
        }
    }

    /// Soft glow ring used for "same tier" / "can capture" highlights.
    func glow() -> SKTexture {
        make("glow", size: 128) { c, s in
            let center = CGPoint(x: s / 2, y: s / 2)
            let colors = [UIColor.white.withAlphaComponent(0).cgColor, UIColor.white.withAlphaComponent(0.9).cgColor,
                          UIColor.white.withAlphaComponent(0).cgColor] as CFArray
            if let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0.72, 0.86, 1]) {
                c.drawRadialGradient(g, startCenter: center, startRadius: 0, endCenter: center, endRadius: s / 2, options: [])
            }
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

    /// Golden dashed ring for shielded characters (守护).
    func shield() -> SKTexture {
        make("shield", size: 128) { c, s in
            c.setLineWidth(6)
            c.setLineDash(phase: 0, lengths: [10, 7])
            c.setStrokeColor(UIColor(hex: 0xFFC83D).cgColor)
            c.strokeEllipse(in: CGRect(x: 6, y: 6, width: s - 12, height: s - 12))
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
