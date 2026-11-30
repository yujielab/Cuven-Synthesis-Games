// Computer opponent for versus mode. It simulates candidate drops with the same
// physics and rules, so it understands chains, captures, skills and overflow.
//
// Search (认真 / 魔王):
// 1. Every drop the AI could make (both visible pieces; an even spread of positions
//    plus positions aimed straight at same-tier characters) is simulated exactly.
// 2. The best few per piece are checked against the opponent's strongest answers
//    (either of its visible pieces, aimed at our characters, or after calling its
//    hero), with alpha cut-offs and "killer" answers tried first.
// 3. The best of those look one drop further: after each of the opponent's most
//    damaging answers, our best reply with the piece we already hold.
// The evaluation counts the score, what the side to move can capture next (chains
// included), overflow risk and the final result. Look-ahead drops are judged as soon
// as the jar has calmed down. A drop-count budget and a time cap bound the work; a
// drop whose check was cut short can never be picked over one checked completely.
// 小可爱 only looks at its own drop and still slips and drifts on purpose.

public enum AILevel: Int, Codable, Sendable, CaseIterable {
    case easy, normal, hard

    public var title: String {
        switch self {
        case .easy: "小可爱"
        case .normal: "认真"
        case .hard: "魔王"
        }
    }
}

public enum MatchAI {
    /// Search settings for one level.
    struct Profile {
        /// Evenly spaced drop positions tried per piece.
        var grid: Int
        /// Extra positions aimed straight at same-tier characters.
        var targets: Int
        /// May drop the "next" piece instead of the current one.
        var swap: Bool
        /// How many of the best drops (per piece) are checked against the opponent's answers.
        var replyRoots: Int
        /// Opponent answers per piece: evenly spaced and aimed.
        var replyGrid: Int
        var replyTargets: Int
        /// The opponent may answer with either of its visible pieces.
        var replyBoth: Bool
        /// The opponent may call its hero before answering.
        var replyHero: Bool
        /// Physics steps an answer is simulated before it is judged; it is judged earlier
        /// once everything has been still for `calm` seconds (0 = always run it out).
        var leafSteps: Int
        var calm: Double = 0.12
        /// Weight of "what the side to move can capture next" (the opponent's / our own).
        var threat: Double
        var opportunity: Double
        /// Weight of the best capture of a rainbow bubble in the mover's hand (when above the
        /// usual weight): a bubble can be kept until the moment it takes the most.
        var bubbleHold: Double = 0
        /// Weight of what the side moving after the next one can capture with its known piece.
        var later: Double = 0
        /// Weight of the capture a rainbow bubble still to come could make (times its chance).
        var latent: Double = 0
        /// Weight of own / opponent characters close to the top line.
        var dangerOwn: Double = 0.7
        var dangerOpp: Double = 0.35
        /// Margin a hero call must add over the best plain drop.
        var heroMargin: Double = 1.5
        /// Chance of playing a weaker drop, and how far a drop may drift.
        var slip: Double
        var jitter: Double
        /// Third ply: for the best `deepRoots` drops, the `deepReplies` most damaging answers
        /// are followed by our best reply (`deepGrid` even positions plus aimed ones).
        var deepRoots: Int = 0
        var deepReplies: Int = 0
        var deepGrid: Int = 0
        /// Upper bound on simulated drops for one decision, and on its time.
        var budget: Int
        var seconds: Double = 2
    }

