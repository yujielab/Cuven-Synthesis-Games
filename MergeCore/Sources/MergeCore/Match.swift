// Versus "合成占领": two players take turns dropping into one shared jar.
// 1. Take turns, one drop each.
// 2. Every merge during your turn belongs to you.
// 3. After 30 drops each, the higher score wins. Characters pushed over the
//    top line are removed and their value goes to the opponent.
// Hero meter (主角救场): losing characters charges your meter; when full you may
// call your set's main character at the start of your turn.

public struct MatchSetup: Codable, Sendable, Equatable {
    public var seed: UInt32
    public var firstSeat: Int
    /// Character set per seat.
    public var sets: [String]
    public var names: [String]
    public var turnsEach: Int
    public var turnSeconds: Int
    public var skillsEnabled: Bool
    public var bubbleEveryBags: Int
    public var escalate: Bool
    public var heroEnabled: Bool
    /// Character size relative to the jar (see JarConfig.sizeScale).
    public var sizeScale: Double

    public init(seed: UInt32, firstSeat: Int = 0, sets: [String], names: [String] = ["我", "对手"],
                turnsEach: Int = 30, turnSeconds: Int = 12, skillsEnabled: Bool = true, bubbleEveryBags: Int = 2,
                escalate: Bool = true, heroEnabled: Bool = true, sizeScale: Double = MatchSetup.defaultSizeScale) {
        self.seed = seed
        self.firstSeat = firstSeat
        self.sets = sets
        self.names = names
        self.turnsEach = turnsEach
        self.turnSeconds = turnSeconds
        self.skillsEnabled = skillsEnabled
        self.bubbleEveryBags = bubbleEveryBags
        self.escalate = escalate
        self.heroEnabled = heroEnabled
        self.sizeScale = sizeScale
    }

    public static let defaultSizeScale: Double = 1.3

    private enum CodingKeys: String, CodingKey {
        case seed, firstSeat, sets, names, turnsEach, turnSeconds, skillsEnabled, bubbleEveryBags, escalate, heroEnabled,
             sizeScale
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        seed = try c.decode(UInt32.self, forKey: .seed)
        firstSeat = try c.decode(Int.self, forKey: .firstSeat)
        sets = try c.decode([String].self, forKey: .sets)
        names = try c.decodeIfPresent([String].self, forKey: .names) ?? ["", ""]
        turnsEach = try c.decodeIfPresent(Int.self, forKey: .turnsEach) ?? 30
        turnSeconds = try c.decodeIfPresent(Int.self, forKey: .turnSeconds) ?? 12
        skillsEnabled = try c.decodeIfPresent(Bool.self, forKey: .skillsEnabled) ?? true
        bubbleEveryBags = try c.decodeIfPresent(Int.self, forKey: .bubbleEveryBags) ?? 2
        escalate = try c.decodeIfPresent(Bool.self, forKey: .escalate) ?? true
        heroEnabled = try c.decodeIfPresent(Bool.self, forKey: .heroEnabled) ?? true
        sizeScale = try c.decodeIfPresent(Double.self, forKey: .sizeScale) ?? MatchSetup.defaultSizeScale
    }
}

public enum MatchPhase: String, Codable, Sendable, Equatable {
    /// Waiting for the current seat to drop (or call its hero).
    case aiming
    /// A drop is resolving.
    case simulating
    /// The hero's effect is resolving; the same seat drops afterwards.
    case heroing
    case finished
}

public enum MatchEvent: Equatable, Sendable {
    case world(WorldEvent)
    case dropped(seat: Int, id: Int, tier: Int, x: Double, bonus: Bool)
    /// Bodies pushed over the line; their value went to the other seat.
    case overflow([Body])
    case turnEnded(ply: Int, nextSeat: Int, bonusDrop: Bool)
    case heroCalled(seat: Int, skill: Skill)
    case heroMeter(seat: Int, value: Int)
    case finished(winner: Int?)
}

/// Everything needed to rebuild a match after a completed turn.
public struct MatchSnapshot: Codable, Sendable, Equatable {
    public var ply: Int
    public var currentSeat: Int
    public var regularTurns: [Int]
    public var banks: [Int]
    public var bags: [Bag]
    public var bodies: [Body]
    public var nextId: Int
    public var finished: Bool
    public var bonusPending: Bool
    public var heroMeter: [Int]
    public var heroUsed: [Int]
}

public struct Match: Sendable {
    public static let settleCap: Double = 6.0
    public static let heroMax = 12

    public let setup: MatchSetup
    public private(set) var world: World
    public private(set) var bags: [Bag]
    public private(set) var banks: [Int] = [0, 0]
    /// Total drops made so far (including bonus drops).
    public private(set) var ply: Int = 0
    public private(set) var regularTurns: [Int] = [0, 0]
    public private(set) var currentSeat: Int
    public private(set) var phase: MatchPhase = .aiming
    public private(set) var bonusPending = false
    /// The drop being simulated is a bonus drop.
    public private(set) var isBonusDrop = false
    /// Hero meter per seat (0...heroMax) and how many times each seat called its hero.
    public private(set) var heroMeter: [Int] = [0, 0]
    public private(set) var heroUsed: [Int] = [0, 0]
    /// The hero's 拍立得 was just called: the drop after the hero is a regular turn, and the
    /// bonus drop comes right after it.
    private var heroBonus = false
    private var simTime: Double = 0
    private var overflowPasses = 0
    private var accumulator: Double = 0

