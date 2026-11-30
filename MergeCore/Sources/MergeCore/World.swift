// A small, deterministic 2D circle physics world specialised for the merge jar.
// Pure Swift: runs on iOS and on Linux (for tests and AI look-ahead).

public struct Body: Equatable, Codable, Sendable {
    public var id: Int
    /// 1...12 for characters, 0 for the rainbow bubble.
    public var tier: Int
    public var owner: Int
    public var pos: Vec2
    public var vel: Vec2 = .zero
    public var angle: Double = 0
    public var angVel: Double = 0
    public var radius: Double
    public var targetRadius: Double
    public var massScale: Double = 1
    public var age: Double = 0
    /// Protected from opponent merges while `world.ply <= shieldUntilPly`.
    public var shieldUntilPly: Int = -1

    public var isBubble: Bool { tier == 0 }
    public var mass: Double { targetRadius * targetRadius * massScale }
    public var top: Double { pos.y + targetRadius }
    public var value: Int { tier == 0 ? 0 : Tier.value(tier) }

    public static let bubbleRadius: Double = 20

    public static func radius(forTier tier: Int) -> Double {
        tier == 0 ? bubbleRadius : Tier.radius(tier)
    }
}

public struct MergeInfo: Equatable, Sendable {
    public var newId: Int
    public var tier: Int
    public var pos: Vec2
    public var chain: Int
    public var owner: Int
    public var consumedIds: [Int]
    public var consumedOwners: [Int]
    /// True if at least one consumed character belonged to someone else.
    public var captured: Bool { consumedOwners.contains { $0 != owner } }
}

public struct SkillEvent: Equatable, Sendable {
    public var skill: Skill
    public var sourceId: Int
    public var owner: Int
    public var pos: Vec2
    /// Characters that changed owner, got a shield, were pushed, etc.
    public var affectedIds: [Int] = []
    /// Characters removed from the jar by the skill.
    public var removed: [Body] = []
    /// Points credited to `owner`.
    public var banked: Int = 0
    public var bonusDrop: Bool = false
    /// Solo only: seconds of danger-line immunity granted.
    public var immunity: Double = 0
}

public enum WorldEvent: Equatable, Sendable {
    case merged(MergeInfo)
    /// Two crowns met and flew away; `value` is credited to `owner`.
    case graduated(pos: Vec2, owner: Int, value: Int, consumedIds: [Int], consumedOwners: [Int], chain: Int)
    /// A rainbow bubble touched a character: it went up one tier and now belongs to `owner`.
    case bubblePopped(bubbleId: Int, targetId: Int, newTier: Int, previousOwner: Int, owner: Int, chain: Int)
    case skill(SkillEvent)
    /// A body hit something hard (for squash/haptics).
    case impact(id: Int, strength: Double)
}

public struct World: Sendable, Codable {
    public static let dt: Double = 1.0 / 120.0
    /// How far "nearby" skills reach beyond touching (jar units).
    public static let reach: Double = 40

    public var config: JarConfig
    public var skills: SkillBook
    /// Character set per owner. One entry = solo play.
    public var ownerSets: [String]
    public private(set) var bodies: [Body] = []
    public var nextId: Int = 1
    public private(set) var time: Double = 0
    /// Owner credited with merges happening now (the player whose turn it is).
    public var mergeOwner: Int = 0
    /// Current turn number (PvP); used for shields.
    public var ply: Int = 0
    public private(set) var chain: Int = 0
    private var lastMergeTime: Double = -100
    /// Seconds all bodies have been nearly still.
    public private(set) var calmTime: Double = 0

    public var isSolo: Bool { ownerSets.count < 2 }

    public init(config: JarConfig = .standard, skills: SkillBook = .standard, ownerSets: [String] = ["A"]) {
        self.config = config
        self.skills = skills
        self.ownerSets = ownerSets
    }

    // MARK: - Bodies