    static func profile(_ level: AILevel) -> Profile {
        switch level {
        case .easy:
            // Greedy one-drop look-ahead that sees captures, but still slips and drifts.
            Profile(grid: 9, targets: 2, swap: false, replyRoots: 0, replyGrid: 0, replyTargets: 0, replyBoth: false,
                    replyHero: false, leafSteps: 200, threat: 0.3, opportunity: 0.3, slip: 0.35, jitter: 6, budget: 40,
                    seconds: 0.6)
        case .normal:
            Profile(grid: 11, targets: 4, swap: true, replyRoots: 3, replyGrid: 10, replyTargets: 6, replyBoth: true,
                    replyHero: true, leafSteps: 200, threat: 0.5, opportunity: 0.5, slip: 0, jitter: 0,
                    deepRoots: 2, deepReplies: 2, deepGrid: 8, budget: 1500, seconds: 0.8)
        case .hard:
            Profile(grid: 17, targets: 8, swap: true, replyRoots: 7, replyGrid: 20, replyTargets: 10, replyBoth: true,
                    replyHero: true, leafSteps: 200, threat: 0.5, opportunity: 0.5, slip: 0, jitter: 0,
                    deepRoots: 4, deepReplies: 4, deepGrid: 12, budget: 3000, seconds: 1.5)
        }
    }

    /// Whether the AI should call its hero now (only asked when it is allowed to).
    public static func shouldCallHero(_ match: Match, level: AILevel, salt: UInt64) -> Bool {
        guard match.canCallHero(seat: match.currentSeat) else { return false }
        if level == .easy { return true }
        return shouldCallHero(match, profile: profile(level))
    }

    static func shouldCallHero(_ match: Match, profile: Profile) -> Bool {
        let seat = match.currentSeat
        guard match.canCallHero(seat: seat) else { return false }
        // Compare the best drop now with "hero, then the best drop", both checked against
        // the opponent's answers (two plies, each with a share of the usual search).
        var p = profile
        p.slip = 0
        p.jitter = 0
        p.deepRoots = 0
        p.budget = max(p.budget / 3, 1)
        p.seconds /= 4
        let plain = search(match, profile: p, allowSwap: true).first?.v ?? -.infinity
        var withHero = match
        withHero.callHero()
        _ = withHero.simulateToTurnEnd()
        guard withHero.phase == .aiming, withHero.currentSeat == seat else { return true }
        let hero = search(withHero, profile: p, allowSwap: true).first?.v ?? -.infinity
        // A full meter keeps some value (and stops charging), so only call when it clearly
        // helps, or when the match is nearly over and an unused hero is worth nothing.
        let threshold = match.turnsLeft(seat: seat) <= 3 ? 0.0 : p.heroMargin
        return hero >= plain + threshold
    }

    /// Picks an x position for `match.currentSeat` using its current piece.
    public static func chooseDrop(_ match: Match, level: AILevel, salt: UInt64) -> Double {
        chooseMove(match, level: level, salt: salt, allowSwap: false).x
    }

    public struct Move: Sendable, Equatable {
        public var x: Double
        public var useNext: Bool
    }

    /// Picks the drop (and which of the two visible pieces) for `match.currentSeat`.
    public static func chooseMove(_ match: Match, level: AILevel, salt: UInt64, allowSwap: Bool = true) -> Move {
        chooseMove(match, profile: profile(level), salt: salt, allowSwap: allowSwap)
    }

    static func chooseMove(_ match: Match, profile: Profile, salt: UInt64, allowSwap: Bool = true) -> Move {
        let cfg = match.world.config
        guard match.phase == .aiming else { return Move(x: cfg.width / 2, useNext: false) }
        let seat = match.currentSeat
        var p = profile
        if match.turnsLeft(seat: Seat.other(seat)) == 0 && p.replyRoots > 0 {
            // Nothing can answer this drop: spend the search on finding the very best one.
            p.grid = max(p.grid, min(41, p.budget / 4))
            p.targets *= 2
        }
        var rng = SplitMix64(seed: salt &+ UInt64(match.ply) &* 7919)
        let roots = search(match, profile: p, allowSwap: allowSwap)
        guard var pick = roots.first else { return Move(x: cfg.width / 2, useNext: false) }
        if p.slip > 0 && roots.count > 1 && rng.nextDouble() < p.slip {
            pick = roots[1 + rng.nextInt(min(2, roots.count - 1))]
        }
        let tier = max(pick.useNext ? match.nextPiece(seat: seat) : match.currentPiece(seat: seat), 1)
        let x = p.jitter > 0 ? jitter(pick.x, by: p.jitter, rng: &rng, tier: tier, config: cfg) : pick.x
        return Move(x: x, useNext: pick.useNext)
    }

