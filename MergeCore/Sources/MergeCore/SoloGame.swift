// Solo "经典" mode: drop until the jar overflows; chains multiply points.

public enum SoloEvent: Equatable, Sendable {
    case world(WorldEvent)
    case scored(points: Int, chain: Int, at: Vec2)
    case dropped(id: Int, tier: Int, x: Double)
    case heroCalled(Skill)
    case gameOver(score: Int)
}

/// Solo-only tuning (经典 and 每日挑战). Versus, online or against the computer, never reads it:
/// matches keep `JarConfig`, `Bag` and `MatchSetup` as they are.
/// `SoloDifficultySimulation` measures a preset (SIM=1; RULES=classic for the old one).
public struct SoloRules: Codable, Sendable, Equatable {
    /// Seconds a body may stay above the top line before the run ends.
    public var dangerSeconds: Double
    /// A freshly dropped piece is ignored by the line check for this long.
    public var newPieceGrace: Double
    public var dropCooldown: Double
    /// Merges needed to fill the hero meter (a 3+ chain merge counts twice).
    public var heroMax: Int
    /// Merges that create a tier below this one do not charge the hero meter.
    public var heroMinTier: Int
    /// Every n-th bag swaps its smallest piece for a rainbow bubble (0 = never).
    public var bubbleEveryBags: Int
    /// Character size relative to the jar (see `JarConfig.sizeScale`).
    public var sizeScale: Double
    /// Line immunity only pauses the danger clock, and 守护 cannot restart it while it is still running
    /// (拍立得 still clears the clock, as its text says). Without this, steady 守护 merges kept a pile
    /// far over the top line alive forever.
    public var strictImmunity: Bool
    /// Biggest piece 讨伐 may knock out in solo (the shared skill goes up to tier 8, which in solo
    /// let a set wipe out its own 7s and 8s forever and never fill the jar).
    public var subjugateMaxTier: Int

    public init(dangerSeconds: Double, newPieceGrace: Double, dropCooldown: Double, heroMax: Int, heroMinTier: Int,
                bubbleEveryBags: Int, sizeScale: Double, strictImmunity: Bool,
                subjugateMaxTier: Int) {
        self.dangerSeconds = dangerSeconds
        self.newPieceGrace = newPieceGrace
        self.dropCooldown = dropCooldown
        self.heroMax = heroMax
        self.heroMinTier = heroMinTier
        self.bubbleEveryBags = bubbleEveryBags
        self.sizeScale = sizeScale
        self.strictImmunity = strictImmunity
        self.subjugateMaxTier = subjugateMaxTier
    }

    /// The original, gentler rules (kept for comparisons and tests).
    public static let classic = SoloRules(dangerSeconds: 2.5, newPieceGrace: 1.5, dropCooldown: 0.5, heroMax: 30,
                                          heroMinTier: 1, bubbleEveryBags: 3, sizeScale: 1, strictImmunity: false,
                                          subjugateMaxTier: 8)

    /// Current solo rules: bigger characters fill the jar sooner and keep the crown rare, the line
    /// is less forgiving, bubbles and heroes come less often.
    public static let standard = SoloRules(dangerSeconds: 2.0, newPieceGrace: 1.25, dropCooldown: 0.5, heroMax: 45,
                                           heroMinTier: 3, bubbleEveryBags: 8, sizeScale: 1.2, strictImmunity: true,
                                           subjugateMaxTier: 5)

    /// The jar solo plays in: the shared jar, only the characters' size differs.
    public var jarConfig: JarConfig { JarConfig(sizeScale: sizeScale) }

    private enum CodingKeys: String, CodingKey {
        case dangerSeconds, newPieceGrace, dropCooldown, heroMax, heroMinTier, bubbleEveryBags, sizeScale,
             strictImmunity, subjugateMaxTier
    }

    /// Fields missing from older data take the current values.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = SoloRules.standard
        dangerSeconds = try c.decodeIfPresent(Double.self, forKey: .dangerSeconds) ?? d.dangerSeconds
        newPieceGrace = try c.decodeIfPresent(Double.self, forKey: .newPieceGrace) ?? d.newPieceGrace
        dropCooldown = try c.decodeIfPresent(Double.self, forKey: .dropCooldown) ?? d.dropCooldown
        heroMax = try c.decodeIfPresent(Int.self, forKey: .heroMax) ?? d.heroMax
        heroMinTier = try c.decodeIfPresent(Int.self, forKey: .heroMinTier) ?? d.heroMinTier
        bubbleEveryBags = try c.decodeIfPresent(Int.self, forKey: .bubbleEveryBags) ?? d.bubbleEveryBags
        sizeScale = try c.decodeIfPresent(Double.self, forKey: .sizeScale) ?? d.sizeScale
        strictImmunity = try c.decodeIfPresent(Bool.self, forKey: .strictImmunity) ?? d.strictImmunity
        subjugateMaxTier = try c.decodeIfPresent(Int.self, forKey: .subjugateMaxTier) ?? d.subjugateMaxTier
    }
}

