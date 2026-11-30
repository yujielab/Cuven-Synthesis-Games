import MergeCore
import SpriteKit
import UIKit

/// Callbacks from the scene to the game controller.
protocol JarSceneDriver: AnyObject {
    func jarTick(_ dt: Double)
    func jarAim(x: Double)
    func jarRelease(x: Double)
}

/// How a character picture sits on its physics circle. The circle encloses the whole drawing
/// (ears, props and halos included) plus the owner outline in versus, so pieces never overlap,
/// and nothing round is drawn behind a character.
enum PieceLook {
    /// Owner outline in versus, as a fraction of the picture side.
    static let outlineGrow: CGFloat = 0.035
    /// Same-tier highlight: a soft glow in the character's own shape.
    static let glowGrow: CGFloat = 0.05
    static let glowSoft: CGFloat = 0.05

    /// Picture side for a character on a circle of `radius`.
    static func side(_ info: CharacterInfo, radius: CGFloat, outlined: Bool) -> CGFloat {
        radius / (CGFloat(info.circle.r) + (outlined ? outlineGrow : 0))
    }

    static func place(_ sprite: SKSpriteNode, _ info: CharacterInfo, side: CGFloat) {
        sprite.texture = Catalog.shared.texture(info)
        sprite.size = CGSize(width: side, height: side)
        sprite.anchorPoint = CGPoint(x: info.circle.cx, y: 1 - info.circle.cy)
    }

    /// Lines a silhouette (child of the character sprite) up with the picture.
    static func placeSilhouette(_ node: SKSpriteNode, _ info: CharacterInfo, side: CGFloat) {
        let pad = TextureFactory.silhouettePad
        let k = 1 + 2 * pad
        node.size = CGSize(width: side * k, height: side * k)
        node.anchorPoint = CGPoint(x: (CGFloat(info.circle.cx) + pad) / k, y: (1 - CGFloat(info.circle.cy) + pad) / k)
        node.position = .zero
    }
}

/// One character (or bubble) on screen: an upright sprite that fits inside its body circle.
final class BodyNode: SKNode {
    let bodyId: Int
    private(set) var tier: Int
    private(set) var owner: Int
    let sprite = SKSpriteNode()
    /// Owner colour in versus, hugging the character's own outline (child of the sprite).
    let outline = SKSpriteNode()
    /// Same-tier highlight, also in the character's shape (child of the sprite).
    let glow = SKSpriteNode()
    /// Guard badge (狮萨's skill).
    let shield = SKSpriteNode(texture: TextureFactory.shared.shieldBadge())
    var lean: CGFloat = 0
    var leanVel: CGFloat = 0
    var squash: CGFloat = 0
    var radius: CGFloat = 10
    var shielded = false
    var inDanger = false
    var sweat: SKSpriteNode?
    /// White flash on the picture itself (0...1), e.g. right after it was born from a merge.
    var flash: CGFloat = 0
    /// Scene time of the last speed line / landing dust (throttles those effects per piece).
    var lastTrail: Double = -10
    var lastDust: Double = -10
    private var currentSet = ""
    private var numberLabel: SKLabelNode?
    /// Tier and size the number label was last laid out for (it is only rebuilt when they change).
    private var numberKey = ""

    func setTierNumber(visible: Bool) {
        guard visible, tier > 0 else {
            numberLabel?.removeFromParent()
            numberLabel = nil
            numberKey = ""
            return
        }
        let label = numberLabel ?? {
            let l = SKLabelNode(fontNamed: "AvenirNext-Heavy")
            l.verticalAlignmentMode = .center
            l.horizontalAlignmentMode = .center
            l.zPosition = 6
            let bg = SKShapeNode()
            bg.name = "bg"
            bg.zPosition = -1
            bg.lineWidth = 0
            l.addChild(bg)
            addChild(l)
            numberLabel = l
            return l
        }()
        let key = "\(tier)-\(Int((radius * 4).rounded()))"
        if key == numberKey { return }
        numberKey = key
        label.text = "\(tier)"
        let fs = max(9, min(16, radius * 0.42))
        label.fontSize = fs
        label.fontColor = UIColor(hex: 0x4A3B33)
        label.position = CGPoint(x: 0, y: -radius * 0.72)
        if let bg = label.childNode(withName: "bg") as? SKShapeNode {
            let w = fs * (tier >= 10 ? 1.7 : 1.25), h = fs * 1.2
            bg.path = CGPath(roundedRect: CGRect(x: -w / 2, y: -h / 2, width: w, height: h),
                             cornerWidth: fs * 0.3, cornerHeight: fs * 0.3, transform: nil)
            bg.fillColor = Theme.tierColor(tier).withAlphaComponent(0.95)
        }
    }

    init(body: Body) {
        bodyId = body.id
        tier = body.tier
        owner = body.owner
        super.init()
        glow.alpha = 0
        glow.color = .white
        glow.colorBlendFactor = 1
        outline.zPosition = -1
        outline.colorBlendFactor = 1
        shield.alpha = 0
        shield.zPosition = 4
        sprite.addChild(glow)
        sprite.addChild(outline)
        addChild(sprite)
        addChild(shield)
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Updates textures for tier/owner; returns true if the owner changed.
    @discardableResult
    func configure(tier: Int, owner: Int, colorIndex: Int, set: String, radius: CGFloat, versus: Bool, danger: Bool) -> Bool {
        let ownerChanged = owner != self.owner
        let changed = tier != self.tier || ownerChanged || set != currentSet || abs(radius - self.radius) > 0.01
            || sprite.texture == nil
        self.tier = tier
        self.owner = owner
        self.radius = radius
        inDanger = danger
        guard changed else { return false }
        currentSet = set
        // The node sits at z = tier, so the glow lands at scene z -1: under every character
        // (z >= 0), above the guide, ghost and danger line. It only shows in the gaps.
        glow.zPosition = -CGFloat(tier) - 1
        // The guard badge stays inside the body circle (farthest point about 0.9 r).
        shield.size = CGSize(width: radius * 0.5, height: radius * 0.5)
        shield.position = CGPoint(x: radius * 0.45, y: radius * 0.45)
        if tier == 0 {
            let d = radius * 2
            sprite.texture = TextureFactory.shared.bubble()
            sprite.size = CGSize(width: d, height: d)
            sprite.anchorPoint = CGPoint(x: 0.5, y: 0.5)
            outline.isHidden = true
            glow.isHidden = true
        } else if let info = Catalog.shared.character(set: set, tier: tier) {
            let side = PieceLook.side(info, radius: radius, outlined: versus)
            PieceLook.place(sprite, info, side: side)
            outline.isHidden = !versus
            if versus {
                outline.texture = TextureFactory.shared.silhouette(info, grow: PieceLook.outlineGrow)
                outline.color = Theme.seatColor(colorIndex)
                PieceLook.placeSilhouette(outline, info, side: side)
            }
            glow.isHidden = false
            glow.texture = TextureFactory.shared.silhouette(info, grow: PieceLook.glowGrow, soft: PieceLook.glowSoft)
            PieceLook.placeSilhouette(glow, info, side: side)
        }
        return ownerChanged
    }
}

/// Small deterministic generator, so a set's backdrop pattern looks the same every game.
private struct PatternRNG {
    var state: UInt64

    /// Next value in 0..<1.
    mutating func next() -> CGFloat {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return CGFloat(state >> 40) / 16_777_216
    }
}

final class JarScene: SKScene {
    weak var driver: JarSceneDriver?

    let config: JarConfig
    /// Character set per owner seat.
    var ownerSets: [String] {
        didSet { if ownerSets != oldValue { buildBackdrop() } }
    }
    let versus: Bool
    let margin: CGFloat = 10
    let topSpace: CGFloat = 84

    /// Everything that belongs to the jar (glass, pieces, aim, effects): shaken as one.
    private let stage = SKNode()
    private let jar = SKNode()
    /// Set-themed motifs printed very faintly on the glass.
    private let backdrop = SKNode()
    /// Short-lived particles and labels.
    private let effects = SKNode()
    private var nodes: [Int: BodyNode] = [:]
    private var bornFromMerge: Set<Int> = []
    private let held = SKNode()
    private let heldSprite = SKSpriteNode()
    private let heldOutline = SKSpriteNode()
    private let ghost = SKSpriteNode()
    private let guide = SKShapeNode()
    private let glassStroke = SKShapeNode()
    private let dangerLine = SKShapeNode()
    /// Soft red glow under the danger line.
    private let dangerBand = SKSpriteNode()
    /// Red wash from the top edge of the jar while in danger.
    private let vignette = SKSpriteNode()
    /// Smoothed danger level actually shown.
    private var shownDanger: CGFloat = 0
    private var lastTime: TimeInterval = 0
    private var time: Double = 0
    private var aiming = false
    private var touchDown = false