    // MARK: - Search

    /// Candidate drops for the side to move, best first. With `replyRoots`, the best
    /// ones are valued by the opponent's most damaging answer and only those are returned.
    static func search(_ match: Match, profile p: Profile, allowSwap: Bool) -> [Root] {
        let seat = match.currentSeat
        var budget = Budget(left: p.budget, seconds: p.seconds)
        var roots = rootSearch(match, profile: p, allowSwap: allowSwap, budget: &budget)
        guard p.replyRoots > 0, !roots.isEmpty else { return roots }
        var killers: [Reply] = []
        // The best few drops of each piece (so swapping is always weighed), best first.
        var picked: [Root] = []
        var perPiece = [0, 0]
        for r in roots where perPiece[r.useNext ? 1 : 0] < p.replyRoots {
            perPiece[r.useNext ? 1 : 0] += 1
            picked.append(r)
        }
        roots = picked
        let n = roots.count
        // A drop whose check was cut short only has an upper bound that can equal the best
        // value exactly, so the best is replaced on a strict improvement only (ties keep the
        // drop that looked better on its own).
        var best = 0
        for k in 0..<n {
            _ = roots[k].after.simulateToTurnEnd()
            let alpha = k == 0 ? -Double.infinity : roots[best].v
            roots[k].v = answerValue(roots[k].after, seat: seat, profile: p, alpha: alpha, budget: &budget,
                                     killers: &killers, judged: &roots[k].answers)
            if k > 0 && roots[k].v > roots[best].v { best = k }
        }
        roots = [roots[best]] + roots[0..<n].enumerated().filter { $0.offset != best }.map(\.element)

        if p.deepRoots > 0 {
            // Look one drop further on the best few: our answer to their most damaging answers.
            let t = min(p.deepRoots, roots.count)
            var deepBest = 0
            for k in 0..<t {
                let alpha = k == 0 ? -Double.infinity : roots[deepBest].v
                roots[k].v = deepValue(roots[k].after, seat: seat, profile: p, alpha: alpha, budget: &budget,
                                       known: roots[k].answers)
                if k > 0 && roots[k].v > roots[deepBest].v { deepBest = k }
            }
            roots = [roots[deepBest]] + roots[0..<t].enumerated().filter { $0.offset != deepBest }.map(\.element)
        }

        return roots
    }