    @discardableResult
    public mutating func spawn(tier: Int, owner: Int, at pos: Vec2, velocity: Vec2 = .zero) -> Int {
        let r = config.radius(tier)
        let b = Body(id: nextId, tier: tier, owner: owner, pos: pos, vel: velocity, radius: r, targetRadius: r)
        nextId += 1
        bodies.append(b)
        calmTime = 0
        return b.id
    }

    public func body(id: Int) -> Body? { bodies.first { $0.id == id } }

    public mutating func replaceBodies(_ newBodies: [Body], nextId: Int) {
        bodies = newBodies
        self.nextId = max(nextId, (newBodies.map(\.id).max() ?? 0) + 1)
        calmTime = 0
    }

    public mutating func resetChain() {
        chain = 0
        lastMergeTime = -100
    }

    public func boardValue(owner: Int) -> Int {
        bodies.reduce(0) { $0 + ($1.owner == owner ? $1.value : 0) }
    }

    /// Bodies whose body circle pokes above the danger line.
    public func bodiesAboveLine(minAge: Double = 0) -> [Body] {
        bodies.filter { $0.top > config.dangerLineY && $0.age >= minAge }
    }

    /// Removes bodies above the danger line and returns them.
    public mutating func removeOverflow() -> [Body] {
        let over = bodies.filter { $0.top > config.dangerLineY }
        if !over.isEmpty {
            bodies.removeAll { $0.top > config.dangerLineY }
            calmTime = 0
        }
        return over
    }

    public var isSettled: Bool { calmTime >= 0.3 }

    // MARK: - Simulation

    /// Advances one fixed step of 1/120 s.
    public mutating func step() -> [WorldEvent] {
        var events: [WorldEvent] = []
        let n = config.substeps
        let h = World.dt / Double(n)
        let preVel = bodies.map(\.vel)
        for _ in 0..<n { substep(h) }
        time += World.dt

        var maxSpeed = 0.0
        var growing = false
        for i in bodies.indices {
            bodies[i].age += World.dt
            let s = bodies[i].vel.length + abs(bodies[i].angVel) * bodies[i].radius * 0.3
            maxSpeed = max(maxSpeed, s)
            if bodies[i].radius < bodies[i].targetRadius - 0.01 { growing = true }
            if i < preVel.count {
                let dv = (bodies[i].vel - preVel[i]).length
                if dv > 260 && bodies[i].age > 0.05 {
                    events.append(.impact(id: bodies[i].id, strength: min(dv / 900, 1)))
                }
            }
        }
        if maxSpeed < 7 && !growing { calmTime += World.dt } else { calmTime = 0 }

        resolveMerges(into: &events)
        return events
    }