    /// What the held piece looks like right now.
    private(set) var heldTier: Int?
    private var heldOwner = 0
    private(set) var heldX: Double = 180
    var aimEnabled = false
    var showGuide = true
    /// Tier whose characters glow (same tier as the held piece).
    private var highlightTier: Int?
    /// Seat that may capture (versus): opponent pieces of highlightTier glow in this seat's colour.
    private var highlightSeat: Int?
    /// Same-tier glow in solo and on your own pieces: a warm gold that stands out on the cream jar.
    private let highlightColor = UIColor(hex: 0xF5B700)
    var dangerLevel: Double = 0
    var showTierNumbers = false
    /// The seat shown in blue ("me"); the other seat is red.
    var localSeat = 0
    func colorIndex(_ owner: Int) -> Int { owner == localSeat ? 0 : 1 }
    func seatUIColor(_ owner: Int) -> UIColor { Theme.seatColor(colorIndex(owner)) }

    /// Most transient effect nodes alive at once; low-priority effects (trails, dust) are
    /// skipped and bursts trimmed beyond it.
    private static let particleBudget = 260
    private static let glassEdge = UIColor(hex: 0x8A6A58, alpha: 0.6)
    private static let glassEdgeDanger = UIColor(hex: 0xFF5A4E, alpha: 0.85)
    private static let bandRest: CGFloat = 0.22
    private static let gold = UIColor(hex: 0xFFD23F)

    init(config: JarConfig, ownerSets: [String], versus: Bool) {
        self.config = config
        self.ownerSets = ownerSets
        self.versus = versus
        super.init(size: CGSize(width: config.width + 2 * margin, height: config.height + margin + topSpace))
        scaleMode = .aspectFit
        backgroundColor = .clear
        anchorPoint = .zero
        TextureFactory.shared.prewarmEffects()
        buildScene()
        prewarmSilhouettes()
        prewarmRays()
    }

    required init?(coder: NSCoder) { fatalError() }

    // MARK: Coordinates

    func scenePoint(_ p: Vec2) -> CGPoint { CGPoint(x: margin + p.x, y: margin + p.y) }
    func jarX(_ sceneX: CGFloat) -> Double { Double(sceneX - margin) }

    /// Outer rectangle of the glass body (4 pt walls around the physics area, open to the lip).
    private var glassRect: CGRect {
        CGRect(x: margin - 4, y: margin - 4, width: CGFloat(config.width) + 8, height: CGFloat(config.height) + 26)
    }

    // MARK: Build

    /// Builds the glow (and versus outline) silhouettes up front, so a new tier appearing
    /// mid-game does not stall a frame while its merge effects play.
    private func prewarmSilhouettes() {
        for s in Set(ownerSets) {
            for t in 1...Tier.count {
                guard let info = Catalog.shared.character(set: s, tier: t) else { continue }
                _ = TextureFactory.shared.silhouette(info, grow: PieceLook.glowGrow, soft: PieceLook.glowSoft)
                if versus {
                    _ = TextureFactory.shared.silhouette(info, grow: PieceLook.outlineGrow)
                }
            }
        }
    }

    /// Draws the hero-entrance rays in the colours the controllers pass, so the cut-in starts instantly.
    private func prewarmRays() {
        if versus {
            _ = TextureFactory.shared.rays(color: Theme.seatColor(0))
            _ = TextureFactory.shared.rays(color: Theme.seatColor(1))
        } else if let set = ownerSets.first {
            _ = TextureFactory.shared.rays(color: Theme.setUIColor(set))
        }
    }

    private func buildScene() {
        let w = CGFloat(config.width)
        let body = glassRect
        addChild(stage)

        // Glass body: gradient, wall shading, highlight streaks and floor, all in one texture.
        let glass = SKSpriteNode(texture: TextureFactory.shared.jarGlass(size: body.size))
        glass.anchorPoint = .zero
        glass.size = body.size
        glass.position = body.origin
        glass.zPosition = -24
        stage.addChild(glass)

        stage.addChild(backdrop)
        buildBackdrop()

        // Outline, plus a thin white inner edge that reads as the thickness of the glass.
        glassStroke.path = TextureFactory.jarPath(body, minYRadius: TextureFactory.jarBottomRadius,
                                                  maxYRadius: TextureFactory.jarTopRadius)
        glassStroke.fillColor = .clear
        glassStroke.strokeColor = Self.glassEdge
        glassStroke.lineWidth = 3
        glassStroke.zPosition = -13
        stage.addChild(glassStroke)
        let inner = SKShapeNode(path: TextureFactory.jarPath(body.insetBy(dx: 3, dy: 3),
                                                             minYRadius: TextureFactory.jarBottomRadius - 3,
                                                             maxYRadius: TextureFactory.jarTopRadius))
        inner.fillColor = .clear
        inner.strokeColor = UIColor(white: 1, alpha: 0.8)
        inner.lineWidth = 1.5
        inner.zPosition = -14
        stage.addChild(inner)

        // Rim: a slightly wider lip across the top of the jar, with a shaded underside.
        let lipRect = CGRect(x: margin - 9, y: body.maxY - 5, width: w + 18, height: 11)
        let lip = SKShapeNode(rect: lipRect, cornerRadius: 5.5)
        lip.fillColor = UIColor(hex: 0xFFFDF8)
        lip.strokeColor = Self.glassEdge
        lip.lineWidth = 2.5
        lip.zPosition = -12
        stage.addChild(lip)
        let lipShade = SKShapeNode(rect: CGRect(x: lipRect.minX + 3, y: lipRect.minY + 2, width: lipRect.width - 6, height: 3.5),
                                   cornerRadius: 1.75)
        lipShade.fillColor = UIColor(hex: 0xF0D8C0)
        lipShade.strokeColor = .clear
        lipShade.lineWidth = 0
        lipShade.zPosition = -11
        stage.addChild(lipShade)

        // Danger line: a soft glow band under rounded dashes.
        let lineY = margin + CGFloat(config.dangerLineY)
        dangerBand.texture = TextureFactory.shared.band()
        dangerBand.size = CGSize(width: w, height: 18)
        dangerBand.position = CGPoint(x: margin + w / 2, y: lineY)
        dangerBand.color = UIColor(hex: 0xFF6F61)
        dangerBand.colorBlendFactor = 1
        dangerBand.alpha = Self.bandRest
        dangerBand.zPosition = -7
        stage.addChild(dangerBand)
        let path = CGMutablePath()
        path.move(to: CGPoint(x: margin + 5, y: lineY))
        path.addLine(to: CGPoint(x: margin + w - 5, y: lineY))
        dangerLine.path = path.copy(dashingWithPhase: 0, lengths: [11, 8])
        dangerLine.strokeColor = UIColor(hex: 0xFF6F61, alpha: 0.55)
        dangerLine.lineWidth = 2.5
        dangerLine.lineCap = .round
        dangerLine.zPosition = -5
        stage.addChild(dangerLine)
        let vTop = body.maxY - 3
        let vBottom = lineY - 70
        vignette.texture = TextureFactory.shared.fade()
        vignette.anchorPoint = CGPoint(x: 0.5, y: 1)
        vignette.size = CGSize(width: w + 2, height: vTop - vBottom)
        vignette.position = CGPoint(x: margin + w / 2, y: vTop)
        vignette.color = UIColor(hex: 0xFF3B3B)
        vignette.colorBlendFactor = 1
        vignette.alpha = 0
        vignette.zPosition = -21
        stage.addChild(vignette)

        stage.addChild(jar)
        stage.addChild(effects)

        guide.strokeColor = UIColor(hex: 0x8A6A58, alpha: 0.35)
        guide.lineWidth = 2
        guide.lineCap = .round
        guide.zPosition = -3
        stage.addChild(guide)
        ghost.alpha = 0.35
        ghost.zPosition = -4
        // The landing preview breathes gently, so it reads as a hint rather than a piece.
        ghost.run(.repeatForever(.sequence([.fadeAlpha(to: 0.22, duration: 0.7), .fadeAlpha(to: 0.4, duration: 0.7)])))
        stage.addChild(ghost)

        heldSprite.zPosition = 1
        heldOutline.zPosition = -1
        heldOutline.colorBlendFactor = 1
        heldSprite.addChild(heldOutline)
        // A small float upwards only (never down into the pile below).
        let bob = SKAction.moveBy(x: 0, y: 2, duration: 0.7)
        bob.timingMode = .easeInEaseOut
        heldSprite.run(.repeatForever(.sequence([bob, bob.reversed()])))
        held.addChild(heldSprite)
        held.zPosition = 30
        stage.addChild(held)
        held.isHidden = true
    }