    /// Like `answerValue`, but each of the opponent's most damaging answers is followed by
    /// our best reply to it (judged with the opponent to move again). `known` holds answers
    /// already judged for this position, which are not simulated again.
    static func deepValue(_ s: Match, seat: Int, profile p: Profile, alpha: Double, budget: inout Budget,
                          known: [(r: Reply, v: Double)]) -> Double {
        guard s.phase == .aiming, s.currentSeat != seat else {
            var k: [Reply] = []
            return answerValue(s, seat: seat, profile: p, alpha: alpha, budget: &budget, killers: &k)
        }
        let mover = s.currentSeat
        var complete = true
        // Every answer (also after calling its hero), judged two plies deep, to find the most
        // damaging ones.
        var starts = [s]
        if p.replyHero && s.canCallHero(seat: mover) {
            var h = s
            h.callHero()
            _ = h.simulateToTurnEnd()
            if h.phase == .aiming && h.currentSeat == mover { starts.append(h) }
        }
        var answers = known.filter { $0.r.start < starts.count }
        for (k, st) in starts.enumerated() {
            var options = [false]
            if p.replyBoth && st.nextPiece(seat: mover) != st.currentPiece(seat: mover) { options.append(true) }
            for useNext in options {
                let tier = useNext ? st.nextPiece(seat: mover) : st.currentPiece(seat: mover)
                for x in dropPositions(st, tier: tier, seat: mover, grid: p.replyGrid, targets: p.replyTargets)
                where !answers.contains(where: { $0.r.start == k && $0.r.useNext == useNext && abs($0.r.x - x) < 1e-9 }) {
                    guard budget.take() else {
                        complete = false
                        break
                    }
                    answers.append((Reply(start: k, useNext: useNext, x: x),
                                    leaf(st, x: x, useNext: useNext, seat: seat, profile: p)))
                }
            }
        }
        guard !answers.isEmpty else { return evaluate(s, seat: seat, profile: p) }
        answers.sort { $0.v < $1.v }
        var worst = Double.infinity
        for a in answers.prefix(max(p.deepReplies, 1)) {
            var r = starts[a.r.start]
            r.drop(x: a.r.x, useNext: a.r.useNext)
            _ = r.simulateToTurnEnd()
            var v: Double
            if r.phase == .aiming && r.currentSeat == seat {
                // Our best answer with the piece we already know we will hold.
                v = -Double.infinity
                let tier = r.currentPiece(seat: seat)
                for x in dropPositions(r, tier: tier, seat: seat, grid: p.deepGrid, targets: p.replyTargets) {
                    guard budget.take() else {
                        complete = false
                        break
                    }
                    v = max(v, leaf(r, x: x, useNext: false, seat: seat, profile: p, knownOpponentPieces: 1))
                    if v >= worst { break }   // cannot lower this drop's value any further
                }
                if v == -.infinity { v = a.v }
            } else {
                v = evaluate(r, seat: seat, profile: p)
            }
            worst = min(worst, v)
            if worst <= alpha { break }
        }
        return complete || alpha == -.infinity ? worst : min(worst, alpha)
    }

    /// Limits the work of one decision: a number of simulated drops, plus a wall-clock
    /// safety net for unusually heavy positions on slow devices.
    struct Budget {
        var left: Int
        var deadline: ContinuousClock.Instant?

        init(left: Int, seconds: Double? = nil) {
            self.left = left
            deadline = seconds.map { ContinuousClock.now.advanced(by: .milliseconds(Int($0 * 1000))) }
        }

        mutating func take() -> Bool {
            guard left > 0 else { return false }
            if let deadline, ContinuousClock.now >= deadline {
                left = 0
                return false
            }
            left -= 1
            return true
        }
    }

    struct Root {
        var x: Double
        var useNext: Bool
        var after: Match
        var v: Double
        /// Opponent answers already judged (two plies deep) for this drop.
        var answers: [(r: Reply, v: Double)] = []
    }

    /// Simulates every candidate drop of the side to move; best first. Each drop is run
    /// for `leafSteps` physics steps (enough to judge it); `after` can be resumed with
    /// `simulateToTurnEnd()` to reach exactly the position the real drop leads to.
    static func rootSearch(_ match: Match, profile p: Profile, allowSwap: Bool, budget: inout Budget) -> [Root] {
        let seat = match.currentSeat
        var options = [false]
        if allowSwap && p.swap && match.nextPiece(seat: seat) != match.currentPiece(seat: seat) { options.append(true) }
        var roots: [Root] = []
        for useNext in options {
            let tier = useNext ? match.nextPiece(seat: seat) : match.currentPiece(seat: seat)
            for x in dropPositions(match, tier: tier, seat: seat, grid: p.grid, targets: p.targets) {
                if !roots.isEmpty && !budget.take() { break }
                var m = match
                m.drop(x: x, useNext: useNext)
                advance(&m, steps: p.leafSteps, calm: p.calm)
                roots.append(Root(x: x, useNext: useNext, after: m, v: evaluate(m, seat: seat, profile: p)))
            }
        }
        roots.sort { $0.v > $1.v }
        return roots
    }