    public init(setup: MatchSetup, skills: SkillBook = .standard, config: JarConfig? = nil) {
        self.setup = setup
        let config = config ?? JarConfig(sizeScale: setup.sizeScale)
        world = World(config: config, skills: setup.skillsEnabled ? skills : .none, ownerSets: setup.sets)
        let s = UInt64(setup.seed)
        bags = [Bag(seed: s &* 2 &+ 1, bubbleEveryBags: setup.bubbleEveryBags, escalate: setup.escalate),
                Bag(seed: s &* 2 &+ 2, bubbleEveryBags: setup.bubbleEveryBags, escalate: setup.escalate)]
        currentSeat = setup.firstSeat
    }

    public var totalTurns: Int { setup.turnsEach * 2 }
    public func turnsLeft(seat: Int) -> Int { max(0, setup.turnsEach - regularTurns[seat]) }

    public func score(seat: Int) -> Int { world.boardValue(owner: seat) + banks[seat] }
    public var scores: [Int] { [score(seat: 0), score(seat: 1)] }

    public var winner: Int? {
        let s = scores
        if s[0] == s[1] { return nil }
        return s[0] > s[1] ? 0 : 1
    }

    public func currentPiece(seat: Int) -> Int { bags[seat].current }
    public func nextPiece(seat: Int) -> Int { bags[seat].next }

    // MARK: - Turn flow

    /// The current seat drops its piece at `x`. With `useNext` it drops the
    /// "next" piece instead and keeps the current one for later.
    @discardableResult
    public mutating func drop(x: Double, useNext: Bool = false) -> MatchEvent? {
        guard phase == .aiming else { return nil }
        let seat = currentSeat
        if useNext { bags[seat].swapCurrentAndNext() }
        let tier = bags[seat].take()
        let cx = world.config.clampDropX(x, tier: max(tier, 1))
        world.mergeOwner = seat
        world.ply = ply
        world.resetChain()
        let id = world.spawn(tier: tier, owner: seat, at: Vec2(cx, world.config.spawnY), velocity: Vec2(0, -60))
        isBonusDrop = bonusPending
        bonusPending = heroBonus
        heroBonus = false
        if !isBonusDrop { regularTurns[seat] += 1 }
        phase = .simulating
        simTime = 0
        overflowPasses = 0
        return .dropped(seat: seat, id: id, tier: tier, x: cx, bonus: isBonusDrop)
    }

    /// Advances real time (used by the renderer).
    public mutating func advance(_ dt: Double) -> [MatchEvent] {
        guard isResolving else { accumulator = 0; return [] }
        var out: [MatchEvent] = []
        accumulator += min(dt, 0.1)
        var steps = 0
        while accumulator >= World.dt && steps < 12 && isResolving {
            accumulator -= World.dt
            steps += 1
            out.append(contentsOf: step())
        }
        return out
    }

    public var isResolving: Bool { phase == .simulating || phase == .heroing }

    /// One fixed physics step. Ends the turn once everything has settled.
    public mutating func step() -> [MatchEvent] {
        guard isResolving else { return [] }
        var out: [MatchEvent] = []
        let before = heroMeter
        for e in world.step() {
            out.append(.world(e))
            account(e)
        }
        simTime += World.dt
        if world.isSettled || simTime >= Match.settleCap {
            let removed = world.removeOverflow()
            if !removed.isEmpty {
                for b in removed {
                    banks[Seat.other(b.owner)] += b.value
                    charge(b.owner, by: 2)
                }
                out.append(.overflow(removed))
                overflowPasses += 1
                if overflowPasses < 3 {
                    simTime = min(simTime, Match.settleCap - 2)
                    appendMeterEvents(before, into: &out)
                    return out
                }
            }
            appendMeterEvents(before, into: &out)
            if phase == .heroing {
                settleBodies()
                phase = .aiming
                return out
            }
            out.append(contentsOf: endTurn())
            return out
        }
        appendMeterEvents(before, into: &out)
        return out
    }

    private mutating func appendMeterEvents(_ before: [Int], into out: inout [MatchEvent]) {
        for seat in 0..<2 where heroMeter[seat] != before[seat] {
            out.append(.heroMeter(seat: seat, value: heroMeter[seat]))
        }
    }