    /// Scatters the sets' motifs (stars, sparkles, bats, steam...) faintly over the glass,
    /// in a staggered grid. A few of them twinkle slowly.
    private func buildBackdrop() {
        backdrop.removeAllChildren()
        var sets: [String] = []
        for s in ownerSets where !sets.contains(s) { sets.append(s) }
        guard !sets.isEmpty else { return }
        let seed: UInt64 = sets.joined().unicodeScalars.reduce(UInt64(1_469_598_103_934_665_603)) {
            (acc: UInt64, u: Unicode.Scalar) -> UInt64 in (acc ^ UInt64(u.value)) &* 1_099_511_628_211
        }
        var rng = PatternRNG(state: seed)
        let w = CGFloat(config.width), h = CGFloat(config.height)
        let cols = 4, rows = 9
        let cellW = w / CGFloat(cols), cellH = (h - 16) / CGFloat(rows)
        for row in 0..<rows {
            for col in 0..<cols {
                let set = sets[(row + col) % sets.count]
                let motifs = TextureFactory.shared.motifs(for: set)
                let tex = motifs[Int(rng.next() * CGFloat(motifs.count)) % motifs.count]
                let m = SKSpriteNode(texture: tex)
                let side = 9 + rng.next() * 7
                m.size = CGSize(width: side, height: side)
                let stagger: CGFloat = row % 2 == 0 ? 0.28 : 0.72
                let x = (CGFloat(col) + stagger + (rng.next() - 0.5) * 0.3) * cellW
                let y = (CGFloat(row) + 0.5 + (rng.next() - 0.5) * 0.4) * cellH + 8
                m.position = CGPoint(x: margin + min(max(x, 10), w - 10), y: margin + y)
                m.zRotation = (rng.next() - 0.5) * 0.9
                m.color = Theme.setUIColor(set)
                m.colorBlendFactor = 1
                let a = 0.09 + rng.next() * 0.06
                m.alpha = a
                m.zPosition = -22
                backdrop.addChild(m)
                if (row * cols + col) % 5 == 0 {
                    let dim = SKAction.fadeAlpha(to: a * 0.3, duration: 1.6 + Double(rng.next()))
                    let back = SKAction.fadeAlpha(to: a, duration: 1.6)
                    dim.timingMode = .easeInEaseOut
                    back.timingMode = .easeInEaseOut
                    m.run(.repeatForever(.sequence([dim, back])))
                }
            }
        }
    }

    // MARK: Frame loop

    override func update(_ currentTime: TimeInterval) {
        let dt = lastTime == 0 ? 1.0 / 60 : min(currentTime - lastTime, 0.1)
        lastTime = currentTime
        time += dt
        driver?.jarTick(dt)
        animateNodes(dt)
        updateDangerVisuals()
    }

    // MARK: Bodies

    /// Mirrors the simulation state onto sprites.
    func sync(_ bodies: [Body]) {
        var seen = Set<Int>()
        for b in bodies {
            seen.insert(b.id)
            let node: BodyNode
            if let n = nodes[b.id] {
                node = n
            } else {
                node = BodyNode(body: b)
                nodes[b.id] = node
                jar.addChild(node)
                if bornFromMerge.remove(b.id) != nil {
                    // Grows into its circle; never larger than it, so it never covers a neighbour.
                    node.setScale(0.6)
                    let grow = SKAction.scale(to: 1.0, duration: 0.16)
                    grow.timingMode = .easeOut
                    node.run(grow)
                    // A white flash and a little squash that settles (both stay inside the piece).
                    node.flash = 0.9
                    node.squash = 0.12
                }
            }
            let set = b.tier == 0 ? "" : ownerSets[min(b.owner, ownerSets.count - 1)]
            let danger = b.top > config.dangerLineY && b.age > 1.2
            let flipped = node.configure(tier: b.tier, owner: b.owner, colorIndex: colorIndex(b.owner), set: set,
                                         radius: CGFloat(b.radius), versus: versus, danger: danger)
            if flipped { flip(node) }
            node.setTierNumber(visible: showTierNumbers)
            let target = scenePoint(b.pos)
            let dx = target.x - node.position.x, dy = target.y - node.position.y
            if dx * dx + dy * dy > 400 && node.parent != nil && node.position != .zero {
                // Big jump (snapshot correction): glide instead of teleporting.
                node.position = CGPoint(x: node.position.x + dx * 0.35, y: node.position.y + dy * 0.35)
            } else {
                node.position = target
            }
            // Falling fast: faint speed lines in the space it just left.
            if b.vel.y < -480 && b.age > 0.06 { trail(node, speed: CGFloat(-b.vel.y)) }
            // Lean into horizontal motion (the sprite stays upright otherwise).
            let targetLean = max(-0.32, min(0.32, CGFloat(-b.vel.x) * 0.0011))
            node.leanVel += (targetLean - node.lean) * 0.35
            node.zPosition = CGFloat(b.tier)
            node.shielded = b.shieldUntilPly >= 0 && versus
            updateSweat(node, danger: danger)
        }
        for (id, node) in nodes where !seen.contains(id) {
            nodes.removeValue(forKey: id)
            node.removeAllActions()
            node.run(.sequence([.group([.scale(to: 0.2, duration: 0.12), .fadeOut(withDuration: 0.12)]), .removeFromParent()]))
        }
    }

    /// Removes every node (used when a match is rebuilt from a snapshot).
    func reset() {
        for (_, n) in nodes { n.removeFromParent() }
        nodes.removeAll()
        effects.removeAllChildren()
    }

    func shields(activeFor ply: Int, bodies: [Body]) {
        for b in bodies { nodes[b.id]?.shielded = versus && b.shieldUntilPly >= ply }
    }

    private func updateSweat(_ node: BodyNode, danger: Bool) {
        if danger && node.sweat == nil && node.tier > 0 {
            let s = SKSpriteNode(texture: TextureFactory.shared.drop())
            // Kept inside the body circle, so it never covers a neighbour.
            let side: CGFloat = max(8, node.radius * 0.32)
            s.size = CGSize(width: side, height: side)
            s.position = CGPoint(x: node.radius * 0.55, y: node.radius * 0.5)
            s.zPosition = 5
            let slide: CGFloat = node.radius * 0.15
            s.run(.repeatForever(.sequence([.moveBy(x: 0, y: -slide, duration: 0.35), .moveBy(x: 0, y: slide, duration: 0)])))
            node.addChild(s)
            node.sweat = s
        } else if !danger, let s = node.sweat {
            s.removeFromParent()
            node.sweat = nil
        }
    }

    private func animateNodes(_ dt: Double) {
        let d = CGFloat(dt)
        let pulse = 0.55 + 0.45 * sin(time * 6)
        for (_, node) in nodes {
            // spring for lean
            node.leanVel *= 0.82
            node.lean += node.leanVel * min(d * 60, 2) * 0.5
            node.sprite.zRotation = node.lean
            // squash recovery + idle breathing; both only ever shrink the picture (scale <= 1),
            // so it never grows past its circle into a touching neighbour.
            node.squash *= max(0, 1 - d * 9)
            let breathe: CGFloat = 0.009 * (CGFloat(sin(time * 2.2 + Double(node.bodyId))) - 1)
            node.sprite.yScale = 1 - node.squash + breathe
            node.sprite.xScale = 1
            // highlight glow (in the character's shape)
            var glowAlpha: CGFloat = 0
            if let t = highlightTier, node.tier == t {
                if versus, let seat = highlightSeat {
                    node.glow.color = node.owner == seat ? highlightColor : seatUIColor(seat)
                    glowAlpha = (node.owner == seat ? 0.6 : 0.95) * pulse
                } else {
                    node.glow.color = highlightColor
                    glowAlpha = 0.85 * pulse
                }
            }
            node.glow.alpha = glowAlpha
            node.shield.alpha = node.shielded ? 1 : 0
            if node.shielded {
                node.shield.position.y = node.radius * 0.45 + 1.5 * CGFloat(sin(time * 3 + Double(node.bodyId)))
            }
            node.flash = max(0, node.flash - d * 4)
            // In danger (poking above the line for a while): a soft red pulse.
            if node.inDanger && node.tier > 0 {
                node.sprite.color = .systemRed
                node.sprite.colorBlendFactor = 0.18 + 0.17 * CGFloat(sin(time * 8) * 0.5 + 0.5)
            } else if node.flash > 0.001 {
                node.sprite.color = .white
                node.sprite.colorBlendFactor = node.flash * 0.75
            } else if node.sprite.colorBlendFactor != 0 {
                node.sprite.colorBlendFactor = 0
            }
        }
    }