    private mutating func substep(_ h: Double) {
        let g = config.gravity
        let count = bodies.count
        // Integrate velocity, grow newborn bodies.
        for i in 0..<count {
            bodies[i].vel.y -= g * h
            if bodies[i].radius < bodies[i].targetRadius {
                let rate = bodies[i].targetRadius * 0.4 / 0.12
                bodies[i].radius = min(bodies[i].targetRadius, bodies[i].radius + rate * h)
            }
        }

        // Broad + narrow phase with speculative margin, so resting contacts are
        // found even when bodies are exactly touching.
        var contacts: [Contact] = []
        contacts.reserveCapacity(count * 3)
        let width = config.width
        for i in 0..<count {
            let a = bodies[i]
            let ma = 1.0 + a.vel.length * h * 1.5
            // walls (b = -1 left, -2 right, -3 floor); n points from the body into the wall
            let gl = a.pos.x - a.radius
            if gl < ma { contacts.append(Contact(a: i, b: -1, n: Vec2(-1, 0), gap: gl)) }
            let gr = width - (a.pos.x + a.radius)
            if gr < ma { contacts.append(Contact(a: i, b: -2, n: Vec2(1, 0), gap: gr)) }
            let gf = a.pos.y - a.radius
            if gf < ma { contacts.append(Contact(a: i, b: -3, n: Vec2(0, -1), gap: gf)) }
            var j = i + 1
            while j < count {
                let b = bodies[j]
                let margin = ma + b.vel.length * h * 1.5
                let rs = a.radius + b.radius + margin
                let dx = b.pos.x - a.pos.x
                if abs(dx) < rs {
                    let dy = b.pos.y - a.pos.y
                    if abs(dy) < rs {
                        let d2 = dx * dx + dy * dy
                        if d2 < rs * rs {
                            let d = d2.squareRoot()
                            let nrm = d > 1e-9 ? Vec2(dx / d, dy / d) : Vec2(0, 1)
                            contacts.append(Contact(a: i, b: j, n: nrm, gap: d - a.radius - b.radius))
                        }
                    }
                }
                j += 1
            }
        }

        // Velocity solver (sequential impulses with accumulated clamping).
        let e = config.restitution
        let mu = config.friction
        let invH = 1 / h
        var invMass = [Double](repeating: 0, count: count)
        for i in 0..<count { invMass[i] = 1 / bodies[i].mass }
        for k in contacts.indices {
            let c = contacts[k]
            let vn = relativeVelocity(c).dot(c.n)
            // Restitution only for real, fast impacts; speculative contacts may close their gap.
            contacts[k].bias = (c.gap <= 0.05 && vn < -90) ? -e * vn : 0
            contacts[k].allow = c.gap > 0 ? c.gap * invH : 0
        }
        for _ in 0..<config.velocityIterations {
            for k in contacts.indices {
                let c = contacts[k]
                let ia = invMass[c.a]
                let ib = c.b >= 0 ? invMass[c.b] : 0
                let ra = bodies[c.a].radius
                let rb = c.b >= 0 ? bodies[c.b].radius : 0
                // normal: keep vn >= bias - allow  (vn < 0 means approaching)
                let vn = relativeVelocity(c).dot(c.n)
                let kn = ia + ib
                var jn = -(vn - c.bias + c.allow) / kn
                let oldN = contacts[k].accN
                contacts[k].accN = max(oldN + jn, 0)
                jn = contacts[k].accN - oldN
                if jn != 0 { applyImpulse(c, c.n * jn, ra: ra, rb: rb, ia: ia, ib: ib) }
                // friction only on touching contacts (circle inertia I = m r^2 / 2)
                if c.gap > 0.5 { continue }
                let t = Vec2(-c.n.y, c.n.x)
                let vt = relativeVelocity(c).dot(t)
                let kt = 3 * ia + 3 * ib
                var jt = -vt / kt
                let maxF = mu * contacts[k].accN
                let oldT = contacts[k].accT
                contacts[k].accT = min(max(oldT + jt, -maxF), maxF)
                jt = contacts[k].accT - oldT
                if jt != 0 { applyImpulse(c, t * jt, ra: ra, rb: rb, ia: ia, ib: ib) }
            }
        }

        // Integrate positions.
        for i in 0..<count {
            bodies[i].pos += bodies[i].vel * h
            bodies[i].angle += bodies[i].angVel * h
            bodies[i].angVel *= max(0, 1 - 1.2 * h)
            bodies[i].vel = bodies[i].vel * max(0, 1 - 0.05 * h)
        }

        // Position correction to remove remaining overlap.
        for _ in 0..<config.positionIterations {
            for i in 0..<count {
                let r = bodies[i].radius
                if bodies[i].pos.x < r { bodies[i].pos.x = r }
                if bodies[i].pos.x > config.width - r { bodies[i].pos.x = config.width - r }
                if bodies[i].pos.y < r { bodies[i].pos.y = r }
            }
            for k in contacts.indices where contacts[k].b >= 0 {
                let i = contacts[k].a, j = contacts[k].b
                let dx = bodies[j].pos.x - bodies[i].pos.x
                let dy = bodies[j].pos.y - bodies[i].pos.y
                let rs = bodies[i].radius + bodies[j].radius
                let d2 = dx * dx + dy * dy
                if d2 >= rs * rs { continue }
                let d = max(d2.squareRoot(), 1e-6)
                let pen = rs - d - 0.2
                if pen <= 0 { continue }
                let nrm = Vec2(dx / d, dy / d)
                let wa = invMass[i], wb = invMass[j]
                let corr = pen * 0.8 / (wa + wb)
                bodies[i].pos -= nrm * (corr * wa)
                bodies[j].pos += nrm * (corr * wb)
            }
        }
    }

