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

final class JarScene: SKScene {
    weak var driver: JarSceneDriver?

    let config: JarConfig
    /// Character set per owner seat.
    var ownerSets: [String]
    let versus: Bool
    let margin: CGFloat = 10
    let topSpace: CGFloat = 84

    private let jar = SKNode()
    private var nodes: [Int: BodyNode] = [:]
    private var bornFromMerge: Set<Int> = []
    private let held = SKNode()
    private let heldSprite = SKSpriteNode()
    private let heldOutline = SKSpriteNode()
    private let ghost = SKSpriteNode()
    private let guide = SKShapeNode()
    private let dangerLine = SKShapeNode()
    private let dangerGlow = SKShapeNode()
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

    init(config: JarConfig, ownerSets: [String], versus: Bool) {
        self.config = config
        self.ownerSets = ownerSets
        self.versus = versus
        super.init(size: CGSize(width: config.width + 2 * margin, height: config.height + margin + topSpace))
        scaleMode = .aspectFit
        backgroundColor = .clear
        anchorPoint = .zero
        buildScene()
        prewarmSilhouettes()
    }

    required init?(coder: NSCoder) { fatalError() }

    // MARK: Coordinates

    func scenePoint(_ p: Vec2) -> CGPoint { CGPoint(x: margin + p.x, y: margin + p.y) }
    func jarX(_ sceneX: CGFloat) -> Double { Double(sceneX - margin) }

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