    private func updateDangerVisuals() {
        let level = CGFloat(max(0, min(1, dangerLevel)))
        if level == 0 && shownDanger == 0 { return }
        shownDanger += (level - shownDanger) * 0.15
        if level == 0 && shownDanger < 0.01 { shownDanger = 0 }
        let l = shownDanger
        let pulse = CGFloat(0.5 + 0.5 * sin(time * (6 + 6 * Double(l))))
        dangerBand.alpha = Self.bandRest + (0.3 + 0.4 * pulse) * l
        vignette.alpha = l * (0.4 + 0.35 * pulse)
        dangerLine.strokeColor = UIColor(hex: 0xFF6F61, alpha: 0.55 + 0.45 * l)
        dangerLine.lineWidth = 2.5 + 1.5 * l
        glassStroke.strokeColor = Self.mix(Self.glassEdge, Self.glassEdgeDanger, l * (0.45 + 0.55 * pulse))
    }

    private static func mix(_ a: UIColor, _ b: UIColor, _ t: CGFloat) -> UIColor {
        var ar: CGFloat = 0, ag: CGFloat = 0, ab: CGFloat = 0, aa: CGFloat = 0
        var br: CGFloat = 0, bg: CGFloat = 0, bb: CGFloat = 0, ba: CGFloat = 0
        _ = a.getRed(&ar, green: &ag, blue: &ab, alpha: &aa)
        _ = b.getRed(&br, green: &bg, blue: &bb, alpha: &ba)
        let k = max(0, min(1, t))
        return UIColor(red: ar + (br - ar) * k, green: ag + (bg - ag) * k, blue: ab + (bb - ab) * k,
                       alpha: aa + (ba - aa) * k)
    }

    private func flip(_ node: BodyNode) {
        let s = node.sprite
        s.removeAction(forKey: "flip")
        s.run(.sequence([.scaleX(to: 0.05, duration: 0.08), .scaleX(to: 1, duration: 0.12)]), withKey: "flip")
        sparkles(at: node.position, color: seatUIColor(node.owner), count: 8, spread: node.radius * 1.4)
    }

    // MARK: Held piece & aiming

    func setHeld(tier: Int?, owner: Int, x: Double) {
        heldTier = tier
        heldOwner = owner
        heldX = x
        guard let tier else {
            held.isHidden = true
            ghost.isHidden = true
            guide.isHidden = true
            highlightTier = nil
            highlightSeat = nil
            return
        }
        held.isHidden = false
        let r = CGFloat(config.radius(tier))
        if tier == 0 {
            heldSprite.texture = TextureFactory.shared.bubble()
            heldSprite.size = CGSize(width: r * 2, height: r * 2)
            heldSprite.anchorPoint = CGPoint(x: 0.5, y: 0.5)
            heldOutline.isHidden = true
            ghost.texture = heldSprite.texture
            ghost.size = heldSprite.size
            ghost.anchorPoint = heldSprite.anchorPoint
        } else if let info = Catalog.shared.character(set: ownerSets[min(owner, ownerSets.count - 1)], tier: tier) {
            let side = PieceLook.side(info, radius: r, outlined: versus)
            PieceLook.place(heldSprite, info, side: side)
            heldOutline.isHidden = !versus
            if versus {
                heldOutline.texture = TextureFactory.shared.silhouette(info, grow: PieceLook.outlineGrow)
                heldOutline.color = seatUIColor(owner)
                PieceLook.placeSilhouette(heldOutline, info, side: side)
            }
            // Landing preview: a faint copy of the character itself.
            PieceLook.place(ghost, info, side: side)
        }
        highlightTier = tier == 0 ? nil : tier
        highlightSeat = versus ? owner : nil
    }

    /// Dims the held piece while a drop is not allowed yet.
    func setHeldReady(_ ready: Bool) {
        held.alpha = ready ? 1 : 0.55
        guide.alpha = ready ? 1 : 0.4
    }

    func clearHighlight() {
        highlightTier = nil
        highlightSeat = nil
    }

    /// Moves the held piece and recomputes the landing preview.
    func updateAim(x: Double, bodies: [Body]) {
        guard let tier = heldTier else { return }
        let cx = config.clampDropX(x, tier: max(tier, 1))
        heldX = cx
        let r = config.radius(tier)
        let p = scenePoint(Vec2(cx, config.spawnY))
        held.position = p
        guard showGuide else { ghost.isHidden = true; guide.isHidden = true; return }
        // Landing height: highest contact with any body or the floor.
        var landY = r
        for b in bodies {
            let dx = abs(b.pos.x - cx)
            let rs = b.radius + r
            if dx < rs {
                let y = b.pos.y + (rs * rs - dx * dx).squareRoot()
                if y > landY { landY = y }
            }
        }
        landY = min(landY, config.spawnY)
        // No room below the held piece: a preview there would overlap it (or the pile).
        if landY > config.spawnY - 2 * r {
            ghost.isHidden = true
            guide.isHidden = true
            return
        }
        let g = scenePoint(Vec2(cx, landY))
        ghost.isHidden = false
        ghost.position = g
        guide.isHidden = false
        let path = CGMutablePath()
        path.move(to: CGPoint(x: p.x, y: p.y - CGFloat(r)))
        path.addLine(to: CGPoint(x: g.x, y: g.y + CGFloat(r)))
        guide.path = path.copy(dashingWithPhase: CGFloat(time * 30), lengths: [6, 6])
    }

    /// Animates the held piece to x (used for the opponent / AI aiming).
    func glideHeld(to x: Double, bodies: [Body]) {
        let target = config.clampDropX(x, tier: max(heldTier ?? 1, 1))
        let nx = heldX + (target - heldX) * 0.25
        updateAim(x: abs(target - nx) < 0.5 ? target : nx, bodies: bodies)
    }

    // MARK: Touch

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard aimEnabled, let t = touches.first else { return }
        touchDown = true
        driver?.jarAim(x: jarX(t.location(in: self).x))
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard aimEnabled, touchDown, let t = touches.first else { return }
        driver?.jarAim(x: jarX(t.location(in: self).x))
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard touchDown else { return }
        touchDown = false
        guard aimEnabled, let t = touches.first else { return }
        driver?.jarRelease(x: jarX(t.location(in: self).x))
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        touchDown = false
    }

    // MARK: Effects