    private struct Contact {
        var a: Int
        var b: Int
        var n: Vec2   // from a towards b (or into the wall)
        var gap: Double  // > 0 separated, < 0 overlapping
        var accN: Double = 0
        var accT: Double = 0
        var bias: Double = 0
        var allow: Double = 0
        init(a: Int, b: Int, n: Vec2, gap: Double) {
            self.a = a
            self.b = b
            self.n = n
            self.gap = gap
        }
    }

    /// Velocity of b's contact point minus a's contact point.
    @inline(__always)
    private func relativeVelocity(_ c: Contact) -> Vec2 {
        let A = bodies[c.a]
        // contact point offsets: a at +n*ra, b at -n*rb
        let raV = Vec2(-A.angVel * (c.n.y * A.radius), A.angVel * (c.n.x * A.radius))
        let va = A.vel + raV
        if c.b < 0 { return va * -1 }
        let B = bodies[c.b]
        let rbV = Vec2(-B.angVel * (-c.n.y * B.radius), B.angVel * (-c.n.x * B.radius))
        return B.vel + rbV - va
    }

    /// Applies impulse `p` to b (along +n) and -p to a.
    @inline(__always)
    private mutating func applyImpulse(_ c: Contact, _ p: Vec2, ra: Double, rb: Double, ia: Double, ib: Double) {
        // a: offset +n*ra, receives -p
        bodies[c.a].vel -= p * ia
        let crossA = (c.n.x * ra) * (-p.y) - (c.n.y * ra) * (-p.x)
        bodies[c.a].angVel += crossA * ia * 2 / (ra * ra)
        if c.b >= 0 {
            bodies[c.b].vel += p * ib
            let crossB = (-c.n.x * rb) * p.y - (-c.n.y * rb) * p.x
            bodies[c.b].angVel += crossB * ib * 2 / (rb * rb)
        }
    }

    // MARK: - Merging

    private func isProtected(_ b: Body) -> Bool {
        b.owner != mergeOwner && b.shieldUntilPly >= ply
    }

    private mutating func bumpChain() -> Int {
        if time - lastMergeTime <= 1.0 { chain += 1 } else { chain = 1 }
        lastMergeTime = time
        return chain
    }

