import Foundation
import XCTest
@testable import MergeCore

/// Frozen copy of the computer opponent as it was before the strength pass, so the
/// current MatchAI can be measured against it. Do not tune this one.
enum BaselineAI {
    static func shouldCallHero(_ match: Match, level: AILevel, salt: UInt64) -> Bool {
        let seat = match.currentSeat
        guard match.canCallHero(seat: seat) else { return false }
        if level == .easy { return true }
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
        let threshold = match.turnsLeft(seat: seat) <= 3 ? 0.0 : 2.0
        return bestDropValue(withHero) >= plain + threshold
    }

    static func chooseMove(_ match: Match, level: AILevel, salt: UInt64, allowSwap: Bool = true) -> MatchAI.Move {
        if !allowSwap || level == .easy {
            return MatchAI.Move(x: chooseDropFor(match, level: level, salt: salt, useNext: false).x, useNext: false)
        }
        let a = chooseDropFor(match, level: level, salt: salt, useNext: false)
        let b = chooseDropFor(match, level: level, salt: salt, useNext: true)
        return b.v > a.v ? MatchAI.Move(x: b.x, useNext: true) : MatchAI.Move(x: a.x, useNext: false)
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
            let best = replyAware(match, seat: seat, top: Array(scored.prefix(3)), replies: 7, useNext: useNext)
            if rng.nextDouble() < 0.15 && scored.count > 1 {
                return (jitter(scored[1].x, by: 5, rng: &rng, tier: tier, config: cfg), scored[1].v)
            }
            return (jitter(best.x, by: 3, rng: &rng, tier: tier, config: cfg), best.v)
        case .hard:
            return replyAware(match, seat: seat, top: Array(scored.prefix(6)), replies: 13, useNext: useNext)
        }
    }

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
                if worst <= bestValue { break }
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

    static func evaluate(_ m: Match, seat: Int) -> Double {
        let opp = Seat.other(seat)
        var v = Double(m.score(seat: seat) - m.score(seat: opp))
        let line = m.world.config.dangerLineY
        for b in m.world.bodies where b.tier > 0 {
            let height = b.top - (line - 70)
            guard height > 0 else { continue }
            let risk = Double(b.value) * min(height / 70, 1)
            v += b.owner == seat ? -0.7 * risk : 0.35 * risk
        }
        if m.phase == .finished {
            v += m.winner == seat ? 10_000 : (m.winner == nil ? 0 : -10_000)
        }
        return v
    }
}

/// New AI vs the frozen baseline. Run with
/// `SIM=1 swift test -c release --filter AIStrengthSimulation`.
/// Env: GAMES (per level, default 24), LEVELS (e.g. "normal,hard"), TURNS (default 30).
final class AIStrengthSimulation: XCTestCase {
    enum Brain { case current, baseline }

    struct Tally {
        var newWins = 0, baseWins = 0, draws = 0
        var newTimes: [Double] = [], baseTimes: [Double] = []
        var margins: [Int] = []
    }

    static func think(_ brain: Brain, _ m: inout Match, level: AILevel, salt: UInt64) -> Double {
        let start = Date()
        switch brain {
        case .current:
            if MatchAI.shouldCallHero(m, level: level, salt: salt) { m.callHero(); _ = m.simulateToTurnEnd() }
            let mv = MatchAI.chooseMove(m, level: level, salt: salt)
            let t = Date().timeIntervalSince(start)
            m.drop(x: mv.x, useNext: mv.useNext)
            return t
        case .baseline:
            if BaselineAI.shouldCallHero(m, level: level, salt: salt) { m.callHero(); _ = m.simulateToTurnEnd() }
            let mv = BaselineAI.chooseMove(m, level: level, salt: salt)
            let t = Date().timeIntervalSince(start)
            m.drop(x: mv.x, useNext: mv.useNext)
            return t
        }
    }

    static func play(level: AILevel, baseLevel: AILevel? = nil, games: Int, turns: Int, seedBase: UInt32) -> Tally {
        var t = Tally()
        let setPairs = [["A", "B"], ["B", "C"], ["C", "A"], ["B", "A"], ["C", "B"], ["A", "C"]]
        for g in 0..<games {
            // The new AI sits in seat (g % 2); the first seat alternates so each side opens half the games.
            let newSeat = g % 2
            let firstSeat = (g / 2) % 2
            var m = Match(setup: MatchSetup(seed: seedBase &+ UInt32(g / 2), firstSeat: firstSeat,
                                            sets: setPairs[(g / 2) % setPairs.count], turnsEach: turns))
            var guardCount = 0
            while m.phase != .finished && guardCount < 400 {
                guardCount += 1
                let salt = UInt64(g) &* 1_000_003 &+ UInt64(m.ply)
                if m.currentSeat == newSeat {
                    t.newTimes.append(think(.current, &m, level: level, salt: salt))
                } else {
                    t.baseTimes.append(think(.baseline, &m, level: baseLevel ?? level, salt: salt))
                }
                _ = m.simulateToTurnEnd()
            }
            let s = m.scores
            t.margins.append(s[newSeat] - s[Seat.other(newSeat)])
            switch m.winner {
            case newSeat: t.newWins += 1
            case nil: t.draws += 1
            default: t.baseWins += 1
            }
        }
        return t
    }