    /// An opponent answer: which start position (0 = plain, 1 = after its hero), which piece, where.
    struct Reply: Equatable {
        var start: Int
        var useNext: Bool
        var x: Double
    }

    /// Value for `seat` of the position after its drop, assuming the opponent then plays
    /// its most damaging answer. Stops early once it is clear the value is `<= alpha`.
    /// `killers` are answers that refuted earlier candidates; they are tried first.
    static func answerValue(_ s: Match, seat: Int, profile p: Profile, alpha: Double, budget: inout Budget,
                            killers: inout [Reply]) -> Double {
        var judged: [(r: Reply, v: Double)] = []
        return answerValue(s, seat: seat, profile: p, alpha: alpha, budget: &budget, killers: &killers,
                           judged: &judged)
    }

    static func answerValue(_ s: Match, seat: Int, profile p: Profile, alpha: Double, budget: inout Budget,
                            killers: inout [Reply], judged: inout [(r: Reply, v: Double)]) -> Double {
        if s.phase == .finished { return evaluate(s, seat: seat, profile: p) }
        let mover = s.currentSeat
        if mover == seat {
            // A bonus drop (拍立得) or the opponent is out of drops: take our best one, then judge.
            var best = -Double.infinity
            let tier = s.currentPiece(seat: seat)
            for x in dropPositions(s, tier: tier, seat: seat, grid: max(5, p.replyGrid), targets: p.replyTargets) {
                guard budget.take() || best == -.infinity else { break }
                best = max(best, leaf(s, x: x, useNext: false, seat: seat, profile: p))
            }
            return best == -.infinity ? evaluate(s, seat: seat, profile: p) : best
        }
        var starts = [s]
        if p.replyHero && s.canCallHero(seat: mover) && budget.take() {
            var h = s
            h.callHero()
            _ = h.simulateToTurnEnd()
            if h.phase == .aiming && h.currentSeat == mover { starts.append(h) }
        }
        // Killers first, then aimed answers (most valuable first, both pieces), then the even spread.
        var aimed: [(r: Reply, p: Double)] = []
        var spread: [Reply] = []
        for (k, st) in starts.enumerated() {
            var options = [false]
            if p.replyBoth && st.nextPiece(seat: mover) != st.currentPiece(seat: mover) { options.append(true) }
            for useNext in options {
                let tier = useNext ? st.nextPiece(seat: mover) : st.currentPiece(seat: mover)
                for a in aims(st, tier: tier, seat: mover).prefix(p.replyTargets) {
                    aimed.append((Reply(start: k, useNext: useNext, x: a.x), a.p))
                }
                for x in gridPositions(st, tier: tier, count: p.replyGrid) {
                    spread.append(Reply(start: k, useNext: useNext, x: x))
                }
            }
        }
        aimed.sort { $0.p > $1.p }
        var order = killers.filter { $0.start < starts.count }
        for r in aimed.map(\.r) + spread
        where !order.contains(where: { $0.start == r.start && $0.useNext == r.useNext && abs($0.x - r.x) < 2 }) {
            order.append(r)
        }
        var worst = Double.infinity
        var worstReply: Reply? = nil
        var complete = true
        for r in order {
            guard budget.take() else {
                complete = false
                break
            }
            let v = leaf(starts[r.start], x: r.x, useNext: r.useNext, seat: seat, profile: p)
            judged.append((r, v))
            if v < worst {
                worst = v
                worstReply = r
            }
            if worst <= alpha { break }
        }
        if let w = worstReply {
            killers.removeAll { $0 == w }
            killers.insert(w, at: 0)
            if killers.count > 3 { killers.removeLast() }
        }
        // Out of budget before every answer was tried: the value is only an upper bound,
        // so it must not displace a drop that was checked completely.
        let v = worst == .infinity ? evaluate(s, seat: seat, profile: p) : worst
        return complete || alpha == -.infinity ? v : min(v, alpha)
    }