public struct SoloGame: Sendable, Codable {
    public static let dangerSeconds: Double = SoloRules.standard.dangerSeconds
    public static let newPieceGrace: Double = SoloRules.standard.newPieceGrace
    public static let dropCooldown: Double = SoloRules.standard.dropCooldown

    public let rules: SoloRules
    public private(set) var world: World
    public private(set) var bag: Bag
    public private(set) var score: Int = 0
    public private(set) var drops: Int = 0
    public private(set) var bestChain: Int = 0
    public private(set) var highestTier: Int = 0
    public private(set) var isOver = false
    /// Seconds a body has been above the line (resets after 0.5 s of safety).
    public private(set) var dangerTime: Double = 0
    public private(set) var immunity: Double = 0
    private var safeTime: Double = 0
    private var cooldown: Double = 0
    private var accumulator: Double = 0
    /// Every tier created this game (for the album).
    public private(set) var tiersMade: Set<Int> = []
    /// Hero meter: merges charge it; when full the set's main character can be called.
    public private(set) var heroMeter: Int = 0
    public static let heroMax = SoloRules.standard.heroMax
    public let set: String

    /// `config` defaults to the rules' solo jar (`rules.jarConfig`).
    public init(set: String, seed: UInt64, skills: SkillBook = .standard, config: JarConfig? = nil,
                rules: SoloRules = .standard) {
        self.rules = rules
        world = World(config: config ?? rules.jarConfig, skills: skills, ownerSets: [set])
        bag = Bag(seed: seed, bubbleEveryBags: rules.bubbleEveryBags)
        self.set = set
    }

    private enum CodingKeys: String, CodingKey {
        case rules, world, bag, score, drops, bestChain, highestTier, isOver, dangerTime, immunity, safeTime, cooldown,
             accumulator, tiersMade, heroMeter, set
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        world = try c.decode(World.self, forKey: .world)
        bag = try c.decode(Bag.self, forKey: .bag)
        score = try c.decode(Int.self, forKey: .score)
        drops = try c.decode(Int.self, forKey: .drops)
        bestChain = try c.decode(Int.self, forKey: .bestChain)
        highestTier = try c.decode(Int.self, forKey: .highestTier)
        isOver = try c.decode(Bool.self, forKey: .isOver)
        dangerTime = try c.decode(Double.self, forKey: .dangerTime)
        immunity = try c.decode(Double.self, forKey: .immunity)
        safeTime = try c.decode(Double.self, forKey: .safeTime)
        cooldown = try c.decode(Double.self, forKey: .cooldown)
        accumulator = try c.decode(Double.self, forKey: .accumulator)
        tiersMade = try c.decode(Set<Int>.self, forKey: .tiersMade)
        heroMeter = try c.decode(Int.self, forKey: .heroMeter)
        set = try c.decode(String.self, forKey: .set)
        if let r = try c.decodeIfPresent(SoloRules.self, forKey: .rules) {
            rules = r
        } else {
            // Saved before solo rules existed: the run carries on under the current rules,
            // in the jar (piece size) it was started with.
            rules = .standard
            bag.bubbleEveryBags = rules.bubbleEveryBags
            heroMeter = min(heroMeter, rules.heroMax)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(rules, forKey: .rules)
        try c.encode(world, forKey: .world)
        try c.encode(bag, forKey: .bag)
        try c.encode(score, forKey: .score)
        try c.encode(drops, forKey: .drops)
        try c.encode(bestChain, forKey: .bestChain)
        try c.encode(highestTier, forKey: .highestTier)
        try c.encode(isOver, forKey: .isOver)
        try c.encode(dangerTime, forKey: .dangerTime)
        try c.encode(immunity, forKey: .immunity)
        try c.encode(safeTime, forKey: .safeTime)
        try c.encode(cooldown, forKey: .cooldown)
        try c.encode(accumulator, forKey: .accumulator)
        try c.encode(tiersMade, forKey: .tiersMade)
        try c.encode(heroMeter, forKey: .heroMeter)
        try c.encode(set, forKey: .set)
    }

    public var current: Int { bag.current }
    public var next: Int { bag.next }
    public var canDrop: Bool { !isOver && cooldown <= 0 }
    /// 0...1 for the UI.
    public var dangerProgress: Double { min(dangerTime / rules.dangerSeconds, 1) }

    public var canCallHero: Bool { !isOver && heroMeter >= rules.heroMax }
    public var heroSkill: Skill { SkillBook.standard.heroSkill(set: set) }

    /// Calls the set's main character (solo variant of its skill).
    @discardableResult
    public mutating func callHero() -> [SoloEvent] {
        guard canCallHero else { return [] }
        heroMeter = 0
        world.resetChain()
        let ev = world.triggerHeroSkill(heroSkill, owner: 0)
        var out: [SoloEvent] = [.heroCalled(ev.skill), .world(.skill(ev))]
        apply(skill: ev, into: &out)
        return out
    }