    static func stats(_ a: [Double]) -> String {
        guard !a.isEmpty else { return "-" }
        let s = a.sorted()
        let avg = a.reduce(0, +) / Double(a.count)
        return String(format: "avg %.3fs p90 %.3fs max %.3fs", avg, s[min(s.count - 1, s.count * 9 / 10)], s.last!)
    }

    func testNewAIBeatsBaseline() throws {
        let env = ProcessInfo.processInfo.environment
        guard env["SIM"] == "1" else { throw XCTSkip("set SIM=1") }
        let games = Int(env["GAMES"] ?? "24") ?? 24
        let turns = Int(env["TURNS"] ?? "30") ?? 30
        let levels = (env["LEVELS"] ?? "easy,normal,hard").split(separator: ",").compactMap { name -> AILevel? in
            AILevel.allCases.first { "\($0)" == name }
        }
        for level in levels {
            let t = Self.play(level: level, games: games, turns: turns, seedBase: 9000)
            let n = Double(max(games, 1))
            let avgMargin = Double(t.margins.reduce(0, +)) / n
            print(String(format: "AISTRENGTH %@: new %d - base %d (draws %d)  new win rate %.2f  avg margin %+.1f",
                         "\(level)", t.newWins, t.baseWins, t.draws, Double(t.newWins) / n, avgMargin))
            print("AISTRENGTH \(level) think new:  \(Self.stats(t.newTimes))")
            print("AISTRENGTH \(level) think base: \(Self.stats(t.baseTimes))")
        }
    }

    /// Cross-level check: each new level against the baseline one step above it.
    func testCrossLevel() throws {
        let env = ProcessInfo.processInfo.environment
        guard env["SIM"] == "1", env["CROSS"] == "1" else { throw XCTSkip("set SIM=1 CROSS=1") }
        let games = Int(env["GAMES"] ?? "12") ?? 12
        for (a, b) in [(AILevel.easy, AILevel.normal), (.normal, .hard), (.easy, .hard)] {
            let t = Self.play(level: a, baseLevel: b, games: games, turns: 30, seedBase: 7000)
            print("AICROSS new \(a) vs base \(b): \(t.newWins)-\(t.baseWins) (draws \(t.draws))")
        }
    }
}

/// Think-time benchmark on mid-game positions. Run with
/// `SIM=1 swift test -c release --filter AIThinkTime`.
final class AIThinkTime: XCTestCase {
    /// Positions after `plies` drops of baseline-normal self play.
    static func positions(plies: [Int], seeds: [UInt32]) -> [Match] {
        var out: [Match] = []
        for seed in seeds {
            var m = Match(setup: MatchSetup(seed: seed, firstSeat: Int(seed % 2), sets: ["A", "B"]))
            var ply = 0
            while m.phase != .finished && ply <= (plies.max() ?? 0) {
                if plies.contains(ply) { out.append(m) }
                let mv = BaselineAI.chooseMove(m, level: .normal, salt: UInt64(seed) &+ UInt64(ply))
                m.drop(x: mv.x, useNext: mv.useNext)
                _ = m.simulateToTurnEnd()
                ply += 1
            }
        }
        return out
    }

    func testThinkTime() throws {
        guard ProcessInfo.processInfo.environment["SIM"] == "1" else { throw XCTSkip("set SIM=1") }
        let ps = Self.positions(plies: [20, 32, 44], seeds: [11, 12, 13])
        // Cost of one look-ahead drop.
        var sims = 0
        var start = Date()
        for p in ps {
            for k in 0..<9 {
                var m = p
                m.drop(x: 40 + Double(k) * 35)
                _ = m.simulateToTurnEnd()
                sims += 1
            }
        }
        let per = Date().timeIntervalSince(start) / Double(sims)
        print(String(format: "AITIME one drop simulation: %.2f ms (bodies avg %.1f)", per * 1000,
                     Double(ps.map { $0.world.bodies.count }.reduce(0, +)) / Double(ps.count)))
        for level in AILevel.allCases {
            var times: [Double] = [], baseTimes: [Double] = []
            for (i, p) in ps.enumerated() {
                start = Date()
                var m = p
                if MatchAI.shouldCallHero(m, level: level, salt: UInt64(i)) { m.callHero(); _ = m.simulateToTurnEnd() }
                _ = MatchAI.chooseMove(m, level: level, salt: UInt64(i))
                times.append(Date().timeIntervalSince(start))
                start = Date()
                m = p
                if BaselineAI.shouldCallHero(m, level: level, salt: UInt64(i)) { m.callHero(); _ = m.simulateToTurnEnd() }
                _ = BaselineAI.chooseMove(m, level: level, salt: UInt64(i))
                baseTimes.append(Date().timeIntervalSince(start))
            }
            print("AITIME \(level) new:  \(AIStrengthSimulation.stats(times))")
            print("AITIME \(level) base: \(AIStrengthSimulation.stats(baseTimes))")
        }
    }
}
