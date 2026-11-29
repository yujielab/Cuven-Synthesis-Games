// Solo "经典" mode: drop until the jar overflows; chains multiply points.

public enum SoloEvent: Equatable, Sendable {
    case world(WorldEvent)
    case scored(points: Int, chain: Int, at: Vec2)
    case dropped(id: Int, tier: Int, x: Double)
    case heroCalled(Skill)
    case gameOver(score: Int)
}

public struct SoloGame: Sendable, Codable {
    public static let dangerSeconds: Double = 2.5
    public static let newPieceGrace: Double = 1.5
    public static let dropCooldown: Double = 0.5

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
    public static let heroMax = 30
    public let set: String

    public init(set: String, seed: UInt64, skills: SkillBook = .standard, config: JarConfig = .standard) {
        world = World(config: config, skills: skills, ownerSets: [set])
        bag = Bag(seed: seed, bubbleEveryBags: 3)
        self.set = set
    }

    public var current: Int { bag.current }
    public var next: Int { bag.next }
    public var canDrop: Bool { !isOver && cooldown <= 0 }
    /// 0...1 for the UI.
    public var dangerProgress: Double { min(dangerTime / SoloGame.dangerSeconds, 1) }

    public var canCallHero: Bool { !isOver && heroMeter >= SoloGame.heroMax }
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
        if s.immunity > 0 {
            immunity = max(immunity, s.immunity)
            dangerTime = 0
        }
    }

    @discardableResult
    public mutating func drop(at x: Double) -> SoloEvent? {
        guard canDrop else { return nil }
        let tier = bag.take()
        let cx = world.config.clampDropX(x, tier: max(tier, 1))
        let id = world.spawn(tier: tier, owner: 0, at: Vec2(cx, world.config.spawnY), velocity: Vec2(0, -60))
        world.resetChain()
        cooldown = SoloGame.dropCooldown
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
        for e in events {
            out.append(.world(e))
            switch e {
            case .merged(let m):
                let pts = Tier.value(m.tier) * max(m.chain, 1)
                score += pts
                bestChain = max(bestChain, m.chain)
                highestTier = max(highestTier, m.tier)
                tiersMade.insert(m.tier)
                heroMeter = min(SoloGame.heroMax, heroMeter + (m.chain >= 3 ? 2 : 1))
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
        if !world.bodiesAboveLine(minAge: SoloGame.newPieceGrace).isEmpty && immunity <= 0 {
            dangerTime += dt
            safeTime = 0
        } else {
            safeTime += dt
            if safeTime >= 0.5 { dangerTime = 0 }
        }
        if dangerTime >= SoloGame.dangerSeconds {
            isOver = true
            out.append(.gameOver(score: score))
        }
    }
}