    /// Score bookkeeping + hero meter charging for one world event.
    private mutating func account(_ e: WorldEvent) {
        switch e {
        case .merged(let m):
            for (k, owner) in m.consumedOwners.enumerated() where owner != m.owner {
                _ = k
                charge(owner, by: m.tier - 1 >= 5 ? 2 : 1)
            }
        case .bubblePopped(_, _, let newTier, let prev, let owner, _):
            if prev != owner { charge(prev, by: newTier - 1 >= 5 ? 2 : 1) }
        case .graduated(_, let owner, let value, _, let consumedOwners, _):
            banks[owner] += value
            for o in consumedOwners where o != owner { charge(o, by: 3) }
        case .skill(let s):
            if s.banked > 0 { banks[s.owner] += s.banked }
            if s.bonusDrop { bonusPending = true }
            let victim = Seat.other(s.owner)
            switch s.skill {
            case .spotlight, .courage:
                charge(victim, by: s.affectedIds.count)
            case .subjugate, .feast:
                charge(victim, by: s.removed.filter { $0.owner == victim }.count * 2)
            default:
                break
            }
        case .impact:
            break
        }
    }

    private mutating func charge(_ seat: Int, by amount: Int) {
        guard setup.heroEnabled, amount > 0, seat >= 0, seat < 2 else { return }
        heroMeter[seat] = min(Match.heroMax, heroMeter[seat] + amount)
    }

    // MARK: - Hero

    public func canCallHero(seat: Int) -> Bool {
        setup.heroEnabled && phase == .aiming && seat == currentSeat && heroMeter[seat] >= Match.heroMax
    }

    public func heroSkill(seat: Int) -> Skill {
        world.skills.entries.isEmpty ? SkillBook.standard.heroSkill(set: setup.sets[seat])
            : world.skills.heroSkill(set: setup.sets[seat])
    }

    /// The current seat calls its main character. The effect resolves, then the
    /// same seat still makes its normal drop.
    @discardableResult
    public mutating func callHero() -> [MatchEvent] {
        let seat = currentSeat
        guard canCallHero(seat: seat) else { return [] }
        heroMeter[seat] = 0
        heroUsed[seat] += 1
        world.ply = ply
        world.resetChain()
        let skill = heroSkill(seat: seat)
        let ev = world.triggerHeroSkill(skill, owner: seat)
        account(.skill(ev))
        if ev.bonusDrop {
            // Not this (normal) drop: the extra one follows it.
            bonusPending = false
            heroBonus = true
        }
        phase = .heroing
        simTime = 0
        overflowPasses = 0
        return [.heroCalled(seat: seat, skill: skill), .world(.skill(ev)), .heroMeter(seat: seat, value: 0)]
    }

    /// Strips velocities so both devices continue from an identical, calm state.
    private mutating func settleBodies() {
        var calm = world.bodies
        for k in calm.indices {
            calm[k].vel = .zero
            calm[k].angVel = 0
            calm[k].radius = calm[k].targetRadius
        }
        world.replaceBodies(calm, nextId: world.nextId)
    }

    private mutating func endTurn() -> [MatchEvent] {
        ply += 1
        let bonus = bonusPending
        if !bonus {
            // Never hand the turn to a seat that has used all its turns while this one still has some.
            let other = Seat.other(currentSeat)
            if regularTurns[other] < setup.turnsEach || regularTurns[currentSeat] >= setup.turnsEach { currentSeat = other }
        }
        let done = regularTurns[0] >= setup.turnsEach && regularTurns[1] >= setup.turnsEach && !bonus
        settleBodies()
        if done {
            phase = .finished
            return [.turnEnded(ply: ply, nextSeat: currentSeat, bonusDrop: false), .finished(winner: winner)]
        }
        phase = .aiming
        return [.turnEnded(ply: ply, nextSeat: currentSeat, bonusDrop: bonus)]
    }

    /// Runs the current simulation to the end of the turn without rendering.
    public mutating func simulateToTurnEnd(maxSteps: Int = 2000) -> [MatchEvent] {
        var out: [MatchEvent] = []
        var n = 0
        while isResolving && n < maxSteps {
            out.append(contentsOf: step())
            n += 1
        }
        return out
    }

    /// Ends the match early (forfeit / disconnect).
    public mutating func forceFinish() {
        phase = .finished
    }

    // MARK: - Snapshots

    public func snapshot() -> MatchSnapshot {
        MatchSnapshot(ply: ply, currentSeat: currentSeat, regularTurns: regularTurns, banks: banks, bags: bags,
                      bodies: world.bodies, nextId: world.nextId, finished: phase == .finished,
                      bonusPending: bonusPending, heroMeter: heroMeter, heroUsed: heroUsed)
    }

    /// Adopts an authoritative snapshot (taken after a completed turn).
    public mutating func apply(_ s: MatchSnapshot) {
        ply = s.ply
        currentSeat = s.currentSeat
        regularTurns = s.regularTurns
        banks = s.banks
        bags = s.bags
        bonusPending = s.bonusPending
        heroBonus = false
        heroMeter = s.heroMeter
        heroUsed = s.heroUsed
        world.replaceBodies(s.bodies, nextId: s.nextId)
        phase = s.finished ? .finished : .aiming
        accumulator = 0
    }
}