    /// Drops at `x` and judges the result for `seat` once it has calmed down (or after
    /// `leafSteps` physics steps).
    static func leaf(_ s: Match, x: Double, useNext: Bool, seat: Int, profile p: Profile,
                     knownOpponentPieces: Int = 2) -> Double {
        var r = s
        r.drop(x: x, useNext: useNext)
        advance(&r, steps: p.leafSteps, calm: p.calm)
        return evaluate(r, seat: seat, profile: p, knownOpponentPieces: knownOpponentPieces)
    }

    /// Steps a resolving drop until it ends, everything has been still for a moment, or
    /// `steps` have passed. Stepping on later with `simulateToTurnEnd()` gives exactly the
    /// same result as never having stopped.
    static func advance(_ m: inout Match, steps: Int, calm: Double) {
        var n = 0
        while m.isResolving && n < steps && !(calm > 0 && n > 30 && m.world.calmTime >= calm) {
            _ = m.step()
            n += 1
        }
    }

    // MARK: - Candidate drops

    /// Positions aimed at same-tier characters (the most valuable captures first), then
    /// evenly spaced ones, so the most forcing ideas are tried early.
    static func dropPositions(_ m: Match, tier: Int, seat: Int, grid: Int, targets: Int) -> [Double] {
        var xs = aims(m, tier: tier, seat: seat).prefix(targets).map(\.x)
        for x in gridPositions(m, tier: tier, count: grid) where !xs.contains(where: { abs($0 - x) < 2 }) {
            xs.append(x)
        }
        return xs
    }

    /// Evenly spaced drop positions across the jar.
    static func gridPositions(_ m: Match, tier: Int, count: Int) -> [Double] {
        guard count > 1 else { return [] }
        let cfg = m.world.config
        let r = cfg.radius(max(tier, 1))
        let lo = r + 1, hi = cfg.width - r - 1
        return (0..<count).map { lo + (hi - lo) * Double($0) / Double(count - 1) }
    }

    /// Drop positions that land a piece of `tier` straight on a same-tier character (any
    /// character for the rainbow bubble), with the value `seat` expects from it; best first.
    static func aims(_ m: Match, tier: Int, seat: Int) -> [(x: Double, p: Double)] {
        let cfg = m.world.config
        let bodies = m.world.bodies
        let rp = cfg.radius(tier)
        var out: [(x: Double, p: Double)] = []
        for (i, b) in bodies.enumerated() where b.tier > 0 {
            guard tier == 0 ? b.tier < Tier.count : b.tier == tier else { continue }
            if b.owner != seat && b.shieldUntilPly >= m.ply { continue }
            guard let x = aim(at: i, radius: rp, tier: tier, bodies: bodies, config: cfg) else { continue }
            let base: Double = b.owner != seat ? (tier == 0 ? 3 : 2) * Double(b.value) : 0.3 * Double(b.value)
            let chain = chainGain(from: mergePoint(b, rp), tier: b.tier + 1, attacker: seat, skip: b.id,
                                  bodies: bodies, config: cfg, ply: m.ply)
            out.append((x, base + chain))
        }
        out.sort { $0.p > $1.p }
        return out
    }

    /// A drop position whose falling piece meets `bodies[i]` before anything else.
    static func aim(at i: Int, radius rp: Double, tier: Int, bodies: [Body], config cfg: JarConfig) -> Double? {
        let b = bodies[i]
        let reach = b.targetRadius + rp
        for f in [0.0, 0.45, -0.45, 0.8, -0.8] {
            let x = cfg.clampDropX(b.pos.x + f * reach, tier: max(tier, 1))
            if firstHit(x: x, radius: rp, bodies: bodies) == i { return x }
        }
        return nil
    }