    /// Visual reaction to simulation events. Sound/haptics are handled by the controller.
    func play(_ event: WorldEvent) {
        switch event {
        case .merged(let m):
            bornFromMerge.insert(m.newId)
            let p = scenePoint(m.pos)
            mergeBurst(at: p, radius: CGFloat(config.radius(m.tier)), tier: m.tier, chain: m.chain, owner: m.owner)
            if m.chain >= 2 { chainLabel(m.chain, at: p) }
            if m.captured {
                // Below the combo badge when both show.
                floatText("抢到了!", at: CGPoint(x: p.x, y: p.y + (m.chain >= 2 ? -8 : 24)), color: seatUIColor(m.owner), size: 20)
            }
            if m.chain >= 4 { shake(amount: min(2.5 + CGFloat(m.chain) * 0.6, 6)) }
        case .graduated(let pos, let owner, _, _, _, _):
            let p = scenePoint(pos)
            let accent = versus ? seatUIColor(owner) : setUIColor(owner)
            emitSparkles(in: effects, at: p, color: Self.gold, count: 36, spread: 160, z: 40)
            confettiRain(colors: [Self.gold, accent, UIColor(hex: 0xFF8FB8), UIColor(hex: 0x5BC0EB), .white], count: 28)
            floatText("毕业啦!", at: p, color: versus ? seatUIColor(owner) : UIColor(hex: 0xF5B700), size: 34,
                      shade: Self.labelShade)
            shake(amount: 7)
        case .bubblePopped(_, let target, let newTier, let prev, let owner, _):
            if let n = nodes[target] {
                emitSparkles(in: effects, at: n.position, color: .white, count: 14, spread: n.radius * 2, z: 40)
                let rainbow: [UIColor] = (0..<6).map { (k: Int) -> UIColor in
                    UIColor(hue: CGFloat(k) / 6, saturation: 0.55, brightness: 1, alpha: 1)
                }
                // Behind every character: it only shows in the gaps, never over a neighbour.
                confetti(in: effects, at: n.position, colors: rainbow, count: 10, spread: n.radius * 1.4 + 12, z: -2)
                n.flash = 0.9
                n.run(.sequence([.scale(to: 0.88, duration: 0.08), .scale(to: 1, duration: 0.1)]))
                if versus && prev != owner {
                    floatText("彩虹抢夺!", at: CGPoint(x: n.position.x, y: n.position.y + 30), color: seatUIColor(owner), size: 18)
                } else {
                    floatText("升级!", at: CGPoint(x: n.position.x, y: n.position.y + 30), color: Theme.tierColor(newTier), size: 18,
                              shade: Self.labelShade)
                }
            }
        case .skill(let s):
            let p = s.sourceId >= 0 ? scenePoint(s.pos) : CGPoint(x: size.width / 2, y: size.height * 0.6)
            skillBurst(at: p, color: versus ? seatUIColor(s.owner) : UIColor(hex: 0xFFC83D))
            for b in s.removed {
                let rp = scenePoint(b.pos)
                sparkles(at: rp, color: .white, count: 10, spread: CGFloat(b.radius) * 1.6)
            }
            if s.skill == .bigJump { shake(amount: 7) }
        case .impact(let id, let strength):
            if let n = nodes[id] {
                n.squash = max(n.squash, CGFloat(0.18 * strength + 0.04))
                // Hard landings kick up a little dust (at most a few times a second per piece).
                if strength >= 0.45 && time - n.lastDust > 0.35 {
                    n.lastDust = time
                    dust(at: CGPoint(x: n.position.x, y: n.position.y - n.radius * 0.88), radius: n.radius,
                         strength: CGFloat(strength))
                }
            }
        }
    }

    /// Brief arrow over the jar showing where someone just dropped.
    func markDrop(x: Double, owner: Int) {
        let arrow = SKShapeNode()
        let p = CGMutablePath()
        p.move(to: CGPoint(x: -11, y: 8))
        p.addLine(to: CGPoint(x: 11, y: 8))
        p.addLine(to: CGPoint(x: 0, y: -8))
        p.closeSubpath()
        arrow.path = p
        arrow.fillColor = versus ? seatUIColor(owner) : UIColor(hex: 0x8A6A58)
        arrow.strokeColor = .white
        arrow.lineWidth = 2
        arrow.lineJoin = .round
        arrow.position = CGPoint(x: margin + CGFloat(config.clampDropX(x, tier: 1)), y: size.height - 14)
        arrow.zPosition = 50
        addChild(arrow)
        arrow.run(.sequence([
            .repeat(.sequence([.moveBy(x: 0, y: -6, duration: 0.15), .moveBy(x: 0, y: 6, duration: 0.15)]), count: 3),
            .fadeOut(withDuration: 0.3), .removeFromParent(),
        ]))
    }

    func playOverflow(_ removed: [Body]) {
        for b in removed {
            let p = scenePoint(b.pos)
            floatText("挤出去了!", at: CGPoint(x: p.x, y: min(p.y, size.height - 40)), color: .systemRed, size: 18)
            sparkles(at: p, color: .systemRed, count: 10, spread: CGFloat(b.radius))
        }
    }

    func sparkles(at p: CGPoint, color: UIColor, count: Int, spread: CGFloat) {
        emitSparkles(in: effects, at: p, color: color, count: count, spread: spread, z: 40)
    }

    /// How many more transient effect nodes may be added right now.
    private var budgetLeft: Int { max(0, Self.particleBudget - effects.children.count) }

    /// Colour of an owner's character set.
    private func setUIColor(_ owner: Int) -> UIColor {
        guard !ownerSets.isEmpty else { return UIColor(hex: 0xFFB45A) }
        return Theme.setUIColor(ownerSets[min(max(owner, 0), ownerSets.count - 1)])
    }

    /// Twinkles (four-pointed, with a few five-pointed stars) flying outwards from `p`.
    private func emitSparkles(in parent: SKNode, at p: CGPoint, color: UIColor, count: Int, spread: CGFloat, z: CGFloat) {
        let n = parent === effects ? min(count, budgetLeft) : count
        guard n > 0 else { return }
        let twinkle = TextureFactory.shared.sparkle()
        let star = TextureFactory.shared.star()
        for k in 0..<n {
            let s = SKSpriteNode(texture: k % 4 == 3 ? star : twinkle)
            let sz = CGFloat.random(in: 7...15)
            s.size = CGSize(width: sz, height: sz)
            s.color = k % 3 == 0 ? .white : color
            s.colorBlendFactor = 1
            s.position = p
            s.zPosition = z
            let a = CGFloat(k) / CGFloat(n) * 2 * .pi + CGFloat.random(in: -0.3...0.3)
            let dist = spread * CGFloat.random(in: 0.5...1.0)
            let move = SKAction.moveBy(x: cos(a) * dist, y: sin(a) * dist, duration: 0.45)
            move.timingMode = .easeOut
            s.run(.sequence([
                .group([move, .rotate(byAngle: .pi, duration: 0.45),
                        .sequence([.wait(forDuration: 0.22), .fadeOut(withDuration: 0.23)]),
                        .scale(to: 0.3, duration: 0.45)]),
                .removeFromParent(),
            ]))
            parent.addChild(s)
        }
    }

    /// Confetti diamonds and strips: thrown up and out, then fluttering down as they fade.
    /// In the jar it is placed behind every character (z -2), so it only shows in the gaps.
    private func confetti(in parent: SKNode, at p: CGPoint, colors: [UIColor], count: Int, spread: CGFloat, z: CGFloat) {
        let n = parent === effects ? min(count, budgetLeft) : count
        guard n > 0, !colors.isEmpty else { return }
        let diamond = TextureFactory.shared.diamond()
        let strip = TextureFactory.shared.strip()
        for k in 0..<n {
            let s = SKSpriteNode(texture: k % 2 == 0 ? diamond : strip)
            let sz = CGFloat.random(in: 7...11)
            s.size = CGSize(width: sz, height: sz)
            s.color = colors[k % colors.count]
            s.colorBlendFactor = 1
            s.position = p
            s.zPosition = z
            s.zRotation = CGFloat.random(in: 0...(2 * CGFloat.pi))
            let a = CGFloat.random(in: 0.2...(CGFloat.pi - 0.2))
            let dist = spread * CGFloat.random(in: 0.55...1.0)
            let up = SKAction.moveBy(x: cos(a) * dist, y: sin(a) * dist * 0.85, duration: 0.3)
            up.timingMode = .easeOut
            let fall = SKAction.moveBy(x: cos(a) * dist * 0.25, y: -CGFloat.random(in: 24...42), duration: 0.5)
            fall.timingMode = .easeIn
            let flutter = SKAction.sequence([.scaleX(to: 0.25, duration: 0.12), .scaleX(to: 1, duration: 0.12)])
            s.run(.sequence([
                .group([.sequence([up, fall]),
                        .rotate(byAngle: CGFloat.random(in: -4...4), duration: 0.8),
                        .repeat(flutter, count: 3),
                        .sequence([.wait(forDuration: 0.48), .fadeOut(withDuration: 0.32)])]),
                .removeFromParent(),
            ]))
            parent.addChild(s)
        }
    }