    private mutating func resolveMerges(into events: inout [WorldEvent]) {
        struct Candidate { var i: Int; var j: Int; var y: Double }
        var cands: [Candidate] = []
        let count = bodies.count
        for i in 0..<count {
            let a = bodies[i]
            if a.age < World.dt * 0.5 { continue }
            for j in (i + 1)..<max(count, i + 1) {
                let b = bodies[j]
                if b.age < World.dt * 0.5 { continue }
                let sameTier = a.tier == b.tier && a.tier > 0
                // A bubble cannot upgrade a king (tier 12): it just rests on it.
                let bubble = (a.isBubble) != (b.isBubble) && max(a.tier, b.tier) < Tier.count
                guard sameTier || bubble else { continue }
                let dx = b.pos.x - a.pos.x, dy = b.pos.y - a.pos.y
                let rs = a.radius + b.radius + 1.0
                guard dx * dx + dy * dy <= rs * rs else { continue }
                if isProtected(a) || isProtected(b) { continue }
                cands.append(Candidate(i: i, j: j, y: (a.pos.y + b.pos.y) * 0.5))
            }
        }
        guard !cands.isEmpty else { return }
        cands.sort { $0.y < $1.y }

        var consumed = Set<Int>()   // body ids
        var births: [Int] = []      // ids born this step (for skills)
        var toRemove = Set<Int>()
        var newBodies: [Body] = []
        var upgrades: [Int: (tier: Int, owner: Int)] = [:]

        for c in cands {
            let a = bodies[c.i], b = bodies[c.j]
            if consumed.contains(a.id) || consumed.contains(b.id) { continue }
            consumed.insert(a.id)
            consumed.insert(b.id)
            if a.isBubble || b.isBubble {
                let bubble = a.isBubble ? a : b
                let target = a.isBubble ? b : a
                toRemove.insert(bubble.id)
                let newTier = min(target.tier + 1, Tier.count)
                upgrades[target.id] = (newTier, mergeOwner)
                let ch = bumpChain()
                events.append(.bubblePopped(bubbleId: bubble.id, targetId: target.id, newTier: newTier,
                                            previousOwner: target.owner, owner: mergeOwner, chain: ch))
                if newTier != target.tier { births.append(target.id) }
                continue
            }
            toRemove.insert(a.id)
            toRemove.insert(b.id)
            let mid = (a.pos + b.pos) * 0.5
            let ch = bumpChain()
            if a.tier == Tier.count {
                events.append(.graduated(pos: mid, owner: mergeOwner, value: a.value + b.value,
                                         consumedIds: [a.id, b.id], consumedOwners: [a.owner, b.owner], chain: ch))
                continue
            }
            let tier = a.tier + 1
            let target = config.radius(tier)
            let nb = Body(id: nextId, tier: tier, owner: mergeOwner, pos: mid,
                          vel: (a.vel + b.vel) * 0.5, radius: target * 0.6, targetRadius: target)
            nextId += 1
            newBodies.append(nb)
            births.append(nb.id)
            events.append(.merged(MergeInfo(newId: nb.id, tier: tier, pos: mid, chain: ch, owner: mergeOwner,
                                            consumedIds: [a.id, b.id], consumedOwners: [a.owner, b.owner])))
        }

        bodies.removeAll { toRemove.contains($0.id) }
        for k in bodies.indices {
            if let up = upgrades[bodies[k].id] {
                bodies[k].tier = up.tier
                bodies[k].owner = up.owner
                bodies[k].targetRadius = config.radius(up.tier)
                bodies[k].massScale = 1
                bodies[k].shieldUntilPly = -1
            }
        }
        bodies.append(contentsOf: newBodies)
        calmTime = 0

        for id in births {
            guard let b = body(id: id), b.tier > 0, b.owner < ownerSets.count else { continue }
            if let skill = skills.skill(set: ownerSets[b.owner], tier: b.tier) {
                let ev = applySkill(skill, sourceId: id)
                events.append(.skill(ev))
            }
        }
    }

    // MARK: - Skills

    private func index(of id: Int) -> Int? { bodies.firstIndex { $0.id == id } }

    private func touching(_ a: Body, _ b: Body, slack: Double) -> Bool {
        let rs = a.targetRadius + b.targetRadius + slack
        return (a.pos - b.pos).lengthSquared <= rs * rs
    }

    private mutating func applySkill(_ skill: Skill, sourceId: Int) -> SkillEvent {
        guard let si = index(of: sourceId) else {
            return SkillEvent(skill: skill, sourceId: sourceId, owner: mergeOwner, pos: .zero)
        }
        return applySkill(skill, source: bodies[si])
    }

    /// Fires a skill without a source body (the main character's "hero" entrance).
    /// The effect is centred at the top of the jar.
    public mutating func triggerHeroSkill(_ skill: Skill, owner: Int) -> SkillEvent {
        mergeOwner = owner
        let virtual = Body(id: -1, tier: Tier.count, owner: owner,
                           pos: Vec2(config.width / 2, config.dangerLineY), radius: 0, targetRadius: 0)
        return applySkill(skill, source: virtual)
    }

