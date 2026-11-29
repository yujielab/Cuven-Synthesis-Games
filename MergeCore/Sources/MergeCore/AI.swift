// Computer opponent for versus mode. It simulates candidate drops with the same
// physics and rules, so it understands chains, captures, skills and overflow.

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
    /// Whether the AI should call its hero now (only asked when it is allowed to).
    public static func shouldCallHero(_ match: Match, level: AILevel, salt: UInt64) -> Bool {
        let seat = match.currentSeat
        guard match.canCallHero(seat: seat) else { return false }
        if level == .easy { return true }
        // Compare the best plain drop with "hero, then best drop".
        func bestDropValue(_ m: Match) -> Double {
            let tier = max(m.currentPiece(seat: seat), 1)
            var best = -Double.infinity
            for x in candidates(count: 9, tier: tier, config: m.world.config) {
                var c = m
                c.drop(x: x)
                _ = c.simulateToTurnEnd()
                best = max(best, evaluate(c, seat: seat))
            }
            return best
        }
        let plain = bestDropValue(match)
        var withHero = match
        withHero.callHero()
        _ = withHero.simulateToTurnEnd()
        guard withHero.phase == .aiming else { return true }
        // Keeping the meter has some value, so only call when it clearly helps
        // (or the match is nearly over).
        let threshold = match.turnsLeft(seat: seat) <= 3 ? 0.0 : 2.0
        return bestDropValue(withHero) >= plain + threshold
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
        if !allowSwap || level == .easy {
            return Move(x: chooseDropFor(match, level: level, salt: salt, useNext: false).x, useNext: false)
        }
        let a = chooseDropFor(match, level: level, salt: salt, useNext: false)
        let b = chooseDropFor(match, level: level, salt: salt, useNext: true)
        return b.v > a.v ? Move(x: b.x, useNext: true) : Move(x: a.x, useNext: false)
    }

    static func chooseDropFor(_ match: Match, level: AILevel, salt: UInt64, useNext: Bool) -> (x: Double, v: Double) {
        let seat = match.currentSeat
        let tier = max(useNext ? match.nextPiece(seat: seat) : match.currentPiece(seat: seat), 1)
        let cfg = match.world.config
        var rng = SplitMix64(seed: salt &+ UInt64(match.ply) &* 7919 &+ (useNext ? 1 : 0))
        let count: Int
        switch level {
        case .easy: count = 9
        case .normal: count = 15
        case .hard: count = 21
        }
        let xs = candidates(count: count, tier: tier, config: cfg)

        var scored: [(x: Double, v: Double)] = xs.map { x in
            var m = match
            m.drop(x: x, useNext: useNext)
            _ = m.simulateToTurnEnd()
            return (x, evaluate(m, seat: seat))
        }
        scored.sort { $0.v > $1.v }

        switch level {
        case .easy:
            let pool = max(1, scored.count * 6 / 10)
            let pick = scored[rng.nextInt(pool)]
            return (jitter(pick.x, by: 14, rng: &rng, tier: tier, config: cfg), pick.v)
        case .normal:
            // Looks one reply ahead on its three best ideas, sometimes slips.
            let best = replyAware(match, seat: seat, top: Array(scored.prefix(3)), replies: 7, useNext: useNext)
            if rng.nextDouble() < 0.15 && scored.count > 1 {
                return (jitter(scored[1].x, by: 5, rng: &rng, tier: tier, config: cfg), scored[1].v)
            }
            return (jitter(best.x, by: 3, rng: &rng, tier: tier, config: cfg), best.v)
        case .hard:
            return replyAware(match, seat: seat, top: Array(scored.prefix(6)), replies: 13, useNext: useNext)
        }
    }

    /// Among `top` candidates, picks the one whose worst-case opponent reply is best.
    static func replyAware(_ match: Match, seat: Int, top: [(x: Double, v: Double)], replies: Int,
                           useNext: Bool) -> (x: Double, v: Double) {
        let cfg = match.world.config
        var best = top.first!
        var bestValue = -Double.infinity
        for cand in top {
            var m = match
            m.drop(x: cand.x, useNext: useNext)
            _ = m.simulateToTurnEnd()
            if m.phase == .finished || m.currentSeat == seat {
                if cand.v > bestValue { bestValue = cand.v; best = cand }
                continue
            }
            let oppTier = max(m.currentPiece(seat: m.currentSeat), 1)
            var worst = Double.infinity
            for rx in candidates(count: replies, tier: oppTier, config: cfg) {
                var r = m
                r.drop(x: rx)
                _ = r.simulateToTurnEnd()
                worst = min(worst, evaluate(r, seat: seat))
                if worst <= bestValue { break }   // cannot beat the current best
            }
            if worst > bestValue { bestValue = worst; best = cand }
        }
        return (best.x, bestValue)
    }

    static func candidates(count: Int, tier: Int, config: JarConfig) -> [Double] {
        let r = config.radius(tier)
        let lo = r + 1, hi = config.width - r - 1
        return (0..<count).map { lo + (hi - lo) * Double($0) / Double(count - 1) }
    }

    static func jitter(_ x: Double, by amount: Double, rng: inout SplitMix64, tier: Int, config: JarConfig) -> Double {
        config.clampDropX(x + (rng.nextDouble() * 2 - 1) * amount, tier: tier)
    }

    /// Higher is better for `seat`.
    static func evaluate(_ m: Match, seat: Int) -> Double {
        let opp = Seat.other(seat)
        var v = Double(m.score(seat: seat) - m.score(seat: opp))
        let line = m.world.config.dangerLineY
        for b in m.world.bodies where b.tier > 0 {
            let height = b.top - (line - 70)
            guard height > 0 else { continue }
            let risk = Double(b.value) * min(height / 70, 1)
            // Own pieces near the top are a liability; the opponent's are an opportunity.
            v += b.owner == seat ? -0.7 * risk : 0.35 * risk
        }
        if m.phase == .finished {
            v += m.winner == seat ? 10_000 : (m.winner == nil ? 0 : -10_000)
        }
        return v
    }
}