    private func buildScene() {
        let w = CGFloat(config.width), h = CGFloat(config.height)
        // Jar glass
        let back = SKShapeNode(rect: CGRect(x: margin - 4, y: margin - 4, width: w + 8, height: h + 30), cornerRadius: 26)
        back.fillColor = UIColor(white: 1, alpha: 0.42)
        back.strokeColor = UIColor(hex: 0x8A6A58, alpha: 0.55)
        back.lineWidth = 3
        back.zPosition = -20
        addChild(back)
        let floor = SKShapeNode(rect: CGRect(x: margin, y: margin - 4, width: w, height: 4), cornerRadius: 2)
        floor.fillColor = UIColor(hex: 0xE9C9A8)
        floor.strokeColor = .clear
        floor.zPosition = -19
        addChild(floor)

        let lineY = margin + CGFloat(config.dangerLineY)
        let path = CGMutablePath()
        path.move(to: CGPoint(x: margin, y: lineY))
        path.addLine(to: CGPoint(x: margin + w, y: lineY))
        dangerLine.path = path.copy(dashingWithPhase: 0, lengths: [10, 8])
        dangerLine.strokeColor = UIColor(hex: 0xFF6F61, alpha: 0.55)
        dangerLine.lineWidth = 2.5
        dangerLine.zPosition = -5
        addChild(dangerLine)
        dangerGlow.path = CGPath(rect: CGRect(x: margin, y: lineY, width: w, height: h + margin - lineY + 26), transform: nil)
        dangerGlow.fillColor = UIColor(hex: 0xFF6F61, alpha: 0.0)
        dangerGlow.strokeColor = .clear
        dangerGlow.zPosition = -18
        addChild(dangerGlow)

        addChild(jar)

        guide.strokeColor = UIColor(hex: 0x8A6A58, alpha: 0.35)
        guide.lineWidth = 2
        guide.zPosition = -3
        addChild(guide)
        ghost.alpha = 0.35
        ghost.zPosition = -4
        addChild(ghost)

        heldSprite.zPosition = 1
        heldOutline.zPosition = -1
        heldOutline.colorBlendFactor = 1
        heldSprite.addChild(heldOutline)
        held.addChild(heldSprite)
        held.zPosition = 30
        addChild(held)
        held.isHidden = true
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
                    let grow = SKAction.scale(to: 1.0, duration: 0.14)
                    grow.timingMode = .easeOut
                    node.run(grow)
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
            // In danger (poking above the line for a while): a soft red pulse.
            if node.inDanger && node.tier > 0 {
                node.sprite.color = .systemRed
                node.sprite.colorBlendFactor = 0.18 + 0.17 * CGFloat(sin(time * 8) * 0.5 + 0.5)
            } else if node.sprite.colorBlendFactor != 0 {
                node.sprite.colorBlendFactor = 0
            }
        }
    }

    private func updateDangerVisuals() {
        let l = CGFloat(dangerLevel)
        dangerGlow.fillColor = UIColor(hex: 0xFF6F61, alpha: 0.18 * l * CGFloat(0.6 + 0.4 * sin(time * 10)))
        dangerLine.strokeColor = UIColor(hex: 0xFF6F61, alpha: 0.45 + 0.55 * l)
        dangerLine.lineWidth = 2.5 + 2 * l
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
            sparkles(at: p, color: Theme.tierColor(m.tier), count: 6 + min(m.chain, 6) * 2,
                     spread: CGFloat(config.radius(m.tier)) * 1.5)
            if m.chain >= 2 { chainLabel(m.chain, at: p) }
            if m.captured { floatText("抢到了!", at: CGPoint(x: p.x, y: p.y + 24), color: seatUIColor(m.owner), size: 20) }
            if m.chain >= 3 { shake(amount: min(CGFloat(m.chain), 6)) }
        case .graduated(let pos, let owner, _, _, _, _):
            let p = scenePoint(pos)
            sparkles(at: p, color: .systemYellow, count: 40, spread: 160)
            floatText("毕业啦!", at: p, color: versus ? seatUIColor(owner) : UIColor(hex: 0xF5B700), size: 34,
                      shade: Self.labelShade)
            shake(amount: 8)
        case .bubblePopped(_, let target, let newTier, let prev, let owner, _):
            if let n = nodes[target] {
                sparkles(at: n.position, color: .white, count: 16, spread: n.radius * 2)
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
            if s.skill == .bigJump { shake(amount: 10) }
        case .impact(let id, let strength):
            if let n = nodes[id] { n.squash = max(n.squash, CGFloat(0.18 * strength + 0.04)) }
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
        let tex = TextureFactory.shared.sparkle()
        for k in 0..<count {
            let s = SKSpriteNode(texture: tex)
            let sz = CGFloat.random(in: 7...15)
            s.size = CGSize(width: sz, height: sz)
            s.color = k % 3 == 0 ? .white : color
            s.colorBlendFactor = 1
            s.position = p
            s.zPosition = 40
            let a = CGFloat(k) / CGFloat(count) * 2 * .pi + CGFloat.random(in: -0.3...0.3)
            let dist = spread * CGFloat.random(in: 0.5...1.0)
            s.run(.sequence([
                .group([.moveBy(x: cos(a) * dist, y: sin(a) * dist, duration: 0.45),
                        .rotate(byAngle: .pi, duration: 0.45),
                        .sequence([.wait(forDuration: 0.2), .fadeOut(withDuration: 0.25)]),
                        .scale(to: 0.3, duration: 0.45)]),
                .removeFromParent(),
            ]))
            addChild(s)
        }
    }

    /// Skill burst: rays of sparkles flying outwards (no ring is drawn over the characters).
    private func skillBurst(at p: CGPoint, color: UIColor) {
        let tex = TextureFactory.shared.sparkle()
        for k in 0..<14 {
            let a = CGFloat(k) / 14 * 2 * .pi
            let s = SKSpriteNode(texture: tex)
            s.size = CGSize(width: 16, height: 16)
            s.color = color
            s.colorBlendFactor = 1
            s.position = p
            s.zPosition = 39
            addChild(s)
            let dist: CGFloat = 120
            s.run(.sequence([.group([.moveBy(x: cos(a) * dist, y: sin(a) * dist, duration: 0.45),
                                     .rotate(byAngle: 3, duration: 0.45),
                                     .sequence([.wait(forDuration: 0.2), .fadeOut(withDuration: 0.25)])]),
                             .removeFromParent()]))
        }
    }

    func chainLabel(_ chain: Int, at p: CGPoint) {
        let words = chain >= 6 ? "\(chain) 连!! 超神!" : chain >= 4 ? "\(chain) 连! 太强了" : "\(chain) 连!"
        floatText(words, at: CGPoint(x: min(max(p.x, 70), size.width - 70), y: p.y + 36),
                  color: Theme.tierColor(min(chain + 2, 12)), size: CGFloat(18 + min(chain, 7) * 3), shade: Self.labelShade)
    }

    /// Dark backing for light tier-coloured labels (yellow, mint, silver, gold) on the cream glass.
    static let labelShade = UIColor(hex: 0x4A3B33, alpha: 0.85)

    func floatText(_ text: String, at p: CGPoint, color: UIColor, size: CGFloat,
                   shade: UIColor = UIColor(white: 1, alpha: 0.95)) {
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
        addChild(label)
        label.run(.sequence([
            .scale(to: 1.15, duration: 0.12), .scale(to: 1, duration: 0.08),
            .group([.moveBy(x: 0, y: 40, duration: 0.8), .sequence([.wait(forDuration: 0.45), .fadeOut(withDuration: 0.35)])]),
            .removeFromParent(),
        ]))
    }

    func shake(amount: CGFloat) {
        jar.removeAction(forKey: "shake")
        var seq: [SKAction] = []
        for k in 0..<6 {
            let a = amount * CGFloat(6 - k) / 6
            seq.append(.moveTo(x: (k % 2 == 0 ? a : -a), duration: 0.03))
        }
        seq.append(.moveTo(x: 0, duration: 0.03))
        jar.run(.sequence(seq), withKey: "shake")
    }

    /// Full-screen entrance of a main character.
    func heroCutIn(character: CharacterInfo, title: String, subtitle: String, color: UIColor) {
        let layer = SKNode()
        layer.zPosition = 100
        addChild(layer)
        let shade = SKSpriteNode(color: UIColor(white: 0, alpha: 0.35), size: size)
        shade.anchorPoint = .zero
        shade.zPosition = 0
        layer.addChild(shade)
        let rays = SKSpriteNode(texture: TextureFactory.shared.rays(color: color))
        rays.size = CGSize(width: size.height * 1.6, height: size.height * 1.6)
        rays.position = CGPoint(x: size.width / 2, y: size.height * 0.55)
        rays.run(.repeatForever(.rotate(byAngle: .pi, duration: 3)))
        rays.zPosition = 1
        layer.addChild(rays)
        let hero = SKSpriteNode(texture: Catalog.shared.texture(character))
        hero.size = CGSize(width: size.width * 0.78, height: size.width * 0.78)
        hero.position = CGPoint(x: size.width / 2, y: size.height * 0.56)
        hero.setScale(0.1)
        hero.zPosition = 2
        layer.addChild(hero)
        hero.run(.sequence([.scale(to: 1.12, duration: 0.18), .scale(to: 1, duration: 0.1),
                            .repeatForever(.sequence([.moveBy(x: 0, y: 6, duration: 0.25), .moveBy(x: 0, y: -6, duration: 0.25)]))]))
        let label = SKLabelNode(fontNamed: "PingFangSC-Semibold")
        label.text = title
        label.fontSize = 40
        label.fontColor = .white
        label.position = CGPoint(x: size.width / 2, y: size.height * 0.2)
        label.zPosition = 3
        layer.addChild(label)
        let sub = SKLabelNode(fontNamed: "PingFangSC-Semibold")
        sub.text = subtitle
        sub.fontSize = 18
        sub.fontColor = .white
        sub.position = CGPoint(x: size.width / 2, y: size.height * 0.2 - 30)
        sub.zPosition = 3
        layer.addChild(sub)
        layer.alpha = 0
        layer.run(.sequence([.fadeIn(withDuration: 0.12), .wait(forDuration: 1.25), .fadeOut(withDuration: 0.25), .removeFromParent()]))
        sparkles(at: hero.position, color: color, count: 30, spread: size.width * 0.6)
    }
}
