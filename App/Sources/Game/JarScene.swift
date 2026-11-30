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
/// Its motion (lean, landing squash, growth after a merge, flips, glow and tints) is driven
/// frame by frame by the scene, with springs that never scale the picture above 100%.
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
    /// Lean into horizontal motion: a spring towards `targetLean`, so a piece that stops rolling
    /// sways back upright with a little follow-through.
    var lean: CGFloat = 0
    var leanVel: CGFloat = 0
    var targetLean: CGFloat = 0
    /// Landing squash spring. Above 0 the picture gets shorter with its feet planted; on the
    /// rebound (below 0) it gets a touch narrower instead. Either way it stays within 100%.
    var squash: CGFloat = 0
    var squashVel: CGFloat = 0
    /// Slight narrowing while falling fast (shown, and wanted).
    var stretch: CGFloat = 0
    var targetStretch: CGFloat = 0
    /// Physics circle as a fraction of its full size (a merge's newborn starts at 0.6).
    var physGrow: CGFloat = 1
    /// Size shown: eases out towards full size, never ahead of the physics circle.
    var grow: CGFloat = 1
    /// Scene time of a newborn's small settle bounce (-1: none pending).
    var settleAt: Double = -1
    /// Owner-change flip progress (1: not flipping).
    var flipT: CGFloat = 1
    /// New owner colour waiting for the flip to turn the picture edge-on (versus), so the change
    /// is hidden by the turn instead of showing before it.
    var pendingOutline: UIColor?
    /// Eased levels of the same-tier glow, the guard badge and the danger tint.
    var glowLevel: CGFloat = 0
    var shieldLevel: CGFloat = 0
    var dangerMix: CGFloat = 0
    /// Tint colour currently on the picture: 0 none yet, 1 white (flash), 2 red (danger).
    var tintKind = 0
    /// Full body-circle radius (the picture is laid out for it once; growth scales the node).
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
    /// Tier and size the number label was last laid out for (it is only rebuilt when they change;
    /// an integer, so checking it every frame allocates nothing).
    private var numberKey = -1

    func setTierNumber(visible: Bool) {
        guard visible, tier > 0 else {
            numberLabel?.removeFromParent()
            numberLabel = nil
            numberKey = -1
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
        let key = tier * 100_000 + Int((radius * 4).rounded())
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
                let seatColor: UIColor = Theme.seatColor(colorIndex)
                if ownerChanged {
                    // Applied mid-flip (JarScene.flip / animateNodes), when the picture is edge-on.
                    pendingOutline = seatColor
                } else {
                    outline.color = seatColor
                    pendingOutline = nil
                }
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
    /// Pieces merged away this tick (id → merge point): they pull in there as they fade.
    private var absorbTargets: [Int: CGPoint] = [:]
    /// Ids seen by the current sync (kept, so syncing does not allocate every frame).
    private var seenIds = Set<Int>()
    private let held = SKNode()
    /// Carries the held piece's entrance (fade, grow, slide), apart from its idle bob and sway.
    private let heldPivot = SKNode()
    private let heldSprite = SKSpriteNode()
    private let heldOutline = SKSpriteNode()
    private let ghost = SKSpriteNode()
    /// Aim guide: a pool of rounded dashes laid out every frame, marching gently towards the
    /// landing spot and fading at both ends.
    private let guide = SKNode()
    private var guideDashes: [SKSpriteNode] = []
    private var guidePhase: CGFloat = 0
    private let glassStroke = SKShapeNode()
    /// Red copy of the glass outline, faded in with the danger level (no colour churn per frame).
    private let glassStrokeHot = SKShapeNode()
    private let dangerLine = SKShapeNode()
    /// Brighter, thicker copy of the danger line, faded in with the danger level.
    private let dangerLineHot = SKShapeNode()
    /// Soft red glow under the danger line.
    private let dangerBand = SKSpriteNode()
    /// Red wash from the top edge of the jar while in danger.
    private let vignette = SKSpriteNode()
    /// Smoothed danger level actually shown, and the phase of its pulse.
    private var shownDanger: CGFloat = 0
    private var dangerPhase: Double = 0
    private var lastTime: TimeInterval = 0
    private var time: Double = 0
    /// The current frame's step (glides that run inside the controller's tick use it).
    private var frameDt: Double = 1.0 / 60
    private var touchDown = false
    /// Reduce Motion, re-read about once a second.
    private var reduceMotion = false
    private var motionCheck: Double = 0
    /// Jar shake: a damped wobble driven per frame (amplitude decays; phase stays continuous).
    private var shakeAmp: CGFloat = 0
    private var shakeClock: Double = 0

    /// What the held piece looks like right now.
    private(set) var heldTier: Int?
    private var heldOwner = 0
    private(set) var heldX: Double = 180
    /// Opacity the held piece eases to (dimmed while a drop is not allowed yet).
    private var heldReady: CGFloat = 1
    /// Follow-through sway of the held piece while it is dragged.
    private var heldSway: CGFloat = 0
    private var heldSwayVel: CGFloat = 0
    private var aimVel: CGFloat = 0
    private var lastHeldSceneX: CGFloat = -1
    private var aimRadius: CGFloat = 0
    /// Landing preview: wanted or not, where, and how visible it is right now.
    private var ghostWanted = false
    private var ghostTarget = CGPoint.zero
    private var ghostShown: CGFloat = 0
    private var ghostY: CGFloat = 0
    /// The preview stays away until the next piece has made its entrance.
    private var aimHoldUntil: Double = 0
    /// A piece just dropped from the held spot: the next one waits (hidden) until it has fallen
    /// `dropClearNeed` points, so the two never overlap, even in the slow motion after a chain.
    private var dropClearId: Int?
    private var dropClearNeed: Double = 0
    private var dropClearSince: Double = 0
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
    func seatUIColor(_ owner: Int) -> UIColor { Self.seatTints[colorIndex(owner)] }

    /// The combo badge and score pop on screen, so fast chains stack instead of piling up.
    private weak var lastBadge: SKNode?
    private weak var lastScorePop: SKNode?
    private var lastScorePopTime: Double = -10

    /// Most transient effect nodes alive at once; low-priority effects (trails, dust) are
    /// skipped and bursts trimmed beyond it.
    private static let particleBudget = 260
    private static let glassEdge = UIColor(hex: 0x8A6A58, alpha: 0.6)
    private static let glassEdgeDanger = UIColor(hex: 0xFF5A4E, alpha: 0.85)
    private static let bandRest: CGFloat = 0.22
    private static let gold = UIColor(hex: 0xFFD23F)
    private static let seatTints: [UIColor] = [Theme.seatColor(0), Theme.seatColor(1)]
    private static let dangerTint = UIColor(hex: 0xFF3B30)
    private static let guideColor = UIColor(hex: 0x8A6A58)
    /// Bursts sit right behind every character (above the confetti, under the same-tier glow),
    /// so they only show in the gaps and never over a neighbour.
    private static let behindPieces: CGFloat = -1.5
    private static let dashCount = 50
    private static let dashStep: CGFloat = 12

    init(config: JarConfig, ownerSets: [String], versus: Bool) {
        self.config = config
        self.ownerSets = ownerSets
        self.versus = versus
        super.init(size: CGSize(width: config.width + 2 * margin, height: config.height + margin + topSpace))
        scaleMode = .aspectFit
        backgroundColor = .clear
        anchorPoint = .zero
        reduceMotion = UIAccessibility.isReduceMotionEnabled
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
        let outlinePath = TextureFactory.jarPath(body, minYRadius: TextureFactory.jarBottomRadius,
                                                 maxYRadius: TextureFactory.jarTopRadius)
        glassStroke.path = outlinePath
        glassStroke.fillColor = .clear
        glassStroke.strokeColor = Self.glassEdge
        glassStroke.lineWidth = 3
        glassStroke.zPosition = -13
        stage.addChild(glassStroke)
        glassStrokeHot.path = outlinePath
        glassStrokeHot.fillColor = .clear
        glassStrokeHot.strokeColor = Self.glassEdgeDanger
        glassStrokeHot.lineWidth = 3
        glassStrokeHot.alpha = 0
        glassStrokeHot.zPosition = -12.5
        stage.addChild(glassStrokeHot)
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

        // Danger line: a soft glow band under rounded dashes; a hot copy fades in over them.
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
        let dashed = path.copy(dashingWithPhase: 0, lengths: [11, 8])
        dangerLine.path = dashed
        dangerLine.strokeColor = UIColor(hex: 0xFF6F61, alpha: 0.55)
        dangerLine.lineWidth = 2.5
        dangerLine.lineCap = .round
        dangerLine.zPosition = -5
        stage.addChild(dangerLine)
        dangerLineHot.path = dashed
        dangerLineHot.strokeColor = UIColor(hex: 0xFF5A4E)
        dangerLineHot.lineWidth = 3.5
        dangerLineHot.lineCap = .round
        dangerLineHot.alpha = 0
        dangerLineHot.zPosition = -4.9
        stage.addChild(dangerLineHot)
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

        guide.zPosition = -3
        guide.isHidden = true
        let dashTex = TextureFactory.shared.dash()
        for _ in 0..<Self.dashCount {
            let d = SKSpriteNode(texture: dashTex)
            d.size = CGSize(width: 2.6, height: 7)
            d.color = Self.guideColor
            d.colorBlendFactor = 1
            d.isHidden = true
            guide.addChild(d)
            guideDashes.append(d)
        }
        stage.addChild(guide)
        ghost.alpha = 0
        ghost.isHidden = true
        ghost.zPosition = -4
        stage.addChild(ghost)

        heldSprite.zPosition = 1
        heldOutline.zPosition = -1
        heldOutline.colorBlendFactor = 1
        heldSprite.addChild(heldOutline)
        // A small float upwards only (never down into the pile below).
        let bob = SKAction.moveBy(x: 0, y: 2, duration: 0.9)
        bob.timingMode = .easeInEaseOut
        heldSprite.run(.repeatForever(.sequence([bob, bob.reversed()])))
        heldPivot.addChild(heldSprite)
        held.addChild(heldPivot)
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
                    // Out of step with each other, so the glass never blinks in unison.
                    let dim = SKAction.fadeAlpha(to: a * 0.35, duration: 1.8 + Double(rng.next()))
                    let back = SKAction.fadeAlpha(to: a, duration: 1.8 + Double(rng.next()))
                    dim.timingMode = .easeInEaseOut
                    back.timingMode = .easeInEaseOut
                    m.run(.sequence([.wait(forDuration: Double(rng.next()) * 2), .repeatForever(.sequence([dim, back]))]))
                }
            }
        }
    }

    // MARK: Frame loop

    override func update(_ currentTime: TimeInterval) {
        let dt = lastTime == 0 ? 1.0 / 60 : max(0, min(currentTime - lastTime, 0.1))
        lastTime = currentTime
        frameDt = dt
        time += dt
        motionCheck -= dt
        if motionCheck <= 0 {
            motionCheck = 1
            reduceMotion = UIAccessibility.isReduceMotionEnabled
        }
        driver?.jarTick(dt)
        animateNodes(dt)
        updateAimVisuals(dt)
        updateDangerVisuals(dt)
        updateShake(dt)
    }

    // MARK: Bodies

    /// Mirrors the simulation state onto sprites.
    func sync(_ bodies: [Body]) {
        let calm = reduceMotion
        seenIds.removeAll(keepingCapacity: true)
        var dropped: Body?
        var clearFallen: Double = -1
        for b in bodies {
            seenIds.insert(b.id)
            if b.id == dropClearId { clearFallen = config.spawnY - b.pos.y }
            let full = CGFloat(b.targetRadius)
            let physGrow: CGFloat = b.targetRadius > 0 ? min(1, CGFloat(b.radius / b.targetRadius)) : 1
            let node: BodyNode
            if let n = nodes[b.id] {
                node = n
            } else {
                node = BodyNode(body: b)
                nodes[b.id] = node
                node.position = scenePoint(b.pos)
                node.grow = physGrow
                node.setScale(physGrow)
                jar.addChild(node)
                if bornFromMerge.remove(b.id) != nil {
                    // Born from a merge: grows from 60% into its circle (never larger), with a
                    // white flash, a few glints on itself and a small settle once it is full size.
                    node.flash = 0.9
                    node.settleAt = time + 0.14
                    glints(on: node, radius: full)
                } else if b.age < 0.15 && abs(b.pos.y - config.spawnY) < 40 {
                    // Just dropped from the held spot.
                    dropped = b
                }
            }
            node.physGrow = physGrow
            let set = b.tier == 0 ? "" : ownerSets[min(b.owner, ownerSets.count - 1)]
            let danger = b.top > config.dangerLineY && b.age > 1.2
            // Laid out once for the full circle; growth scales the node.
            let flipped = node.configure(tier: b.tier, owner: b.owner, colorIndex: colorIndex(b.owner), set: set,
                                         radius: full, versus: versus, danger: danger)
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
            // Falling fast: faint speed lines in the space it just left, and a slight narrowing.
            if !calm && b.vel.y < -480 && b.age > 0.06 { trail(node, speed: CGFloat(-b.vel.y)) }
            node.targetStretch = calm ? 0 : max(0, min(0.06, (CGFloat(-b.vel.y) - 360) * 0.00007))
            // Lean into horizontal motion (the sprite stays upright otherwise).
            node.targetLean = calm ? 0 : max(-0.3, min(0.3, CGFloat(-b.vel.x) * 0.001))
            node.zPosition = CGFloat(b.tier)
            node.shielded = b.shieldUntilPly >= 0 && versus
        }
        for (id, node) in nodes where !seenIds.contains(id) {
            nodes.removeValue(forKey: id)
            retire(node, into: absorbTargets[id])
        }
        absorbTargets.removeAll(keepingCapacity: true)
        bornFromMerge.removeAll(keepingCapacity: true)
        if let b = dropped, let tier = heldTier, !held.isHidden {
            // The next piece stays hidden until this one has fallen clear of it.
            heldPivot.removeAction(forKey: "intro")
            heldPivot.alpha = 0
            aimHoldUntil = .greatestFiniteMagnitude
            dropClearId = b.id
            dropClearNeed = max(0, 0.9 * (b.radius + config.radius(tier)) - 16)
            dropClearSince = time
        } else if dropClearId != nil {
            // Fallen far enough (or gone, or waited long enough): the next piece comes in.
            if held.isHidden {
                dropClearId = nil
            } else if clearFallen < 0 || clearFallen >= dropClearNeed || time - dropClearSince > 0.5 {
                dropClearId = nil
                introHeld(delay: 0)
            }
        }
    }

    /// Takes a piece off the board: merged pieces pull halfway into the merge point while
    /// shrinking at least as fast as they close in (so the pair never cross each other), others
    /// shrink where they are. Both fade out.
    private func retire(_ node: BodyNode, into target: CGPoint?) {
        node.removeAllActions()
        if reduceMotion {
            node.run(.sequence([.fadeOut(withDuration: 0.12), .removeFromParent()]))
            return
        }
        let scale = node.xScale
        if let t = target {
            let dur = 0.12 + Double(node.radius) * 0.0008
            let pull = Self.eased(.moveBy(x: (t.x - node.position.x) * 0.5, y: (t.y - node.position.y) * 0.5, duration: dur),
                                  .easeIn)
            let shrink = Self.eased(.scale(to: scale * 0.45, duration: dur), .easeIn)
            let fade = SKAction.sequence([.wait(forDuration: dur * 0.3), Self.eased(.fadeOut(withDuration: dur * 0.7), .easeIn)])
            node.run(.sequence([.group([pull, shrink, fade]), .removeFromParent()]))
        } else {
            let shrink = Self.eased(.scale(to: scale * 0.3, duration: 0.16), .easeIn)
            node.run(.sequence([.group([shrink, Self.eased(.fadeOut(withDuration: 0.16), .easeIn)]), .removeFromParent()]))
        }
    }

    /// Removes every node (used when a match is rebuilt from a snapshot).
    func reset() {
        jar.removeAllChildren()
        nodes.removeAll()
        effects.removeAllChildren()
        absorbTargets.removeAll()
        bornFromMerge.removeAll()
        lastBadge = nil
        lastScorePop = nil
        if dropClearId != nil {
            // A new board: whatever was waiting for the last drop comes in now.
            dropClearId = nil
            introHeld(delay: 0)
        }
    }

    func shields(activeFor ply: Int, bodies: [Body]) {
        for b in bodies { nodes[b.id]?.shielded = versus && b.shieldUntilPly >= ply }
    }

    /// A sweat drop on a character in danger: it beads up, runs down a little and fades, then
    /// beads up again (never jumping back into view). Kept inside the body circle.
    private func addSweat(_ node: BodyNode) {
        let s = SKSpriteNode(texture: TextureFactory.shared.drop())
        let r = node.radius
        let side: CGFloat = max(8, r * 0.32)
        s.size = CGSize(width: side, height: side)
        let start = CGPoint(x: r * 0.55, y: r * 0.5)
        s.position = start
        s.zPosition = 5
        s.alpha = 0
        node.addChild(s)
        node.sweat = s
        if reduceMotion {
            s.run(.fadeIn(withDuration: 0.2))
            return
        }
        s.setScale(0.5)
        let appear = SKAction.group([Self.eased(.fadeIn(withDuration: 0.18), .easeOut),
                                     Self.eased(.scale(to: 1, duration: 0.22), .easeOut)])
        let drip = SKAction.group([Self.eased(.moveBy(x: 0, y: -r * 0.18, duration: 0.7), .easeIn),
                                   .sequence([.wait(forDuration: 0.4), Self.eased(.fadeOut(withDuration: 0.3), .easeIn)])])
        let rewind = SKAction.sequence([.move(to: start, duration: 0), .scale(to: 0.5, duration: 0), .wait(forDuration: 0.3)])
        s.run(.repeatForever(.sequence([appear, drip, rewind])))
    }

    private func removeSweat(_ node: BodyNode) {
        guard let s = node.sweat else { return }
        node.sweat = nil
        s.removeAllActions()
        s.run(.sequence([.fadeOut(withDuration: 0.2), .removeFromParent()]))
    }

    private func animateNodes(_ dt: Double) {
        let d = CGFloat(dt)
        let calm = reduceMotion
        // Fixed small steps keep the springs stable at any frame rate.
        let steps = max(1, min(8, Int((dt * 120).rounded(.up))))
        let h = d / CGFloat(steps)
        let glowPulse: CGFloat = calm ? 0.85 : CGFloat(0.72 + 0.28 * sin(time * 3.6))
        let redPulse: CGFloat = calm ? 0.5 : CGFloat(0.5 + 0.5 * sin(time * 5))
        let easeGlow = CGFloat(1 - exp(-dt * 10))
        let easeShield = CGFloat(1 - exp(-dt * 9))
        let easeStretch = CGFloat(1 - exp(-dt * 18))
        let easeGrow = CGFloat(1 - exp(-dt * 14))
        let easeRedIn = CGFloat(1 - exp(-dt * 5))
        let easeRedOut = CGFloat(1 - exp(-dt * 3.5))
        for (_, node) in nodes {
            // Springs: lean (slightly underdamped, so a piece that stops rolling sways upright
            // with a little follow-through) and landing squash (quick, one soft rebound).
            for _ in 0..<steps {
                node.leanVel += (170 * (node.targetLean - node.lean) - 16 * node.leanVel) * h
                node.lean += node.leanVel * h
                node.squashVel += (-784 * node.squash - 22 * node.squashVel) * h
                node.squash += node.squashVel * h
            }
            if node.squash > 0.26 {
                node.squash = 0.26
                node.squashVel = min(node.squashVel, 0)
            }
            if node.settleAt >= 0 && time >= node.settleAt {
                node.settleAt = -1
                node.squashVel = max(node.squashVel, 2)
            }
            node.stretch += (node.targetStretch - node.stretch) * easeStretch
            // Newborns ease into their circle (soft ease-out), never ahead of the physics circle,
            // so a growing piece never covers a neighbour.
            if node.grow < 1 || node.physGrow < 1 {
                let eased = node.grow + (1 - node.grow) * easeGrow
                node.grow = min(node.physGrow, eased)
                if node.grow > 0.996 && node.physGrow >= 1 { node.grow = 1 }
                node.setScale(node.grow)
            }
            // Picture: squash and a slow breath shorten it with the feet planted; the stretch,
            // the rebound and owner flips narrow it. Nothing ever scales above 100%.
            let breathe: CGFloat = calm ? 0 : 0.007 * (1 - CGFloat(cos(time * 1.9 + Double(node.bodyId) * 1.3)))
            var xs: CGFloat = 1 - node.stretch - max(0, -node.squash) * 0.6
            let ys: CGFloat = 1 - max(0, node.squash) - breathe
            if node.flipT < 1 {
                let before: CGFloat = node.flipT
                node.flipT = min(1, node.flipT + d / 0.26)
                xs *= max(0.04, abs(CGFloat(cos(Double(node.flipT) * Double.pi))))
                // Edge-on: the new owner colour goes on while the picture is at its narrowest.
                if before < 0.5 && node.flipT >= 0.5, let c = node.pendingOutline {
                    node.outline.color = c
                    node.pendingOutline = nil
                }
            } else if let c = node.pendingOutline {
                node.outline.color = c
                node.pendingOutline = nil
            }
            node.sprite.xScale = xs
            node.sprite.yScale = ys
            node.sprite.position.y = -(1 - ys) * node.radius * 0.8
            node.sprite.zRotation = node.lean
            // Same-tier highlight (in the character's shape): eases in and out, breathes slowly.
            var glowTarget: CGFloat = 0
            if let t = highlightTier, node.tier == t {
                if versus, let seat = highlightSeat {
                    let own = node.owner == seat
                    node.glow.color = own ? highlightColor : seatUIColor(seat)
                    glowTarget = own ? 0.6 : 0.95
                } else {
                    node.glow.color = highlightColor
                    glowTarget = 0.85
                }
            }
            node.glowLevel += (glowTarget - node.glowLevel) * easeGlow
            if node.glowLevel < 0.004 && glowTarget == 0 { node.glowLevel = 0 }
            node.glow.alpha = node.glowLevel * glowPulse
            // Guard badge: fades and grows in (up to its own size), bobs gently while shown.
            node.shieldLevel += ((node.shielded ? 1 : 0) - node.shieldLevel) * easeShield
            if node.shieldLevel < 0.004 && !node.shielded { node.shieldLevel = 0 }
            node.shield.alpha = node.shieldLevel
            if node.shieldLevel > 0 {
                node.shield.setScale(0.6 + 0.4 * node.shieldLevel)
                let bob: CGFloat = calm ? 0 : 1.5 * CGFloat(sin(time * 3 + Double(node.bodyId)))
                node.shield.position.y = node.radius * 0.45 + bob
            }
            // Tints: the merge flash first; the danger red eases in after it (and out again), so a
            // piece jiggling on the line never flickers.
            node.flash = max(0, node.flash - d * 3.6)
            let wantRed: CGFloat = node.inDanger && node.tier > 0 && node.flash <= 0 ? 1 : 0
            node.dangerMix += (wantRed - node.dangerMix) * (wantRed > node.dangerMix ? easeRedIn : easeRedOut)
            if wantRed == 0 && node.dangerMix < 0.004 { node.dangerMix = 0 }
            if node.flash > 0 {
                if node.tintKind != 1 {
                    node.sprite.color = .white
                    node.tintKind = 1
                }
                node.sprite.colorBlendFactor = node.flash * node.flash * 0.85
            } else if node.dangerMix > 0 {
                if node.tintKind != 2 {
                    node.sprite.color = Self.dangerTint
                    node.tintKind = 2
                }
                node.sprite.colorBlendFactor = node.dangerMix * (0.16 + 0.16 * redPulse)
            } else if node.sprite.colorBlendFactor != 0 {
                node.sprite.colorBlendFactor = 0
            }
            // Sweat with hysteresis, so it does not blink on and off at the line.
            if node.sweat == nil {
                if node.dangerMix > 0.6 && node.tier > 0 { addSweat(node) }
            } else if node.dangerMix < 0.2 {
                removeSweat(node)
            }
        }
    }

    private func updateDangerVisuals(_ dt: Double) {
        let level = CGFloat(max(0, min(1, dangerLevel)))
        if level == 0 && shownDanger == 0 { return }
        // Rises quickly, calms down a little more slowly.
        let rate: Double = level > shownDanger ? 6 : 3.5
        shownDanger += (level - shownDanger) * CGFloat(1 - exp(-dt * rate))
        if level == 0 && shownDanger < 0.004 { shownDanger = 0 }
        let l = shownDanger
        // The pulse quickens with the danger; its phase is integrated, so changing speed never jumps.
        dangerPhase += dt * (5 + 5 * Double(l))
        let pulse: CGFloat = reduceMotion ? 0.5 : CGFloat(0.5 + 0.5 * sin(dangerPhase))
        dangerBand.alpha = Self.bandRest + (0.3 + 0.35 * pulse) * l
        vignette.alpha = l * (0.38 + 0.3 * pulse)
        dangerLineHot.alpha = l * (0.65 + 0.35 * pulse)
        glassStrokeHot.alpha = l * (0.45 + 0.55 * pulse)
    }

    /// Damped wobble of the stage: amplitude decays smoothly and the phase keeps running, so a
    /// new shake on top of one already playing never jumps.
    private func updateShake(_ dt: Double) {
        guard shakeAmp > 0 else { return }
        shakeClock += dt
        shakeAmp *= CGFloat(exp(-dt * 9))
        if shakeAmp < 0.08 {
            shakeAmp = 0
            shakeClock = 0
            stage.position = .zero
            return
        }
        let x = shakeAmp * CGFloat(sin(shakeClock * 2 * Double.pi * 11))
        let y = shakeAmp * 0.5 * CGFloat(sin(shakeClock * 2 * Double.pi * 8.3))
        stage.position = CGPoint(x: x, y: y)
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

    /// Sets an action's easing and hands it back (keeps the choreography readable).
    private static func eased(_ action: SKAction, _ mode: SKActionTimingMode) -> SKAction {
        action.timingMode = mode
        return action
    }

    /// Owner change in versus: the picture turns like a card (narrowing only) with sparkles behind.
    private func flip(_ node: BodyNode) {
        if !reduceMotion {
            node.flipT = 0
        } else if let c = node.pendingOutline {
            // No turn to hide it behind: the new colour goes on at once.
            node.outline.color = c
            node.pendingOutline = nil
        }
        sparkles(at: node.position, color: seatUIColor(node.owner), count: 8, spread: node.radius * 0.8,
                 rim: node.radius * 0.85)
    }

    // MARK: Held piece & aiming

    func setHeld(tier: Int?, owner: Int, x: Double) {
        let changed = tier != heldTier || owner != heldOwner || held.isHidden
        heldTier = tier
        heldOwner = owner
        heldX = x
        guard let tier else {
            // Hidden at once: after a drop the falling piece takes its place.
            held.isHidden = true
            ghostWanted = false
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
        // While a dropped piece is still falling clear, the entrance waits for it (see sync).
        if changed && dropClearId == nil { introHeld(delay: 0) }
    }

    /// Dims the held piece while a drop is not allowed yet (eased, see updateAimVisuals).
    func setHeldReady(_ ready: Bool) {
        heldReady = ready ? 1 : 0.55
    }

    func clearHighlight() {
        highlightTier = nil
        highlightSeat = nil
    }

    /// The next piece makes its entrance: after `delay` it fades in, grows from 70% to its size
    /// and settles down a few points into the held spot. The landing preview waits for it.
    private func introHeld(delay: Double) {
        heldPivot.removeAction(forKey: "intro")
        heldPivot.alpha = 0
        // The guide and preview follow just after the piece has settled into the held spot.
        aimHoldUntil = time + delay + (reduceMotion ? 0.1 : 0.22)
        if reduceMotion {
            heldPivot.setScale(1)
            heldPivot.position = .zero
            heldPivot.run(.sequence([.wait(forDuration: delay), Self.eased(.fadeIn(withDuration: 0.16), .easeOut)]),
                          withKey: "intro")
            return
        }
        heldPivot.setScale(0.7)
        heldPivot.position = CGPoint(x: 0, y: 14)
        let appear = SKAction.group([Self.eased(.fadeIn(withDuration: 0.14), .easeOut),
                                     Self.eased(.scale(to: 1, duration: 0.26), .easeOut),
                                     Self.eased(.move(to: .zero, duration: 0.26), .easeOut)])
        heldPivot.run(.sequence([.wait(forDuration: delay), appear]), withKey: "intro")
    }

    /// Moves the held piece and recomputes the landing preview (shown by updateAimVisuals).
    func updateAim(x: Double, bodies: [Body]) {
        guard let tier = heldTier else { return }
        let cx = config.clampDropX(x, tier: max(tier, 1))
        heldX = cx
        let r = config.radius(tier)
        let p = scenePoint(Vec2(cx, config.spawnY))
        held.position = p
        aimRadius = CGFloat(r)
        guard showGuide else { ghostWanted = false; return }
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
            ghostWanted = false
            return
        }
        ghostWanted = true
        ghostTarget = scenePoint(Vec2(cx, landY))
    }

    /// Animates the held piece to x (used for the opponent / AI aiming).
    func glideHeld(to x: Double, bodies: [Body]) {
        let target = config.clampDropX(x, tier: max(heldTier ?? 1, 1))
        // Same glide at any frame rate (a quarter of the way per 60 Hz frame).
        let k = 1 - pow(0.75, max(frameDt, 1.0 / 240) * 60)
        let nx = heldX + (target - heldX) * k
        updateAim(x: abs(target - nx) < 0.5 ? target : nx, bodies: bodies)
    }

    /// Held piece readiness and sway, landing preview and guide, eased every frame.
    private func updateAimVisuals(_ dt: Double) {
        let calm = reduceMotion
        held.alpha += (heldReady - held.alpha) * CGFloat(1 - exp(-dt * 12))
        // Follow-through: the held piece tips back a little while dragged and sways upright after.
        let x = held.position.x
        let moved = x - lastHeldSceneX
        lastHeldSceneX = x
        if held.isHidden || abs(moved) > 40 {
            aimVel = 0
        } else {
            let raw = moved / CGFloat(max(dt, 1.0 / 240))
            aimVel += (raw - aimVel) * CGFloat(1 - exp(-dt * 25))
        }
        let swayTarget: CGFloat = calm || held.isHidden ? 0 : max(-0.14, min(0.14, aimVel * 0.00035))
        let steps = max(1, min(8, Int((dt * 120).rounded(.up))))
        let h = CGFloat(dt) / CGFloat(steps)
        for _ in 0..<steps {
            heldSwayVel += (230 * (swayTarget - heldSway) - 17 * heldSwayVel) * h
            heldSway += heldSwayVel * h
        }
        heldSprite.zRotation = heldSway

        // Landing preview: fades in and out instead of popping, glides between heights.
        let want = ghostWanted && !held.isHidden && heldTier != nil && time >= aimHoldUntil
        let target: CGFloat = want ? 1 : 0
        ghostShown += (target - ghostShown) * CGFloat(1 - exp(-dt * (want ? 12 : 20)))
        if !want && ghostShown < 0.02 { ghostShown = 0 }
        if ghostShown <= 0 {
            if !ghost.isHidden { ghost.isHidden = true }
            if !guide.isHidden { guide.isHidden = true }
            return
        }
        if ghost.isHidden {
            ghost.isHidden = false
            guide.isHidden = false
            ghostY = ghostTarget.y
        }
        if want {
            // Up: at once (a lagging preview would sink into the piece it rests on). Down: a short
            // glide, so it only ever floats above the pile for a moment.
            if ghostTarget.y >= ghostY {
                ghostY = ghostTarget.y
            } else {
                ghostY += (ghostTarget.y - ghostY) * CGFloat(1 - exp(-dt * 26))
                if abs(ghostTarget.y - ghostY) < 0.25 { ghostY = ghostTarget.y }
            }
        }
        ghost.position = CGPoint(x: ghostTarget.x, y: ghostY)
        let ready = max(0, min(1, (held.alpha - 0.55) / 0.45))
        let breathe: CGFloat = calm ? 0 : 0.035 * CGFloat(sin(time * 2.4))
        ghost.alpha = ghostShown * (0.3 + breathe) * (0.6 + 0.4 * ready)
        guide.alpha = ghostShown * (0.4 + 0.6 * ready)
        layoutGuide(x: ghostTarget.x, top: held.position.y - aimRadius, bottom: ghostY + aimRadius, dt: dt, calm: calm)
    }

    /// Lays the guide's dashes from under the held piece down to the preview. They march slowly
    /// downwards and fade in and out at the ends, so none of them ever pops.
    private func layoutGuide(x: CGFloat, top: CGFloat, bottom: CGFloat, dt: Double, calm: Bool) {
        let step = Self.dashStep
        if !calm {
            guidePhase += CGFloat(dt) * 15
            if guidePhase >= step { guidePhase -= step * (guidePhase / step).rounded(.down) }
        }
        let start = top - 3
        let end = bottom + 3
        let fadeLen: CGFloat = 14
        for i in 0..<guideDashes.count {
            let dash = guideDashes[i]
            let y = start - guidePhase - CGFloat(i) * step
            let a = min(start - y, y - end) / fadeLen
            if a <= 0 {
                if !dash.isHidden { dash.isHidden = true }
                continue
            }
            if dash.isHidden { dash.isHidden = false }
            dash.position = CGPoint(x: x, y: y)
            dash.alpha = min(1, a) * 0.45
        }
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
            for id in m.consumedIds { absorbTargets[id] = p }
            mergeBurst(at: p, radius: CGFloat(config.radius(m.tier)), tier: m.tier, chain: m.chain, owner: m.owner)
            if m.chain >= 2 { chainLabel(m.chain, at: p) }
            if m.captured {
                // Below the combo badge when both show.
                floatText("抢到了!", at: CGPoint(x: p.x, y: p.y + (m.chain >= 2 ? -8 : 24)), color: seatUIColor(m.owner), size: 20)
            }
            if m.chain >= 4 { shake(amount: min(2.5 + CGFloat(m.chain) * 0.6, 6)) }
        case .graduated(let pos, let owner, _, let consumedIds, _, _):
            let p = scenePoint(pos)
            for id in consumedIds { absorbTargets[id] = p }
            let accent = versus ? seatUIColor(owner) : setUIColor(owner)
            emitSparkles(in: effects, at: p, color: Self.gold, count: reduceMotion ? 18 : 36, spread: 160,
                         z: Self.behindPieces, delay: 0.08)
            confettiRain(colors: [Self.gold, accent, UIColor(hex: 0xFF8FB8), UIColor(hex: 0x5BC0EB), .white],
                         count: reduceMotion ? 14 : 28)
            floatText("毕业啦!", at: p, color: versus ? seatUIColor(owner) : UIColor(hex: 0xF5B700), size: 34,
                      shade: Self.labelShade)
            shake(amount: 7)
        case .bubblePopped(let bubbleId, let target, let newTier, let prev, let owner, _):
            if let n = nodes[target] {
                // The bubble is drawn into the piece it lifts.
                absorbTargets[bubbleId] = n.position
                emitSparkles(in: effects, at: n.position, color: .white, count: 14, spread: n.radius * 1.2,
                             z: Self.behindPieces, delay: 0.04, rim: n.radius * 0.85)
                let rainbow: [UIColor] = (0..<6).map { (k: Int) -> UIColor in
                    UIColor(hue: CGFloat(k) / 6, saturation: 0.55, brightness: 1, alpha: 1)
                }
                // Behind every character: it only shows in the gaps, never over a neighbour.
                confetti(in: effects, at: n.position, colors: rainbow, count: 10, spread: n.radius * 1.4 + 12, z: -2,
                         delay: 0.04)
                n.flash = 0.9
                // A little gulp as it takes the bubble in (the spring never goes above 100%).
                n.squashVel = max(n.squashVel, 2.6)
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
                // Kick the squash spring: it compresses over a few frames, rebounds softly and settles.
                let peak = CGFloat(0.15 * strength + 0.03)
                if n.squash < peak * 0.6 { n.squashVel = max(n.squashVel, peak * 46) }
                // Hard landings kick up a little dust (at most a few times a second per piece).
                if strength >= 0.45 && time - n.lastDust > 0.35 {
                    n.lastDust = time
                    dust(at: CGPoint(x: n.position.x, y: n.position.y - n.radius * n.grow * 0.88), radius: n.radius * n.grow,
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
        arrow.alpha = 0
        arrow.setScale(0.6)
        addChild(arrow)
        let appear = SKAction.group([Self.eased(.fadeIn(withDuration: 0.12), .easeOut),
                                     Self.eased(.scale(to: 1, duration: 0.18), .easeOut)])
        let nod = SKAction.sequence([Self.eased(.moveBy(x: 0, y: -6, duration: 0.17), .easeInEaseOut),
                                     Self.eased(.moveBy(x: 0, y: 6, duration: 0.17), .easeInEaseOut)])
        let leave = SKAction.group([Self.eased(.fadeOut(withDuration: 0.26), .easeIn),
                                    Self.eased(.moveBy(x: 0, y: -6, duration: 0.26), .easeIn)])
        arrow.run(.sequence([appear, .repeat(nod, count: reduceMotion ? 1 : 2), leave, .removeFromParent()]))
    }

    /// Pieces pushed out over the line: red sparkles where each one was, and one label for all.
    func playOverflow(_ removed: [Body]) {
        guard !removed.isEmpty else { return }
        var sumX: CGFloat = 0
        var top: CGFloat = 0
        for b in removed {
            let p = scenePoint(b.pos)
            sumX += p.x
            top = max(top, p.y)
            sparkles(at: p, color: .systemRed, count: 10, spread: CGFloat(b.radius))
        }
        floatText("挤出去了!", at: CGPoint(x: sumX / CGFloat(removed.count), y: min(top, size.height - 40)),
                  color: .systemRed, size: 18)
    }

    /// Twinkles flying out from `p`, behind every character. Around a piece that stays, pass its
    /// `rim`: they start there and travel `spread` further out, so they show in the gaps at once.
    func sparkles(at p: CGPoint, color: UIColor, count: Int, spread: CGFloat, rim: CGFloat = 0) {
        emitSparkles(in: effects, at: p, color: color, count: reduceMotion ? (count + 1) / 2 : count, spread: spread,
                     z: Self.behindPieces, rim: rim)
    }

    /// How many more transient effect nodes may be added right now.
    private var budgetLeft: Int { max(0, Self.particleBudget - effects.children.count) }

    /// Colour of an owner's character set.
    private func setUIColor(_ owner: Int) -> UIColor {
        guard !ownerSets.isEmpty else { return UIColor(hex: 0xFFB45A) }
        return Theme.setUIColor(ownerSets[min(max(owner, 0), ownerSets.count - 1)])
    }

    /// A few small glints on a newborn piece itself: children of it and inside its circle, so they
    /// never cover a neighbour. They pop one after another as it finishes growing.
    private func glints(on node: BodyNode, radius r: CGFloat) {
        let count = reduceMotion ? 1 : 3
        let tex = TextureFactory.shared.sparkle()
        let side = max(8, min(16, r * 0.34))
        let base = CGFloat.random(in: 0...(2 * CGFloat.pi))
        for k in 0..<count {
            let s = SKSpriteNode(texture: tex)
            s.size = CGSize(width: side, height: side)
            let a = base + CGFloat(k) * 2.1
            let dist = r * CGFloat.random(in: 0.22...0.48)
            s.position = CGPoint(x: cos(a) * dist, y: sin(a) * dist)
            s.zPosition = 7
            s.zRotation = CGFloat.random(in: 0...1.5)
            s.setScale(0)
            let pop = Self.eased(.scale(to: 1, duration: 0.12), .easeOut)
            let out = Self.eased(.scale(to: 0, duration: 0.2), .easeIn)
            s.run(.sequence([.wait(forDuration: 0.1 + Double(k) * 0.08),
                             .group([.sequence([pop, out]), .rotate(byAngle: 1.4, duration: 0.32)]),
                             .removeFromParent()]))
            node.addChild(s)
        }
    }

    /// Twinkles (four-pointed, with a few five-pointed stars) flying outwards from `p`: each one
    /// grows in, drifts out with an ease-out, shrinks and fades, on slightly different timings.
    /// With a `rim` (behind a piece that stays at `p`) they start on it and fly `spread` further
    /// out, so their whole life plays in the gaps instead of hidden behind that piece.
    private func emitSparkles(in parent: SKNode, at p: CGPoint, color: UIColor, count: Int, spread: CGFloat, z: CGFloat,
                              delay: Double = 0, rim: CGFloat = 0) {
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
            s.zPosition = z
            s.zRotation = CGFloat.random(in: 0...1.5)
            s.setScale(0.35)
            s.alpha = 0
            let life = Double.random(in: 0.42...0.56)
            let a = CGFloat(k) / CGFloat(n) * 2 * .pi + CGFloat.random(in: -0.3...0.3)
            s.position = CGPoint(x: p.x + cos(a) * rim, y: p.y + sin(a) * rim)
            let dist = spread * CGFloat.random(in: 0.5...1.0)
            let move = Self.eased(.moveBy(x: cos(a) * dist, y: sin(a) * dist, duration: life), .easeOut)
            let grow = SKAction.sequence([Self.eased(.scale(to: 1, duration: 0.09), .easeOut),
                                          Self.eased(.scale(to: 0.25, duration: life - 0.09), .easeIn)])
            let fade = SKAction.sequence([.fadeIn(withDuration: 0.05), .wait(forDuration: life * 0.45 - 0.05),
                                          Self.eased(.fadeOut(withDuration: life * 0.55), .easeIn)])
            let dir: CGFloat = k % 2 == 0 ? 1 : -1
            let spin = SKAction.rotate(byAngle: dir * .pi, duration: life)
            var steps: [SKAction] = []
            if delay > 0 { steps.append(.wait(forDuration: delay)) }
            steps.append(.group([move, grow, fade, spin]))
            steps.append(.removeFromParent())
            s.run(.sequence(steps))
            parent.addChild(s)
        }
    }

    /// Confetti diamonds and strips: thrown up and out, then fluttering down as they fade.
    /// In the jar it is placed behind every character (z -2), so it only shows in the gaps.
    private func confetti(in parent: SKNode, at p: CGPoint, colors: [UIColor], count: Int, spread: CGFloat, z: CGFloat,
                          delay: Double = 0) {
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
            s.alpha = 0
            let a = CGFloat.random(in: 0.2...(CGFloat.pi - 0.2))
            let dist = spread * CGFloat.random(in: 0.55...1.0)
            let up = Self.eased(.moveBy(x: cos(a) * dist, y: sin(a) * dist * 0.85, duration: 0.3), .easeOut)
            let fall = Self.eased(.moveBy(x: cos(a) * dist * 0.25, y: -CGFloat.random(in: 24...42), duration: 0.5), .easeIn)
            let flutter = SKAction.sequence([Self.eased(.scaleX(to: 0.25, duration: 0.12), .easeInEaseOut),
                                             Self.eased(.scaleX(to: 1, duration: 0.12), .easeInEaseOut)])
            var steps: [SKAction] = []
            if delay > 0 { steps.append(.wait(forDuration: delay)) }
            steps.append(.group([.sequence([up, fall]),
                                 .rotate(byAngle: CGFloat.random(in: -4...4), duration: 0.8),
                                 .repeat(flutter, count: 3),
                                 .sequence([.fadeIn(withDuration: 0.04), .wait(forDuration: 0.44),
                                            Self.eased(.fadeOut(withDuration: 0.32), .easeIn)])]))
            steps.append(.removeFromParent())
            s.run(.sequence(steps))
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
            let fall = Self.eased(.moveBy(x: CGFloat.random(in: -30...30), y: -CGFloat.random(in: 220...380), duration: dur),
                                  .easeIn)
            let flutter = SKAction.sequence([Self.eased(.scaleX(to: 0.2, duration: 0.14), .easeInEaseOut),
                                             Self.eased(.scaleX(to: 1, duration: 0.14), .easeInEaseOut)])
            s.run(.sequence([
                .wait(forDuration: Double(k) * 0.025),
                .group([fall,
                        .rotate(byAngle: CGFloat.random(in: -5...5), duration: dur),
                        .repeat(flutter, count: Int(dur / 0.28)),
                        .sequence([.fadeIn(withDuration: 0.1), .wait(forDuration: dur * 0.6 - 0.1),
                                   Self.eased(.fadeOut(withDuration: dur * 0.4), .easeIn)])]),
                .removeFromParent(),
            ]))
            effects.addChild(s)
        }
    }

    /// Merge burst, a beat after the two pieces pull together: twinkles in the tier colour plus
    /// confetti in the tier, set (or seat) and combo colours, all behind the characters. Bigger
    /// for long chains and big characters.
    private func mergeBurst(at p: CGPoint, radius r: CGFloat, tier: Int, chain: Int, owner: Int) {
        let tierColor = Theme.tierColor(tier)
        let big = tier >= 8
        let calm = reduceMotion
        let twinkles = 6 + min(chain, 6) * 2 + (big ? 4 : 0)
        // From the newborn's rim outwards: behind it, so they show in the gaps from the start.
        emitSparkles(in: effects, at: p, color: tierColor, count: calm ? twinkles / 2 : twinkles,
                     spread: r * 0.9, z: Self.behindPieces, delay: 0.05, rim: r * 0.85)
        let colors: [UIColor] = [tierColor, versus ? seatUIColor(owner) : setUIColor(owner), .white,
                                 Self.chainColor(max(chain, 2))]
        let bits = 4 + min(chain, 5) * 2 + (big ? 4 : 0)
        confetti(in: effects, at: p, colors: colors, count: calm ? bits / 2 : bits,
                 spread: r * 1.3 + 16, z: -2, delay: 0.05)
    }

    /// Speed lines above a piece that is falling fast (behind every character): two steady
    /// lines, one each side, that get a little stronger the faster it falls.
    private func trail(_ node: BodyNode, speed: CGFloat) {
        guard time - node.lastTrail >= 0.04, budgetLeft > 40 else { return }
        node.lastTrail = time
        let tex = TextureFactory.shared.streak()
        let r = node.radius * node.grow
        let len = min(r * 1.3, 16 + speed * 0.02)
        let color = node.tier == 0 ? UIColor(hex: 0xFFB8E6) : Theme.tierColor(node.tier)
        let strength = min(0.5, 0.25 + (speed - 480) / 1600)
        for k in 0..<2 {
            let s = SKSpriteNode(texture: tex)
            s.size = CGSize(width: 2.5, height: len)
            let side: CGFloat = k == 0 ? -1 : 1
            s.position = CGPoint(x: node.position.x + side * r * 0.36, y: node.position.y + r * 0.55 + len * 0.5)
            s.color = color
            s.colorBlendFactor = 1
            s.alpha = strength
            s.zPosition = -2
            s.run(.sequence([.group([Self.eased(.fadeOut(withDuration: 0.22), .easeOut),
                                     Self.eased(.scaleY(to: 0.3, duration: 0.22), .easeOut)]),
                             .removeFromParent()]))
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
            let move = Self.eased(.moveBy(x: side * CGFloat.random(in: 10...22) * (0.6 + strength),
                                          y: CGFloat.random(in: 3...12), duration: 0.34), .easeOut)
            s.run(.sequence([
                .group([move,
                        .sequence([.wait(forDuration: 0.1), Self.eased(.fadeOut(withDuration: 0.24), .easeIn)]),
                        Self.eased(.scale(to: 0.3, duration: 0.34), .easeIn),
                        .rotate(byAngle: side * 2, duration: 0.34)]),
                .removeFromParent(),
            ]))
            effects.addChild(s)
        }
    }

    /// Skill burst: sparkles and stars flying outwards at scattered angles and distances, so they
    /// read as a burst, never as a ring around a character. Behind the characters, like the
    /// other bursts.
    private func skillBurst(at p: CGPoint, color: UIColor) {
        let twinkle = TextureFactory.shared.sparkle()
        let star = TextureFactory.shared.star()
        let n = min(reduceMotion ? 8 : 16, budgetLeft)
        for k in 0..<n {
            let a = CGFloat(k) / CGFloat(n) * 2 * .pi + CGFloat.random(in: -0.3...0.3)
            let s = SKSpriteNode(texture: k % 2 == 0 ? twinkle : star)
            s.size = CGSize(width: k % 2 == 0 ? 16 : 12, height: k % 2 == 0 ? 16 : 12)
            s.color = k % 4 == 1 ? .white : color
            s.colorBlendFactor = 1
            s.position = p
            s.zPosition = Self.behindPieces
            s.setScale(0.4)
            effects.addChild(s)
            let dist: CGFloat = CGFloat.random(in: 70...130)
            let life = Double.random(in: 0.42...0.52)
            let move = Self.eased(.moveBy(x: cos(a) * dist, y: sin(a) * dist, duration: life), .easeOut)
            let grow = SKAction.sequence([Self.eased(.scale(to: 1, duration: 0.1), .easeOut),
                                          Self.eased(.scale(to: 0.4, duration: life - 0.1), .easeIn)])
            s.run(.sequence([.group([move, grow,
                                     .rotate(byAngle: 3, duration: life),
                                     .sequence([.wait(forDuration: life * 0.45), Self.eased(.fadeOut(withDuration: life * 0.55), .easeIn)])]),
                             .removeFromParent()]))
        }
        confetti(in: effects, at: p, colors: [color, .white, Self.gold], count: reduceMotion ? 4 : 8, spread: 70, z: -2)
    }

    /// Combo colours, cool to hot as the chain grows: sky, green, orange, coral, purple, gold.
    private static func chainColor(_ chain: Int) -> UIColor {
        let hexes: [UInt32] = [0x4FB6F0, 0x37BF7E, 0xFF9F2E, 0xFF5C7A, 0xA061F0, 0xF2A900]
        return UIColor(hex: hexes[max(0, min(chain - 2, hexes.count - 1))])
    }

    /// Combo badge: a coloured pill that pops in (overshoots, then settles), holds, then floats
    /// away. In a fast chain the new count takes over the previous badge's spot and lifts that
    /// one away, so badges never pile up on each other. Only the badge scales; pieces never do.
    func chainLabel(_ chain: Int, at p: CGPoint) {
        let calm = reduceMotion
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
            // Twinkles on the badge corners, turning slowly for as long as the badge is up.
            let tex = TextureFactory.shared.sparkle()
            for k in 0..<2 {
                let s = SKSpriteNode(texture: tex)
                s.size = CGSize(width: 14, height: 14)
                s.position = CGPoint(x: (k == 0 ? -1 : 1) * tw / 2, y: (k == 0 ? 1 : -1) * th / 2)
                s.zPosition = 4
                if !calm { s.run(.repeatForever(.rotate(byAngle: .pi, duration: 0.8))) }
                badge.addChild(s)
            }
        }
        // Kept inside the scene, including the pop overshoot.
        let half = tw * 0.5 * 1.18 + 4
        var spot = CGPoint(x: min(max(p.x, half), max(half, size.width - half)),
                           y: min(p.y + 40, size.height - th))
        if let old = lastBadge, old.parent != nil {
            if abs(old.position.x - spot.x) < tw && abs(old.position.y - spot.y) < th * 1.6 {
                spot = old.position
            }
            old.removeAllActions()
            old.zPosition = 61.5
            let lift = SKAction.group([Self.eased(.moveBy(x: 0, y: calm ? 0 : th * 0.9, duration: 0.22), .easeOut),
                                       Self.eased(.scale(to: calm ? 1 : 0.7, duration: 0.22), .easeOut),
                                       Self.eased(.fadeOut(withDuration: 0.18), .easeIn)])
            old.run(.sequence([lift, .removeFromParent()]))
        }
        badge.position = spot
        badge.zPosition = 62
        effects.addChild(badge)
        lastBadge = badge
        let away = SKAction.group([Self.eased(.moveBy(x: 0, y: calm ? 0 : 26, duration: 0.42), .easeIn),
                                   Self.eased(.fadeOut(withDuration: 0.42), .easeIn)])
        if calm {
            badge.alpha = 0
            badge.run(.sequence([.fadeIn(withDuration: 0.12), .wait(forDuration: 0.62), away, .removeFromParent()]))
            return
        }
        badge.setScale(0.2)
        badge.zRotation = -0.12
        let up = SKAction.group([Self.eased(.scale(to: 1.18, duration: 0.12), .easeOut),
                                 Self.eased(.rotate(toAngle: 0.04, duration: 0.12), .easeOut)])
        let back = SKAction.group([Self.eased(.scale(to: 0.96, duration: 0.09), .easeInEaseOut),
                                   Self.eased(.rotate(toAngle: 0, duration: 0.09), .easeInEaseOut)])
        let settle = Self.eased(.scale(to: 1, duration: 0.08), .easeInEaseOut)
        badge.run(.sequence([up, back, settle, .wait(forDuration: 0.45), away, .removeFromParent()]))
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
        // Keep the whole label inside the scene, including its pop (`size` is the font size here).
        let half: CGFloat = label.frame.width * 0.58
        label.position.x = min(max(p.x, half), max(half, self.size.width - half))
        effects.addChild(label)
        let rise = Self.eased(.moveBy(x: 0, y: reduceMotion ? 16 : 40, duration: 0.8), .easeOut)
        let fade = SKAction.sequence([.wait(forDuration: 0.45), Self.eased(.fadeOut(withDuration: 0.35), .easeIn)])
        if reduceMotion {
            label.alpha = 0
            label.run(.sequence([.fadeIn(withDuration: 0.12), .group([rise, fade]), .removeFromParent()]))
            return
        }
        label.setScale(0.4)
        label.run(.sequence([
            Self.eased(.scale(to: 1.12, duration: 0.12), .easeOut),
            Self.eased(.scale(to: 1, duration: 0.1), .easeInEaseOut),
            .group([rise, fade]),
            .removeFromParent(),
        ]))
    }

    /// "+N" rising from the merge point: chunky digits in warm orange, bigger for bigger scores.
    /// One arriving right on top of the previous one starts just above it instead.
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
        var start = CGPoint(x: min(max(p.x, half), max(half, size.width - half)), y: min(p.y, size.height - 50))
        if let prev = lastScorePop, prev.parent != nil, time - lastScorePopTime < 0.5,
           abs(prev.position.x - start.x) < half * 2, abs(prev.position.y - start.y) < fs * 1.2 {
            start.y = min(prev.position.y + fs * 1.2, size.height - 30)
        }
        node.position = start
        node.zPosition = 61
        effects.addChild(node)
        lastScorePop = node
        lastScorePopTime = time
        let rise = Self.eased(.moveBy(x: 0, y: reduceMotion ? 14 : 34, duration: 0.7), .easeOut)
        let fade = SKAction.sequence([.wait(forDuration: 0.4), Self.eased(.fadeOut(withDuration: 0.3), .easeIn)])
        if reduceMotion {
            node.alpha = 0
            node.run(.sequence([.fadeIn(withDuration: 0.1), .group([rise, fade]), .removeFromParent()]))
            return
        }
        node.setScale(0.5)
        node.run(.sequence([
            Self.eased(.scale(to: 1.12, duration: 0.1), .easeOut),
            Self.eased(.scale(to: 1, duration: 0.08), .easeInEaseOut),
            .group([rise, fade]),
            .removeFromParent(),
        ]))
    }

    /// Short shake of the whole jar (glass, pieces and effects together), decaying smoothly.
    /// Skipped with Reduce Motion.
    func shake(amount: CGFloat) {
        guard !reduceMotion else { return }
        shakeAmp = max(shakeAmp, min(amount, 7))
    }

    /// Full-screen entrance of a main character. The figure itself is shown in 3D by the game
    /// view's overlay (centred over the jar); this layer is its stage, choreographed in beats:
    /// the shade and colour wash fall, the rays open behind the figure, speed lines and a burst
    /// of twinkles and confetti fly, the title ribbon slides in low in the jar and its title pops,
    /// then the skill pill rises. At HeroShowcase.duration (when the 3D layer starts its 0.3 s
    /// fade) everything leaves in turn — pill, ribbon, rays, bars — and the shade goes last,
    /// so the 3D figure never floats over the live jar.
    func heroCutIn(character: CharacterInfo, title: String, subtitle: String, color: UIColor) {
        _ = character
        let W = size.width, H = size.height
        let calm = reduceMotion
        let hold = HeroShowcase.duration
        let layer = SKNode()
        layer.zPosition = 100
        addChild(layer)
        shake(amount: 5)

        // Beat 1: shade and a colour wash from the top.
        let shade = SKSpriteNode(color: UIColor(hex: 0x2B1D16), size: size)
        shade.anchorPoint = .zero
        shade.alpha = 0
        shade.zPosition = 0
        layer.addChild(shade)
        shade.run(.sequence([Self.eased(.fadeAlpha(to: 0.45, duration: 0.16), .easeOut),
                             .wait(forDuration: max(0, hold - 0.14)),
                             Self.eased(.fadeOut(withDuration: 0.32), .easeInEaseOut)]))
        let wash = SKSpriteNode(texture: TextureFactory.shared.fade())
        wash.color = color
        wash.colorBlendFactor = 1
        wash.alpha = 0
        wash.anchorPoint = CGPoint(x: 0.5, y: 1)
        wash.size = CGSize(width: W, height: H * 0.7)
        wash.position = CGPoint(x: W / 2, y: H)
        wash.zPosition = 0.5
        layer.addChild(wash)
        wash.run(.sequence([Self.eased(.fadeAlpha(to: 0.35, duration: 0.22), .easeOut),
                            .wait(forDuration: max(0, hold - 0.2)),
                            Self.eased(.fadeOut(withDuration: 0.3), .easeInEaseOut)]))

        // Beat 2: rays open behind the figure (starting at 82%, so the square texture's edges
        // never show inside the jar, even while it turns).
        let center = CGPoint(x: W / 2, y: H * 0.55)
        let rays = SKSpriteNode(texture: TextureFactory.shared.rays(color: color))
        rays.size = CGSize(width: H * 1.6, height: H * 1.6)
        rays.position = center
        rays.zPosition = 1
        rays.alpha = 0
        rays.setScale(calm ? 1 : 0.82)
        layer.addChild(rays)
        let raysIn = SKAction.group([Self.eased(.fadeAlpha(to: 0.9, duration: 0.24), .easeOut),
                                     Self.eased(.scale(to: 1, duration: 0.42), .easeOut)])
        let raysOut = SKAction.group([Self.eased(.fadeOut(withDuration: 0.3), .easeIn),
                                      Self.eased(.scale(to: calm ? 1 : 0.92, duration: 0.3), .easeIn)])
        rays.run(.sequence([.wait(forDuration: 0.04), raysIn, .wait(forDuration: max(0, hold - 0.46)), raysOut]))
        if !calm { rays.run(.repeatForever(.rotate(byAngle: .pi, duration: 3.6))) }

        // Speed lines sweeping across, one after another.
        if !calm {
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
                let sweep = SKAction.moveBy(x: W + 2 * len, y: 0, duration: Double.random(in: 0.34...0.48))
                s.run(.sequence([.wait(forDuration: 0.05 + Double(k) * 0.07), sweep, .removeFromParent()]))
                layer.addChild(s)
            }
        }

        // Burst as the figure springs in.
        emitSparkles(in: layer, at: center, color: color, count: calm ? 12 : 26, spread: W * 0.6, z: 3, delay: 0.1)
        confetti(in: layer, at: center, colors: [color, .white, Self.gold], count: calm ? 8 : 16, spread: W * 0.45, z: 3,
                 delay: 0.1)

        // Cinematic bars.
        let barH = H * 0.075
        let barColor = UIColor(hex: 0x2B1D16, alpha: 0.85)
        let topBar = SKSpriteNode(color: barColor, size: CGSize(width: W, height: barH))
        topBar.anchorPoint = .zero
        topBar.zPosition = 6
        let bottomBar = SKSpriteNode(color: barColor, size: CGSize(width: W, height: barH))
        bottomBar.anchorPoint = .zero
        bottomBar.zPosition = 6
        layer.addChild(topBar)
        layer.addChild(bottomBar)
        if calm {
            topBar.position = CGPoint(x: 0, y: H - barH)
            bottomBar.position = .zero
            for bar in [topBar, bottomBar] {
                bar.alpha = 0
                bar.run(.sequence([.fadeIn(withDuration: 0.2), .wait(forDuration: max(0, hold - 0.16)),
                                   .fadeOut(withDuration: 0.24)]))
            }
        } else {
            topBar.position = CGPoint(x: 0, y: H)
            bottomBar.position = CGPoint(x: 0, y: -barH)
            topBar.run(.sequence([Self.eased(.moveBy(x: 0, y: -barH, duration: 0.22), .easeOut),
                                  .wait(forDuration: max(0, hold - 0.18)),
                                  Self.eased(.moveBy(x: 0, y: barH, duration: 0.24), .easeIn)]))
            bottomBar.run(.sequence([Self.eased(.moveBy(x: 0, y: barH, duration: 0.22), .easeOut),
                                     .wait(forDuration: max(0, hold - 0.18)),
                                     Self.eased(.moveBy(x: 0, y: -barH, duration: 0.24), .easeIn)]))
        }

        // Beat 3: title ribbon, a slanted band that slides in from the left and settles.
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
        if calm {
            banner.position = CGPoint(x: W / 2, y: bannerY)
            banner.alpha = 0
            banner.run(.sequence([.wait(forDuration: 0.12), Self.eased(.fadeIn(withDuration: 0.2), .easeOut),
                                  .wait(forDuration: max(0, hold - 0.32)), Self.eased(.fadeOut(withDuration: 0.22), .easeIn)]))
        } else {
            banner.position = CGPoint(x: W / 2 - W - 60, y: bannerY)
            let slideIn = Self.eased(.move(to: CGPoint(x: W / 2 + 10, y: bannerY), duration: 0.2), .easeOut)
            let settle = Self.eased(.move(to: CGPoint(x: W / 2, y: bannerY), duration: 0.12), .easeInEaseOut)
            let slideOut = Self.eased(.move(to: CGPoint(x: W / 2 + W + 80, y: bannerY), duration: 0.26), .easeIn)
            banner.run(.sequence([.wait(forDuration: 0.12), slideIn, settle, .wait(forDuration: max(0, hold - 0.44)), slideOut]))
        }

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
        titleNode.zPosition = 3
        banner.addChild(titleNode)
        if calm {
            titleNode.setScale(fit)
        } else {
            // The title pops once the ribbon has arrived.
            titleNode.setScale(fit * 0.4)
            titleNode.alpha = 0
            let titlePop = SKAction.group([.fadeIn(withDuration: 0.08), Self.eased(.scale(to: fit * 1.12, duration: 0.14), .easeOut)])
            let titleSettle = Self.eased(.scale(to: fit, duration: 0.1), .easeInEaseOut)
            titleNode.run(.sequence([.wait(forDuration: 0.26), titlePop, titleSettle]))
        }

        // Beat 4: the skill line in a white pill rises in under the ribbon.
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
        let rise: CGFloat = calm ? 0 : 8
        subNode.position = CGPoint(x: W / 2, y: bannerY - ribbonH / 2 - 30 - rise)
        subNode.zPosition = 8
        subNode.alpha = 0
        layer.addChild(subNode)
        let subIn = SKAction.group([Self.eased(.fadeIn(withDuration: 0.18), .easeOut),
                                    Self.eased(.moveBy(x: 0, y: rise, duration: 0.22), .easeOut)])
        let subOut = SKAction.group([Self.eased(.fadeOut(withDuration: 0.14), .easeIn),
                                     Self.eased(.moveBy(x: 0, y: -rise * 0.75, duration: 0.14), .easeIn)])
        subNode.run(.sequence([.wait(forDuration: 0.42), subIn, .wait(forDuration: max(0, hold - 0.68)), subOut]))

        // Gone once the shade has faded (hold + 0.34 s).
        layer.run(.sequence([.wait(forDuration: hold + 0.4), .removeFromParent()]))
    }
}