    /// Confetti falling from the top of the jar (graduation), behind every character.
    private func confettiRain(colors: [UIColor], count: Int) {
        let n = min(count, budgetLeft)
        guard n > 0, !colors.isEmpty else { return }
        let diamond = TextureFactory.shared.diamond()
        let strip = TextureFactory.shared.strip()
        let w = CGFloat(config.width)
        let top = margin + CGFloat(config.height) + 6
        for k in 0..<n {
            let s = SKSpriteNode(texture: k % 2 == 0 ? diamond : strip)
            let sz = CGFloat.random(in: 8...12)
            s.size = CGSize(width: sz, height: sz)
            s.color = colors[k % colors.count]
            s.colorBlendFactor = 1
            s.position = CGPoint(x: margin + CGFloat.random(in: 8...(w - 8)), y: top + CGFloat.random(in: 0...30))
            s.zPosition = -2
            s.zRotation = CGFloat.random(in: 0...(2 * CGFloat.pi))
            s.alpha = 0
            let dur = Double.random(in: 1.0...1.5)
            let fall = SKAction.moveBy(x: CGFloat.random(in: -30...30), y: -CGFloat.random(in: 220...380), duration: dur)
            fall.timingMode = .easeIn
            let flutter = SKAction.sequence([.scaleX(to: 0.2, duration: 0.14), .scaleX(to: 1, duration: 0.14)])
            s.run(.sequence([
                .wait(forDuration: Double(k) * 0.025),
                .fadeIn(withDuration: 0.08),
                .group([fall,
                        .rotate(byAngle: CGFloat.random(in: -5...5), duration: dur),
                        .repeat(flutter, count: Int(dur / 0.28)),
                        .sequence([.wait(forDuration: dur * 0.6), .fadeOut(withDuration: dur * 0.4)])]),
                .removeFromParent(),
            ]))
            effects.addChild(s)
        }
    }

    /// Merge burst: twinkles in the tier colour plus confetti in the tier, set (or seat) and
    /// combo colours. Bigger for long chains and big characters.
    private func mergeBurst(at p: CGPoint, radius r: CGFloat, tier: Int, chain: Int, owner: Int) {
        let tierColor = Theme.tierColor(tier)
        let big = tier >= 8
        emitSparkles(in: effects, at: p, color: tierColor, count: 6 + min(chain, 6) * 2 + (big ? 4 : 0),
                     spread: r * 1.5, z: 40)
        let colors: [UIColor] = [tierColor, versus ? seatUIColor(owner) : setUIColor(owner), .white,
                                 Self.chainColor(max(chain, 2))]
        confetti(in: effects, at: p, colors: colors, count: 4 + min(chain, 5) * 2 + (big ? 4 : 0),
                 spread: r * 1.3 + 16, z: -2)
    }

    /// Speed lines above a piece that is falling fast (behind every character).
    private func trail(_ node: BodyNode, speed: CGFloat) {
        guard time - node.lastTrail >= 0.04, budgetLeft > 40 else { return }
        node.lastTrail = time
        let tex = TextureFactory.shared.streak()
        let r = node.radius
        let len = min(r * 1.3, 16 + speed * 0.02)
        let color = node.tier == 0 ? UIColor(hex: 0xFFB8E6) : Theme.tierColor(node.tier)
        for k in 0..<2 {
            let s = SKSpriteNode(texture: tex)
            s.size = CGSize(width: 3, height: len)
            let side: CGFloat = k == 0 ? -1 : 1
            s.position = CGPoint(x: node.position.x + side * r * CGFloat.random(in: 0.18...0.5),
                                 y: node.position.y + r * 0.55 + len * 0.5)
            s.color = color
            s.colorBlendFactor = 1
            s.alpha = 0.45
            s.zPosition = -2
            s.run(.sequence([.group([.fadeOut(withDuration: 0.22), .scaleY(to: 0.3, duration: 0.22)]), .removeFromParent()]))
            effects.addChild(s)
        }
    }

    /// A few specks of dust skidding sideways from a hard landing (behind every character, so
    /// they only show in the gaps).
    private func dust(at p: CGPoint, radius: CGFloat, strength: CGFloat) {
        let n = min(budgetLeft, 3 + Int(strength * 3))
        guard n > 0 else { return }
        let diamond = TextureFactory.shared.diamond()
        let twinkle = TextureFactory.shared.sparkle()
        for k in 0..<n {
            let s = SKSpriteNode(texture: k % 2 == 0 ? diamond : twinkle)
            let sz = CGFloat.random(in: 4...7)
            s.size = CGSize(width: sz, height: sz)
            s.color = k % 3 == 0 ? UIColor(hex: 0xF3DDC6) : UIColor(hex: 0xD8B48E)
            s.colorBlendFactor = 1
            s.alpha = 0.9
            let side: CGFloat = k % 2 == 0 ? -1 : 1
            s.position = CGPoint(x: p.x + side * radius * CGFloat.random(in: 0.2...0.5), y: max(p.y, margin + 3))
            s.zPosition = -2
            let move = SKAction.moveBy(x: side * CGFloat.random(in: 10...22) * (0.6 + strength),
                                       y: CGFloat.random(in: 3...12), duration: 0.32)
            move.timingMode = .easeOut
            s.run(.sequence([
                .group([move, .fadeOut(withDuration: 0.32), .scale(to: 0.3, duration: 0.32),
                        .rotate(byAngle: side * 2, duration: 0.32)]),
                .removeFromParent(),
            ]))
            effects.addChild(s)
        }
    }

    /// Skill burst: sparkles and stars flying outwards at scattered angles and distances, so they
    /// read as a burst, never as a ring around a character.
    private func skillBurst(at p: CGPoint, color: UIColor) {
        let twinkle = TextureFactory.shared.sparkle()
        let star = TextureFactory.shared.star()
        let n = min(16, budgetLeft)
        for k in 0..<n {
            let a = CGFloat(k) / CGFloat(n) * 2 * .pi + CGFloat.random(in: -0.3...0.3)
            let s = SKSpriteNode(texture: k % 2 == 0 ? twinkle : star)
            s.size = CGSize(width: k % 2 == 0 ? 16 : 12, height: k % 2 == 0 ? 16 : 12)
            s.color = k % 4 == 1 ? .white : color
            s.colorBlendFactor = 1
            s.position = p
            s.zPosition = 39
            effects.addChild(s)
            let dist: CGFloat = CGFloat.random(in: 70...130)
            let move = SKAction.moveBy(x: cos(a) * dist, y: sin(a) * dist, duration: 0.45)
            move.timingMode = .easeOut
            s.run(.sequence([.group([move,
                                     .rotate(byAngle: 3, duration: 0.45),
                                     .sequence([.wait(forDuration: 0.2), .fadeOut(withDuration: 0.25)])]),
                             .removeFromParent()]))
        }
        confetti(in: effects, at: p, colors: [color, .white, Self.gold], count: 8, spread: 70, z: -2)
    }

    /// Combo colours, cool to hot as the chain grows: sky, green, orange, coral, purple, gold.
    private static func chainColor(_ chain: Int) -> UIColor {
        let hexes: [UInt32] = [0x4FB6F0, 0x37BF7E, 0xFF9F2E, 0xFF5C7A, 0xA061F0, 0xF2A900]
        return UIColor(hex: hexes[max(0, min(chain - 2, hexes.count - 1))])
    }