    /// Index of the body a piece dropped straight down at `x` touches first.
    static func firstHit(x: Double, radius rp: Double, bodies: [Body]) -> Int? {
        var best: Int? = nil
        var bestY = -Double.infinity
        for (k, c) in bodies.enumerated() {
            let reach = c.targetRadius + rp
            let dx = c.pos.x - x
            guard abs(dx) < reach else { continue }
            let y = c.pos.y + (reach * reach - dx * dx).squareRoot()
            if y > bestY { bestY = y; best = k }
        }
        return best
    }

    /// Roughly where a piece dropped onto `b` merges with it.
    static func mergePoint(_ b: Body, _ rp: Double) -> Vec2 {
        Vec2(b.pos.x, b.pos.y + (b.targetRadius + rp) * 0.5)
    }

    /// Value `attacker` would capture from the chain started by a new character of
    /// `tier` appearing at `pos` (2x: the opponent loses it and the attacker gains it).
    static func chainGain(from pos: Vec2, tier: Int, attacker: Int, skip: Int, bodies: [Body], config cfg: JarConfig,
                          ply: Int) -> Double {
        var gain = 0.0
        var p = pos
        var t = tier
        var used = [skip]
        for _ in 0..<4 {
            guard t <= Tier.count else { break }
            let rn = cfg.radius(t)
            var found: Body? = nil
            var bestD = Double.infinity
            for c in bodies where c.tier == t && !used.contains(c.id) {
                if c.owner != attacker && c.shieldUntilPly >= ply { continue }
                let d = (c.pos - p).length - rn - c.targetRadius
                if d < 6 && d < bestD { bestD = d; found = c }
            }
            guard let c = found else { break }
            if c.owner != attacker { gain += 2 * Double(c.value) }
            used.append(c.id)
            p = (p + c.pos) * 0.5
            t += 1
        }
        return gain
    }

    /// The most `attacker` can expect to take with one drop of one of `tiers`.
    static func captureThreat(_ m: Match, attacker: Int, tiers: [Int], ply: Int) -> Double {
        let cfg = m.world.config
        let bodies = m.world.bodies
        var best = 0.0
        var seen: [Int] = []
        for tier in tiers where !seen.contains(tier) {
            seen.append(tier)
            let rp = cfg.radius(tier)
            for (i, b) in bodies.enumerated() where b.tier > 0 {
                guard tier == 0 ? b.tier < Tier.count : b.tier == tier else { continue }
                if b.owner != attacker && b.shieldUntilPly >= ply { continue }
                let base: Double = b.owner != attacker ? (tier == 0 ? 3 : 2) * Double(b.value) : 0
                let chain = chainGain(from: mergePoint(b, rp), tier: b.tier + 1, attacker: attacker, skip: b.id,
                                      bodies: bodies, config: cfg, ply: ply)
                guard base + chain > best else { continue }
                guard aim(at: i, radius: rp, tier: tier, bodies: bodies, config: cfg) != nil else { continue }
                best = base + chain
            }
        }
        return best
    }

    static func jitter(_ x: Double, by amount: Double, rng: inout SplitMix64, tier: Int, config: JarConfig) -> Double {
        config.clampDropX(x + (rng.nextDouble() * 2 - 1) * amount, tier: tier)
    }

    // MARK: - Evaluation

    /// The seat that drops next, or nil if nobody does.
    static func nextMover(_ m: Match) -> Int? {
        switch m.phase {
        case .finished: return nil
        case .aiming: return m.currentSeat
        case .simulating, .heroing:
            let d = m.currentSeat
            if m.bonusPending || m.phase == .heroing { return d }
            let o = Seat.other(d)
            if m.turnsLeft(seat: o) > 0 { return o }
            return m.turnsLeft(seat: d) > 0 ? d : nil
        }
    }