    private mutating func applySkill(_ skill: Skill, source src: Body) -> SkillEvent {
        let sourceId = src.id
        var ev = SkillEvent(skill: skill, sourceId: sourceId, owner: src.owner, pos: src.pos)
        let solo = isSolo
        func isOpponentTarget(_ b: Body) -> Bool {
            b.id != src.id && b.tier > 0 && (solo || (b.owner != src.owner && !isProtected(b)))
        }

        switch skill {
        case .guardian:
            if solo {
                ev.immunity = 6
            } else {
                for k in bodies.indices where bodies[k].owner == src.owner && bodies[k].tier > 0 {
                    if bodies[k].id == src.id || touching(bodies[k], src, slack: World.reach) {
                        bodies[k].shieldUntilPly = ply + 1
                        ev.affectedIds.append(bodies[k].id)
                    }
                }
            }

        case .spotlight:
            let maxTier = solo ? 4 : 6
            let pick = bodies.filter { isOpponentTarget($0) && $0.tier <= maxTier && ($0.pos - src.pos).length <= 220 }
                .min { ($0.pos - src.pos).lengthSquared < ($1.pos - src.pos).lengthSquared }
            if let p = pick, let k = index(of: p.id) {
                if solo {
                    ev.removed.append(bodies[k])
                    ev.banked = p.value * 2
                    bodies.remove(at: k)
                } else {
                    bodies[k].owner = src.owner
                    bodies[k].shieldUntilPly = -1
                    ev.affectedIds.append(p.id)
                }
            }

        case .courage:
            if solo {
                let small = bodies.filter { $0.tier > 0 && $0.tier <= 3 && $0.id != src.id }
                ev.removed = small
                ev.banked = small.reduce(0) { $0 + $1.value } * 2
                let ids = Set(small.map(\.id))
                bodies.removeAll { ids.contains($0.id) }
            } else {
                for k in bodies.indices where isOpponentTarget(bodies[k]) && bodies[k].tier <= 3 {
                    bodies[k].owner = src.owner
                    bodies[k].shieldUntilPly = -1
                    ev.affectedIds.append(bodies[k].id)
                }
            }

        case .armor:
            if let si = index(of: src.id) { bodies[si].massScale = 3 }

        case .subjugate:
            let pick = bodies.filter { isOpponentTarget($0) && $0.tier <= 8 && touching($0, src, slack: World.reach) }
                .max { ($0.tier, -$0.id) < ($1.tier, -$1.id) }
            if let p = pick, let k = index(of: p.id) {
                ev.removed.append(bodies[k])
                ev.banked = p.value
                bodies.remove(at: k)
            }

        case .bigJump:
            for k in bodies.indices {
                let id = bodies[k].id
                bodies[k].vel.y += 620 + Double(id % 5) * 45
                bodies[k].vel.x += Double(id % 3 - 1) * 140
                ev.affectedIds.append(id)
            }

        case .matchmaker:
            var best: (Int, Int, Double)? = nil
            let chars = bodies.filter { $0.tier > 0 && $0.tier < Tier.count }
            for x in 0..<chars.count {
                for y in (x + 1)..<max(chars.count, x + 1) where chars[x].tier == chars[y].tier {
                    if !solo && (isProtected(chars[x]) || isProtected(chars[y])) { continue }
                    let d = (chars[x].pos - chars[y].pos).length - chars[x].targetRadius - chars[y].targetRadius
                    if best == nil || d < best!.2 { best = (chars[x].id, chars[y].id, d) }
                }
            }
            if let (ida, idb, _) = best, let ka = index(of: ida), let kb = index(of: idb) {
                let dir = bodies[kb].pos - bodies[ka].pos
                let len = max(dir.length, 1)
                let u = dir * (1 / len)
                bodies[ka].vel = u * 460 + Vec2(0, 90)
                bodies[kb].vel = u * -460 + Vec2(0, 90)
                ev.affectedIds = [ida, idb]
            }

        case .feast:
            let food = bodies.filter { $0.id != src.id && $0.tier > 0 && $0.tier <= 2 && touching($0, src, slack: World.reach)
                && (solo || $0.owner == src.owner || !isProtected($0)) }
            ev.removed = food
            ev.banked = food.reduce(0) { $0 + $1.value } * 2
            let ids = Set(food.map(\.id))
            bodies.removeAll { ids.contains($0.id) }

        case .snapshot:
            if solo { ev.immunity = 8 } else { ev.bonusDrop = true }
        }
        calmTime = 0
        return ev
    }
}