    /// Combo badge: a coloured pill that pops in (overshoots, then settles), then floats away.
    /// Only the badge scales; the pieces are never scaled up.
    func chainLabel(_ chain: Int, at p: CGPoint) {
        let words = chain >= 6 ? "\(chain) 连!! 超神!" : chain >= 4 ? "\(chain) 连! 太强了" : "\(chain) 连!"
        let color = Self.chainColor(chain)
        let fs = CGFloat(18 + min(chain, 7) * 2)
        let badge = SKNode()
        let label = SKLabelNode(fontNamed: "PingFangSC-Semibold")
        label.text = words
        label.fontSize = fs
        label.fontColor = .white
        label.verticalAlignmentMode = .center
        label.horizontalAlignmentMode = .center
        label.zPosition = 3
        let shade = SKLabelNode(fontNamed: "PingFangSC-Semibold")
        shade.text = words
        shade.fontSize = fs
        shade.fontColor = UIColor(white: 0, alpha: 0.25)
        shade.verticalAlignmentMode = .center
        shade.horizontalAlignmentMode = .center
        shade.position = CGPoint(x: 0, y: -2)
        shade.zPosition = 2
        let tw = label.frame.width + 26
        let th = fs * 1.35
        let rect = CGRect(x: -tw / 2, y: -th / 2, width: tw, height: th)
        let drop = SKShapeNode(rect: rect.offsetBy(dx: 0, dy: -3), cornerRadius: th * 0.45)
        drop.fillColor = UIColor(hex: 0x4A3B33, alpha: 0.25)
        drop.strokeColor = .clear
        drop.lineWidth = 0
        drop.zPosition = 0
        let pill = SKShapeNode(rect: rect, cornerRadius: th * 0.45)
        pill.fillColor = color
        pill.strokeColor = .white
        pill.lineWidth = 3
        pill.zPosition = 1
        badge.addChild(drop)
        badge.addChild(pill)
        badge.addChild(shade)
        badge.addChild(label)
        if chain >= 4 {
            // Twinkles on the badge corners.
            let tex = TextureFactory.shared.sparkle()
            for k in 0..<2 {
                let s = SKSpriteNode(texture: tex)
                s.size = CGSize(width: 14, height: 14)
                s.position = CGPoint(x: (k == 0 ? -1 : 1) * tw / 2, y: (k == 0 ? 1 : -1) * th / 2)
                s.zPosition = 4
                s.run(.repeatForever(.rotate(byAngle: .pi, duration: 0.6)))
                badge.addChild(s)
            }
        }
        // Kept inside the scene, including the pop overshoot.
        let half = tw * 0.5 * 1.3 + 4
        badge.position = CGPoint(x: min(max(p.x, half), max(half, size.width - half)),
                                 y: min(p.y + 40, size.height - th))
        badge.zPosition = 62
        badge.setScale(0.2)
        badge.zRotation = -0.14
        effects.addChild(badge)
        let up = SKAction.group([.scale(to: 1.3, duration: 0.11), .rotate(toAngle: 0.05, duration: 0.11)])
        up.timingMode = .easeOut
        let back = SKAction.group([.scale(to: 0.94, duration: 0.07), .rotate(toAngle: 0, duration: 0.07)])
        back.timingMode = .easeInEaseOut
        let settle = SKAction.scale(to: 1, duration: 0.06)
        let away = SKAction.group([.moveBy(x: 0, y: 30, duration: 0.45), .fadeOut(withDuration: 0.45)])
        away.timingMode = .easeIn
        badge.run(.sequence([up, back, settle, .wait(forDuration: 0.4), away, .removeFromParent()]))
    }

    /// Dark backing for light tier-coloured labels (yellow, mint, silver, gold) on the cream glass.
    static let labelShade = UIColor(hex: 0x4A3B33, alpha: 0.85)

    func floatText(_ text: String, at p: CGPoint, color: UIColor, size: CGFloat,
                   shade: UIColor = UIColor(white: 1, alpha: 0.95)) {
        // Score fly-ups ("+N") get their own punchy style.
        if text.hasPrefix("+"), let points = Int(text.dropFirst()) {
            scorePop(points, at: p)
            return
        }
        let label = SKLabelNode(fontNamed: "PingFangSC-Semibold")
        label.text = text
        label.fontSize = size
        label.fontColor = color
        label.position = p
        label.zPosition = 60
        let shadow = SKLabelNode(fontNamed: "PingFangSC-Semibold")
        shadow.text = text
        shadow.fontSize = size
        shadow.fontColor = shade
        shadow.position = CGPoint(x: 0, y: -2)
        shadow.zPosition = -1
        label.addChild(shadow)
        // Keep the whole label inside the scene, including its 1.15 pop (`size` is the font size here).
        let half: CGFloat = label.frame.width * 0.58
        label.position.x = min(max(p.x, half), max(half, self.size.width - half))
        label.setScale(0.4)
        effects.addChild(label)
        let pop = SKAction.scale(to: 1.15, duration: 0.12)
        pop.timingMode = .easeOut
        let rise = SKAction.moveBy(x: 0, y: 40, duration: 0.8)
        rise.timingMode = .easeOut
        label.run(.sequence([
            pop, .scale(to: 1, duration: 0.08),
            .group([rise, .sequence([.wait(forDuration: 0.45), .fadeOut(withDuration: 0.35)])]),
            .removeFromParent(),
        ]))
    }

    /// "+N" rising from the merge point: chunky digits in warm orange, bigger for bigger scores.
    private func scorePop(_ points: Int, at p: CGPoint) {
        let text = "+\(points)"
        let fs = CGFloat(16 + min(String(points).count, 5) * 2)
        let node = SKNode()
        let label = SKLabelNode(fontNamed: "AvenirNext-Heavy")
        label.text = text
        label.fontSize = fs
        label.fontColor = UIColor(hex: 0xFF8A3D)
        label.verticalAlignmentMode = .center
        label.horizontalAlignmentMode = .center
        label.zPosition = 2
        let back = SKLabelNode(fontNamed: "AvenirNext-Heavy")
        back.text = text
        back.fontSize = fs
        back.fontColor = UIColor(white: 1, alpha: 0.95)
        back.verticalAlignmentMode = .center
        back.horizontalAlignmentMode = .center
        back.position = CGPoint(x: 0, y: -2)
        back.zPosition = 1
        let shadow = SKLabelNode(fontNamed: "AvenirNext-Heavy")
        shadow.text = text
        shadow.fontSize = fs
        shadow.fontColor = UIColor(hex: 0x4A3B33, alpha: 0.3)
        shadow.verticalAlignmentMode = .center
        shadow.horizontalAlignmentMode = .center
        shadow.position = CGPoint(x: 1, y: -3.5)
        shadow.zPosition = 0
        node.addChild(shadow)
        node.addChild(back)
        node.addChild(label)
        let half = label.frame.width * 0.6 + 2
        node.position = CGPoint(x: min(max(p.x, half), max(half, size.width - half)), y: min(p.y, size.height - 50))
        node.zPosition = 61
        node.setScale(0.5)
        effects.addChild(node)
        let pop = SKAction.scale(to: 1.15, duration: 0.1)
        pop.timingMode = .easeOut
        let rise = SKAction.moveBy(x: 0, y: 34, duration: 0.7)
        rise.timingMode = .easeOut
        node.run(.sequence([
            pop, .scale(to: 1, duration: 0.06),
            .group([rise, .sequence([.wait(forDuration: 0.4), .fadeOut(withDuration: 0.3)])]),
            .removeFromParent(),
        ]))
    }

    /// Short shake of the whole jar (glass, pieces and effects together), decaying quickly.
    func shake(amount: CGFloat) {
        let a = min(amount, 7)
        stage.removeAction(forKey: "shake")
        var seq: [SKAction] = []
        let steps = 7
        for k in 0..<steps {
            let f = a * CGFloat(steps - k) / CGFloat(steps)
            let dx: CGFloat = k % 2 == 0 ? f : -f
            let dy: CGFloat = (k % 3 == 1 ? f : -f) * 0.45
            seq.append(.move(to: CGPoint(x: dx, y: dy), duration: 0.032))
        }
        seq.append(.move(to: .zero, duration: 0.04))
        stage.run(.sequence(seq), withKey: "shake")
    }