    private mutating func apply(skill s: SkillEvent, into out: inout [SoloEvent]) {
        if s.banked > 0 {
            score += s.banked
            out.append(.scored(points: s.banked, chain: 0, at: s.pos))
        }
        guard s.immunity > 0 else { return }
        if !rules.strictImmunity || s.skill == .snapshot {
            immunity = max(immunity, s.immunity)
            dangerTime = 0
        } else if immunity <= 0 {
            immunity = s.immunity
        }
    }

    /// Solo 讨伐 knocks out at most a `rules.subjugateMaxTier` piece. The world picked the biggest
    /// nearby piece up to tier 8; a bigger pick goes back exactly where it was and the biggest allowed
    /// neighbour is knocked out instead (if any).
    private mutating func capSubjugate(_ s: SkillEvent) -> SkillEvent {
        let cap = rules.subjugateMaxTier
        guard s.removed.contains(where: { $0.tier > cap }) else { return s }
        var bodies = world.bodies
        for r in s.removed {
            // Bodies stay in id order, so the piece gets its old slot back.
            bodies.insert(r, at: bodies.firstIndex { $0.id > r.id } ?? bodies.count)
        }
        var ev = s
        ev.removed = []
        ev.banked = 0
        if let src = world.body(id: s.sourceId) {
            let near = bodies.indices.filter { i in
                let b = bodies[i]
                let rs = b.targetRadius + src.targetRadius + World.reach
                return b.id != src.id && b.tier > 0 && b.tier <= cap && (b.pos - src.pos).lengthSquared <= rs * rs
            }
            if let k = near.max(by: { (bodies[$0].tier, -bodies[$0].id) < (bodies[$1].tier, -bodies[$1].id) }) {
                ev.removed = [bodies[k]]
                ev.banked = bodies[k].value
                bodies.remove(at: k)
            }
        }
        world.replaceBodies(bodies, nextId: world.nextId)
        return ev
    }

    @discardableResult
    public mutating func drop(at x: Double) -> SoloEvent? {
        guard canDrop else { return nil }
        let tier = bag.take()
        let cx = world.config.clampDropX(x, tier: max(tier, 1))
        let id = world.spawn(tier: tier, owner: 0, at: Vec2(cx, world.config.spawnY), velocity: Vec2(0, -60))
        world.resetChain()
        cooldown = rules.dropCooldown
        drops += 1
        return .dropped(id: id, tier: tier, x: cx)
    }

    /// Advances real time; physics runs in fixed 1/120 s steps.
    public mutating func advance(_ dt: Double) -> [SoloEvent] {
        guard !isOver else { return [] }
        var out: [SoloEvent] = []
        accumulator += min(dt, 0.1)
        var steps = 0
        while accumulator >= World.dt && steps < 12 {
            accumulator -= World.dt
            steps += 1
            stepOnce(into: &out)
            if isOver { break }
        }
        return out
    }

    private mutating func stepOnce(into out: inout [SoloEvent]) {
        let events = world.step()
        for var e in events {
            if case .skill(let s) = e, s.skill == .subjugate { e = .skill(capSubjugate(s)) }
            out.append(.world(e))
            switch e {
            case .merged(let m):
                let pts = Tier.value(m.tier) * max(m.chain, 1)
                score += pts
                bestChain = max(bestChain, m.chain)
                highestTier = max(highestTier, m.tier)
                tiersMade.insert(m.tier)
                if m.tier >= rules.heroMinTier {
                    heroMeter = min(rules.heroMax, heroMeter + (m.chain >= 3 ? 2 : 1))
                }
                out.append(.scored(points: pts, chain: m.chain, at: m.pos))
            case .graduated(let pos, _, let value, _, _, let chain):
                let pts = value * max(chain, 1)
                score += pts
                bestChain = max(bestChain, chain)
                out.append(.scored(points: pts, chain: chain, at: pos))
            case .bubblePopped(_, _, let newTier, _, _, let chain):
                let pts = Tier.value(newTier)
                score += pts
                highestTier = max(highestTier, newTier)
                tiersMade.insert(newTier)
                bestChain = max(bestChain, chain)
            case .skill(let s):
                apply(skill: s, into: &out)
            case .impact:
                break
            }
        }
        let dt = World.dt
        cooldown = max(0, cooldown - dt)
        immunity = max(0, immunity - dt)
        let above = !world.bodiesAboveLine(minAge: rules.newPieceGrace).isEmpty
        if above && immunity <= 0 {
            dangerTime += dt
            safeTime = 0
        } else if above && rules.strictImmunity {
            // Immune: the clock is paused, not reset.
            safeTime = 0
        } else {
            safeTime += dt
            if safeTime >= 0.5 { dangerTime = 0 }
        }
        if dangerTime >= rules.dangerSeconds {
            isOver = true
            out.append(.gameOver(score: score))
        }
    }
}