    /// Higher is better for `seat`. Works on settled positions and on drops still
    /// resolving (characters above the line are then counted as already lost).
    static func evaluate(_ m: Match, seat: Int, profile p: Profile, knownOpponentPieces: Int = 2) -> Double {
        let opp = Seat.other(seat)
        var v = Double(m.score(seat: seat) - m.score(seat: opp))
        if m.phase == .finished {
            return v + (m.winner == seat ? 10_000 : (m.winner == nil ? 0 : -10_000))
        }
        let line = m.world.config.dangerLineY
        let resolving = m.isResolving
        let mover = nextMover(m)
        if resolving && mover == nil {
            // The match's last drop: only the final score counts.
            for b in m.world.bodies where b.tier > 0 && b.top > line {
                v += b.owner == seat ? -2 * Double(b.value) : 2 * Double(b.value)
            }
            return v + (v > 0 ? 10_000 : (v < 0 ? -10_000 : 0))
        }
        for b in m.world.bodies where b.tier > 0 {
            if resolving && b.top > line {
                // Will be removed at the end of the turn; its value goes to the other seat.
                v += b.owner == seat ? -2 * Double(b.value) : 2 * Double(b.value)
                continue
            }
            let height = b.top - (line - 70)
            guard height > 0 else { continue }
            let risk = Double(b.value) * min(height / 70, 1)
            // Own pieces near the top are a liability; the opponent's are an opportunity.
            v += b.owner == seat ? -p.dangerOwn * risk : p.dangerOpp * risk
        }
        if let mover, mover == seat ? p.opportunity > 0 : p.threat > 0 {
            // Pieces known now: both of the opponent's; of our own only the current one
            // (the one after it has not been dealt yet).
            var tiers = [m.currentPiece(seat: mover)]
            if mover != seat && knownOpponentPieces > 1 { tiers.append(m.nextPiece(seat: mover)) }
            let ply = resolving ? m.ply + 1 : m.ply
            // Once the other side has no drops left, nothing can answer the mover: it will take it.
            let unanswered = m.turnsLeft(seat: Seat.other(mover)) == 0
            let w = unanswered ? 1.0 : (mover == seat ? p.opportunity : p.threat)
            var t = w * captureThreat(m, attacker: mover, tiers: tiers, ply: ply)
            if p.bubbleHold > w && tiers.contains(0) && m.turnsLeft(seat: mover) > 1 {
                // A rainbow bubble in hand can wait for its best target: nobody can take it away.
                t = max(t, p.bubbleHold * captureThreat(m, attacker: mover, tiers: [0], ply: ply))
            }
            v += mover == seat ? t : -t
        }
        if let mover, p.later > 0, knownOpponentPieces > 1 {
            // The side after the mover already holds a known piece; the mover may still fix
            // what it threatens, so it counts for less.
            let other = Seat.other(mover)
            if m.turnsLeft(seat: other) > 0 && m.turnsLeft(seat: mover) > 0 {
                let ply = resolving ? m.ply + 1 : m.ply
                let t = captureThreat(m, attacker: other, tiers: [m.currentPiece(seat: other)], ply: ply)
                v += other == seat ? p.later * t : -p.later * t
            }
        }
        if p.latent > 0 {
            // A rainbow bubble that is still to come (every other bag holds one) will take the
            // best character it can reach: keep big characters out of its way.
            let ply = resolving ? m.ply + 1 : m.ply
            for s in 0..<2 where m.turnsLeft(seat: s) > 1 {
                let chance = bubbleChance(m, seat: s)
                guard chance > 0 else { continue }
                let t = captureThreat(m, attacker: s, tiers: [0], ply: ply)
                v += s == seat ? p.latent * chance * t : -p.latent * chance * t
            }
        }
        return v
    }

    /// Chance that `seat` deals itself a rainbow bubble with its next draw (not yet visible).
    /// Only what a player can work out from the rules: bubbles come in every n-th bag of ten,
    /// once per bag, and a bag's bubble that has not shown up yet is still to come.
    static func bubbleChance(_ m: Match, seat: Int) -> Double {
        let bag = m.bags[seat]
        guard bag.current != 0, bag.next != 0, !bag.pending.isEmpty, bag.pending.contains(0) else { return 0 }
        return 1 / Double(bag.pending.count)
    }
}