    /// Full-screen entrance of a main character. The figure itself is shown in 3D by the game
    /// view's overlay (centred over the jar); this layer is its stage: a dark shade with a
    /// colour wash, spinning rays behind the figure, speed lines, cinematic bars, a title ribbon
    /// low in the jar and a burst of twinkles and confetti. Lasts about 1.6 s.
    func heroCutIn(character: CharacterInfo, title: String, subtitle: String, color: UIColor) {
        _ = character
        let W = size.width, H = size.height
        let layer = SKNode()
        layer.zPosition = 100
        addChild(layer)
        shake(amount: 5)

        let shade = SKSpriteNode(color: UIColor(hex: 0x2B1D16, alpha: 0.45), size: size)
        shade.anchorPoint = .zero
        shade.zPosition = 0
        layer.addChild(shade)
        let wash = SKSpriteNode(texture: TextureFactory.shared.fade())
        wash.color = color
        wash.colorBlendFactor = 1
        wash.alpha = 0.35
        wash.anchorPoint = CGPoint(x: 0.5, y: 1)
        wash.size = CGSize(width: W, height: H * 0.7)
        wash.position = CGPoint(x: W / 2, y: H)
        wash.zPosition = 0.5
        layer.addChild(wash)

        let center = CGPoint(x: W / 2, y: H * 0.55)
        let rays = SKSpriteNode(texture: TextureFactory.shared.rays(color: color))
        rays.size = CGSize(width: H * 1.6, height: H * 1.6)
        rays.position = center
        rays.zPosition = 1
        rays.alpha = 0.9
        rays.setScale(0.5)
        let raysIn = SKAction.scale(to: 1, duration: 0.3)
        raysIn.timingMode = .easeOut
        rays.run(.group([raysIn, .repeatForever(.rotate(byAngle: .pi, duration: 3))]))
        layer.addChild(rays)

        // Speed lines sweeping across.
        let streakTex = TextureFactory.shared.streak()
        for k in 0..<10 {
            let s = SKSpriteNode(texture: streakTex)
            let len = CGFloat.random(in: 70...150)
            s.size = CGSize(width: CGFloat.random(in: 2...3.5), height: len)
            s.zRotation = .pi / 2   // bright end leading to the right
            s.color = .white
            s.colorBlendFactor = 1
            s.alpha = 0.6
            s.position = CGPoint(x: -len, y: CGFloat.random(in: (H * 0.3)...(H * 0.9)))
            s.zPosition = 1.5
            let sweep = SKAction.moveBy(x: W + 2 * len, y: 0, duration: Double.random(in: 0.35...0.5))
            s.run(.sequence([.wait(forDuration: Double(k) * 0.09), sweep, .removeFromParent()]))
            layer.addChild(s)
        }

        emitSparkles(in: layer, at: center, color: color, count: 26, spread: W * 0.6, z: 3)
        confetti(in: layer, at: center, colors: [color, .white, Self.gold], count: 16, spread: W * 0.45, z: 3)

        // Cinematic bars.
        let barH = H * 0.075
        let barColor = UIColor(hex: 0x2B1D16, alpha: 0.85)
        let topBar = SKSpriteNode(color: barColor, size: CGSize(width: W, height: barH))
        topBar.anchorPoint = .zero
        topBar.position = CGPoint(x: 0, y: H)
        topBar.zPosition = 6
        let bottomBar = SKSpriteNode(color: barColor, size: CGSize(width: W, height: barH))
        bottomBar.anchorPoint = .zero
        bottomBar.position = CGPoint(x: 0, y: -barH)
        bottomBar.zPosition = 6
        layer.addChild(topBar)
        layer.addChild(bottomBar)
        let barIn = SKAction.moveBy(x: 0, y: -barH, duration: 0.18)
        barIn.timingMode = .easeOut
        topBar.run(barIn)
        let barUp = SKAction.moveBy(x: 0, y: barH, duration: 0.18)
        barUp.timingMode = .easeOut
        bottomBar.run(barUp)

        // Title ribbon: a slanted band that slides in from the left.
        let bannerY = H * 0.2
        let ribbonH: CGFloat = 54
        let skew: CGFloat = 16
        let rw = W + 60
        let ribbonPath = CGMutablePath()
        ribbonPath.move(to: CGPoint(x: -rw / 2 + skew, y: ribbonH / 2))
        ribbonPath.addLine(to: CGPoint(x: rw / 2 + skew, y: ribbonH / 2))
        ribbonPath.addLine(to: CGPoint(x: rw / 2 - skew, y: -ribbonH / 2))
        ribbonPath.addLine(to: CGPoint(x: -rw / 2 - skew, y: -ribbonH / 2))
        ribbonPath.closeSubpath()
        let banner = SKNode()
        banner.position = CGPoint(x: W / 2 - W - 60, y: bannerY)
        banner.zPosition = 7
        layer.addChild(banner)
        let ribbonShadow = SKShapeNode(path: ribbonPath)
        ribbonShadow.fillColor = UIColor(white: 0, alpha: 0.25)
        ribbonShadow.strokeColor = .clear
        ribbonShadow.lineWidth = 0
        ribbonShadow.position = CGPoint(x: 0, y: -5)
        ribbonShadow.zPosition = 0
        banner.addChild(ribbonShadow)
        let ribbon = SKShapeNode(path: ribbonPath)
        ribbon.fillColor = Self.mix(color, UIColor(hex: 0x4A3B33), 0.18)
        ribbon.strokeColor = .white
        ribbon.lineWidth = 3
        ribbon.lineJoin = .round
        ribbon.zPosition = 1
        banner.addChild(ribbon)
        let glossPath = CGMutablePath()
        let gy = ribbonH / 2 - 6
        glossPath.move(to: CGPoint(x: -rw / 2 + skew + 4, y: gy))
        glossPath.addLine(to: CGPoint(x: rw / 2 + skew - 4, y: gy))
        glossPath.addLine(to: CGPoint(x: rw / 2 + skew - 7, y: gy - 7))
        glossPath.addLine(to: CGPoint(x: -rw / 2 + skew + 1, y: gy - 7))
        glossPath.closeSubpath()
        let gloss = SKShapeNode(path: glossPath)
        gloss.fillColor = UIColor(white: 1, alpha: 0.22)
        gloss.strokeColor = .clear
        gloss.lineWidth = 0
        gloss.zPosition = 2
        banner.addChild(gloss)
        let slide = SKAction.move(to: CGPoint(x: W / 2, y: bannerY), duration: 0.2)
        slide.timingMode = .easeOut
        banner.run(slide)

        let titleNode = SKNode()
        let titleLabel = SKLabelNode(fontNamed: "PingFangSC-Semibold")
        titleLabel.text = title
        titleLabel.fontSize = 34
        titleLabel.fontColor = .white
        titleLabel.verticalAlignmentMode = .center
        titleLabel.horizontalAlignmentMode = .center
        titleLabel.zPosition = 2
        let titleShade = SKLabelNode(fontNamed: "PingFangSC-Semibold")
        titleShade.text = title
        titleShade.fontSize = 34
        titleShade.fontColor = UIColor(white: 0, alpha: 0.3)
        titleShade.verticalAlignmentMode = .center
        titleShade.horizontalAlignmentMode = .center
        titleShade.position = CGPoint(x: 0, y: -2.5)
        titleShade.zPosition = 1
        titleNode.addChild(titleShade)
        titleNode.addChild(titleLabel)
        let fit = min(1, (W - 40) / max(titleLabel.frame.width, 1))
        titleNode.setScale(fit * 0.4)
        titleNode.zPosition = 3
        banner.addChild(titleNode)
        let titlePop = SKAction.scale(to: fit * 1.14, duration: 0.14)
        titlePop.timingMode = .easeOut
        let titleSettle = SKAction.scale(to: fit, duration: 0.09)
        titleSettle.timingMode = .easeInEaseOut
        titleNode.run(.sequence([.wait(forDuration: 0.12), titlePop, titleSettle]))

        // Skill line in a white pill under the ribbon.
        let sub = SKLabelNode(fontNamed: "PingFangSC-Semibold")
        sub.text = subtitle
        sub.fontSize = 16
        sub.fontColor = UIColor(hex: 0x4A3B33)
        sub.verticalAlignmentMode = .center
        sub.horizontalAlignmentMode = .center
        sub.zPosition = 1
        let subWidth = sub.frame.width
        let subFit = min(1, (W - 56) / max(subWidth, 1))
        sub.setScale(subFit)
        let pw = subWidth * subFit + 28
        let pill = SKShapeNode(rect: CGRect(x: -pw / 2, y: -14, width: pw, height: 28), cornerRadius: 14)
        pill.fillColor = UIColor(white: 1, alpha: 0.95)
        pill.strokeColor = color
        pill.lineWidth = 2
        pill.zPosition = 0
        let subNode = SKNode()
        subNode.addChild(pill)
        subNode.addChild(sub)
        subNode.position = CGPoint(x: W / 2, y: bannerY - ribbonH / 2 - 30)
        subNode.zPosition = 8
        subNode.alpha = 0
        layer.addChild(subNode)
        let subIn = SKAction.group([.fadeIn(withDuration: 0.15), .moveBy(x: 0, y: 6, duration: 0.15)])
        subIn.timingMode = .easeOut
        subNode.run(.sequence([.wait(forDuration: 0.22), subIn]))

        // Holds until the SwiftUI layer over it (HeroShowcase.duration) starts its 0.3 s fade, so
        // both leave together and the 3D figure never outlives the shade over the jar.
        layer.alpha = 0
        layer.run(.sequence([.fadeIn(withDuration: 0.12), .wait(forDuration: HeroShowcase.duration - 0.05),
                             .fadeOut(withDuration: 0.25), .removeFromParent()]))
    }
}
