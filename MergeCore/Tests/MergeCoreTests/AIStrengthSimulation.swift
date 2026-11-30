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
        var heroes = [0, 0], wasted = [0, 0]
        var perGame = ""
        var firstSeatNewWins = 0, firstSeatNewGames = 0
    }

    /// Profile for the "current" side: the level's settings with optional overrides from
    /// the AIP env var, e.g. AIP="grid=21,threat=0.3" (for tuning experiments).
    static func profile(_ level: AILevel, overrides: String? = ProcessInfo.processInfo.environment["AIP"]) -> MatchAI.Profile {
        var p = MatchAI.profile(level)
        for kv in (overrides ?? "").split(separator: ",") {
            let parts = kv.split(separator: "=").map(String.init)
            guard parts.count == 2, let v = Double(parts[1]) else { continue }
            switch parts[0] {
            case "grid": p.grid = Int(v)
            case "targets": p.targets = Int(v)
            case "swap": p.swap = v != 0
            case "replyRoots": p.replyRoots = Int(v)
            case "replyGrid": p.replyGrid = Int(v)
            case "replyTargets": p.replyTargets = Int(v)
            case "replyBoth": p.replyBoth = v != 0
            case "replyHero": p.replyHero = v != 0
            case "leafSteps": p.leafSteps = Int(v)
            case "threat": p.threat = v
            case "opportunity": p.opportunity = v
            case "dangerOwn": p.dangerOwn = v
            case "dangerOpp": p.dangerOpp = v
            case "heroMargin": p.heroMargin = v
            case "slip": p.slip = v
            case "jitter": p.jitter = v
            case "budget": p.budget = Int(v)
            case "seconds": p.seconds = v
            case "calm": p.calm = v
            case "deepRoots": p.deepRoots = Int(v)
            case "deepReplies": p.deepReplies = Int(v)
            case "deepGrid": p.deepGrid = Int(v)
            case "latent": p.latent = v
            default: XCTFail("unknown AIP key \(parts[0])")
            }
        }
        return p
    }

    /// HERO env (experiments): "base" = the baseline's rule, "static" = compare unchecked drops.
    static func heroDecision(_ m: Match, level: AILevel, profile p: MatchAI.Profile, salt: UInt64) -> Bool {
        switch ProcessInfo.processInfo.environment["HERO"] {
        case "base": return BaselineAI.shouldCallHero(m, level: level, salt: salt)
        case "always": return true
        case "static":
            var q = p
            q.replyRoots = 0
            return MatchAI.shouldCallHero(m, profile: q)
        default: return MatchAI.shouldCallHero(m, profile: p)
        }
    }

    static func think(_ brain: Brain, _ m: inout Match, level: AILevel, salt: UInt64) -> Double {
        let start = Date()
        switch brain {
        case .current:
            let p = profile(level)
            if m.canCallHero(seat: m.currentSeat) && (level == .easy || heroDecision(m, level: level, profile: p, salt: salt)) {
                m.callHero(); _ = m.simulateToTurnEnd()
            }
            let mv = MatchAI.chooseMove(m, profile: p, salt: salt)
            let t = Date().timeIntervalSince(start)
            m.drop(x: mv.x, useNext: mv.useNext)
            return t
        case .baseline where ProcessInfo.processInfo.environment["VS"] == "new":
            // A/B: the opponent is the current AI with its default settings (or VSP overrides).
            let p = profile(level, overrides: ProcessInfo.processInfo.environment["VSP"])
            if m.canCallHero(seat: m.currentSeat) && (level == .easy || MatchAI.shouldCallHero(m, profile: p)) {
                m.callHero(); _ = m.simulateToTurnEnd()
            }
            let mv = MatchAI.chooseMove(m, profile: p, salt: salt &+ 17)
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

    struct Game {
        var result = 0   // +1 new won, -1 baseline won, 0 draw
        var margin = 0
        var heroes = [0, 0]   // [new, baseline]
        var wastedMeter = [0, 0]
        var newTimes: [Double] = [], baseTimes: [Double] = []
    }

    static func playGame(_ g: Int, level: AILevel, baseLevel: AILevel?, turns: Int, seedBase: UInt32) -> Game {
        let setPairs = [["A", "B"], ["B", "C"], ["C", "A"], ["B", "A"], ["C", "B"], ["A", "C"]]
        // The new AI sits in seat (g % 2) and the first seat alternates, so each seed is played
        // from both sides and each side opens half of the games.
        let newSeat = g % 2
        let firstSeat = (g / 2) % 2
        var m = Match(setup: MatchSetup(seed: seedBase &+ UInt32(g / 2), firstSeat: firstSeat,
                                        sets: setPairs[(g / 2) % setPairs.count], turnsEach: turns))
        var out = Game()
        var guardCount = 0
        while m.phase != .finished && guardCount < 400 {
            guardCount += 1
            let salt = UInt64(g) &* 1_000_003 &+ UInt64(m.ply)
            if m.currentSeat == newSeat {
                out.newTimes.append(think(.current, &m, level: level, salt: salt))
            } else {
                out.baseTimes.append(think(.baseline, &m, level: baseLevel ?? level, salt: salt))
            }
            _ = m.simulateToTurnEnd()
        }
        let s = m.scores
        out.heroes = [m.heroUsed[newSeat], m.heroUsed[Seat.other(newSeat)]]
        out.wastedMeter = [m.heroMeter[newSeat] >= Match.heroMax ? 1 : 0, m.heroMeter[Seat.other(newSeat)] >= Match.heroMax ? 1 : 0]
        out.margin = s[newSeat] - s[Seat.other(newSeat)]
        out.result = m.winner == newSeat ? 1 : (m.winner == nil ? 0 : -1)
        return out
    }

    final class Results: @unchecked Sendable {
        let lock = NSLock()
        var games: [Int: Game] = [:]
    }

    static func play(level: AILevel, baseLevel: AILevel? = nil, games: Int, turns: Int, seedBase: UInt32) -> Tally {
        let threads = Int(ProcessInfo.processInfo.environment["PAR"] ?? "1") ?? 1
        let results = Results()
        let chunks = (0..<max(threads, 1)).map { c in stride(from: c, to: games, by: max(threads, 1)).map { $0 } }
        DispatchQueue.concurrentPerform(iterations: chunks.count) { c in
            for g in chunks[c] {
                let r = playGame(g, level: level, baseLevel: baseLevel, turns: turns, seedBase: seedBase)
                results.lock.lock()
                results.games[g] = r
                results.lock.unlock()
            }
        }
        var t = Tally()
        for g in 0..<games {
            guard let r = results.games[g] else { continue }
            if r.result > 0 { t.newWins += 1 } else if r.result < 0 { t.baseWins += 1 } else { t.draws += 1 }
            t.perGame += r.result > 0 ? "W" : (r.result < 0 ? "L" : "D")
            t.margins.append(r.margin)
            for k in 0..<2 { t.heroes[k] += r.heroes[k]; t.wasted[k] += r.wastedMeter[k] }
            // Game g: the new AI sits in seat g % 2 and seat (g / 2) % 2 opens.
            if g % 2 == (g / 2) % 2 {
                t.firstSeatNewGames += 1
                if r.result > 0 { t.firstSeatNewWins += 1 }
            }
            t.newTimes += r.newTimes
            t.baseTimes += r.baseTimes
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
            let seedBase = UInt32(env["SEED"] ?? "9000") ?? 9000
            let t = Self.play(level: level, games: games, turns: turns, seedBase: seedBase)
            let n = Double(max(games, 1))
            let avgMargin = Double(t.margins.reduce(0, +)) / n
            print(String(format: "AISTRENGTH %@: new %d - base %d (draws %d)  new win rate %.2f  avg margin %+.1f",
                         "\(level)", t.newWins, t.baseWins, t.draws, Double(t.newWins) / n, avgMargin))
            print("AISTRENGTH \(level) heroes new/base \(t.heroes) full meter unused at end \(t.wasted)  new opening: \(t.firstSeatNewWins)/\(t.firstSeatNewGames) won")
            print("AISTRENGTH \(level) per game (pairs share a seed): \(t.perGame)")
            print("AISTRENGTH \(level) margins: \(t.margins.map(String.init).joined(separator: " "))")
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

    /// Plays one turn with `act` (which must end with a drop) and prints what happened.
    static func traceTurn(_ m: inout Match, newSeat: Int, act: (inout Match) -> Void) {
        let seat = m.currentSeat
        let who = seat == newSeat ? "NEW " : "opp "
        let before = m.score(seat: newSeat) - m.score(seat: Seat.other(newSeat))
        let pieces = "\(m.currentPiece(seat: seat))/\(m.nextPiece(seat: seat))"
        let heroes = m.heroUsed[seat]
        act(&m)
        let hero = m.heroUsed[seat] > heroes ? " +HERO" : ""
        let x = m.world.bodies.last?.pos.x ?? 0, tier = m.world.bodies.last?.tier ?? -1
        let events = m.simulateToTurnEnd()
        var notes: [String] = []
        for e in events {
            switch e {
            case .overflow(let bs): notes.append("overflow " + bs.map { "t\($0.tier)/s\($0.owner)" }.joined(separator: ","))
            case .world(.merged(let mi)) where mi.captured: notes.append("cap->t\(mi.tier)")
            case .world(.bubblePopped(_, _, let nt, let prev, let own, _)) where prev != own: notes.append("bubble steal t\(nt)")
            case .world(.skill(let s)): notes.append(s.skill.rawValue)
            default: break
            }
        }
        let after = m.score(seat: newSeat) - m.score(seat: Seat.other(newSeat))
        print(String(format: "TRACE ply %2d %@ %@ drop t%d x %5.1f%@  diff %+5d -> %+5d (%+4d)  %@", m.ply, who, pieces,
                     tier, x, hero, before, after, after - before, notes.joined(separator: " ")))
    }

    /// One game of `testNewAIBeatsBaseline` drop by drop: `SIM=1 TRACE=<game> LEVELS=normal`
    /// (same SEED / TURNS env). Shows who dropped what where and how the score moved.
    func testTrace() throws {
        let env = ProcessInfo.processInfo.environment
        guard env["SIM"] == "1", let gs = env["TRACE"], let g = Int(gs) else { throw XCTSkip("set SIM=1 TRACE=<game>") }
        let level = AILevel.allCases.first { "\($0)" == (env["LEVELS"] ?? "normal") } ?? .normal
        let turns = Int(env["TURNS"] ?? "30") ?? 30
        let seedBase = UInt32(env["SEED"] ?? "9000") ?? 9000
        let setPairs = [["A", "B"], ["B", "C"], ["C", "A"], ["B", "A"], ["C", "B"], ["A", "C"]]
        let newSeat = g % 2
        var m = Match(setup: MatchSetup(seed: seedBase &+ UInt32(g / 2), firstSeat: (g / 2) % 2,
                                        sets: setPairs[(g / 2) % setPairs.count], turnsEach: turns))
        print("TRACE game \(g): new = seat \(newSeat) (set \(m.setup.sets[newSeat])), first seat \(m.setup.firstSeat)")
        let dumps = (env["DUMP"] ?? "").split(separator: ",").compactMap { Int($0) }
        while m.phase != .finished {
            let seat = m.currentSeat
            let salt = UInt64(g) &* 1_000_003 &+ UInt64(m.ply)
            if dumps.contains(m.ply + 1) && seat == newSeat {
                // What the search thinks of each candidate (fresh run, same settings).
                var q = Self.profile(level)
                q.deepRoots = 0
                q.replyRoots = 50
                let roots = MatchAI.search(m, profile: q, allowSwap: true)
                let shown = roots.prefix(12).map { String(format: "%@%.0f=%.0f", $0.useNext ? "n" : "c", $0.x, $0.v) }
                print("TRACE two-ply values (best exact, others upper bounds): " + shown.joined(separator: " "))
            }
            if dumps.contains(m.ply + 1) {
                print("TRACE board before ply \(m.ply + 1): pieces new \(m.currentPiece(seat: newSeat))/\(m.nextPiece(seat: newSeat)) "
                      + "base \(m.currentPiece(seat: 1 - newSeat))/\(m.nextPiece(seat: 1 - newSeat)) meters \(m.heroMeter)")
                for b in m.world.bodies.sorted(by: { $0.pos.y > $1.pos.y }) {
                    print(String(format: "TRACE   t%-2d %@ x %5.1f y %5.1f r %4.1f%@", b.tier, b.owner == newSeat ? "NEW " : "base",
                                 b.pos.x, b.pos.y, b.targetRadius, b.shieldUntilPly >= m.ply ? " shielded" : ""))
                }
            }
            Self.traceTurn(&m, newSeat: newSeat) { (mm: inout Match) in
                _ = Self.think(seat == newSeat ? .current : .baseline, &mm, level: level, salt: salt)
            }
        }
        print("TRACE final \(m.scores) winner \(m.winner.map { $0 == newSeat ? "NEW" : "base" } ?? "draw")")
    }

    /// Data for tuning the evaluation: features of every position (side to move's view) and how
    /// the score difference moved afterwards. `SIM=1 FEATURES=<csv path>` (GAMES, PAR, LEVELS, SEED).
    func testFeatures() throws {
        let env = ProcessInfo.processInfo.environment
        guard env["SIM"] == "1", let path = env["FEATURES"] else { throw XCTSkip("set SIM=1 FEATURES=<path>") }
        let games = Int(env["GAMES"] ?? "24") ?? 24
        let threads = max(Int(env["PAR"] ?? "1") ?? 1, 1)
        let level = AILevel.allCases.first { "\($0)" == (env["LEVELS"] ?? "normal") } ?? .normal
        let seedBase = UInt32(env["SEED"] ?? "9000") ?? 9000
        final class Lines: @unchecked Sendable {
            let lock = NSLock()
            var lines: [String] = []
        }
        let out = Lines()
        let setPairs = [["A", "B"], ["B", "C"], ["C", "A"], ["B", "A"], ["C", "B"], ["A", "C"]]
        @Sendable func pieceOdds(_ bag: Bag) -> [Double] {
            var counts = [Double](repeating: 0, count: 6)
            let src = bag.pending.isEmpty ? Bag.template : bag.pending
            for t in src { counts[t] += 1 }
            let n = counts.reduce(0, +)
            return counts.map { $0 / max(n, 1) }
        }
        @Sendable func features(_ m: Match) -> [Double] {
            let s = m.currentSeat, o = Seat.other(s), ply = m.ply
            let cfg = m.world.config
            var f: [Double] = []
            f.append(Double(m.score(seat: s) - m.score(seat: o)))
            f.append(Double(m.turnsLeft(seat: s)))
            f.append(MatchAI.captureThreat(m, attacker: s, tiers: [m.currentPiece(seat: s), m.nextPiece(seat: s)], ply: ply))
            f.append(MatchAI.captureThreat(m, attacker: o, tiers: [m.currentPiece(seat: o)], ply: ply))
            f.append(MatchAI.captureThreat(m, attacker: o, tiers: [m.currentPiece(seat: o), m.nextPiece(seat: o)], ply: ply))
            f.append(MatchAI.captureThreat(m, attacker: s, tiers: [0], ply: ply))
            f.append(MatchAI.captureThreat(m, attacker: o, tiers: [0], ply: ply))
            f.append(m.currentPiece(seat: s) == 0 || m.nextPiece(seat: s) == 0 ? 1 : 0)
            f.append(m.currentPiece(seat: o) == 0 || m.nextPiece(seat: o) == 0 ? 1 : 0)
            f.append(MatchAI.bubbleChance(m, seat: s))
            f.append(MatchAI.bubbleChance(m, seat: o))
            for side in [s, o] {
                let odds = pieceOdds(m.bags[side])
                var e = 0.0
                for t in 1...5 where odds[t] > 0 {
                    e += odds[t] * MatchAI.captureThreat(m, attacker: side, tiers: [t], ply: ply)
                }
                f.append(e)
            }
            f.append(Double(m.heroMeter[s]))
            f.append(Double(m.heroMeter[o]))
            // Exposure: value of each side's characters a falling bubble could reach first.
            let bodies = m.world.bodies
            var exposed = [0.0, 0.0], biggest = [0.0, 0.0], small = [0.0, 0.0]
            for (i, b) in bodies.enumerated() where b.tier > 0 {
                let side = b.owner == s ? 0 : 1
                biggest[side] = max(biggest[side], Double(b.value))
                if b.tier <= 3 { small[side] += Double(b.value) }
                if MatchAI.aim(at: i, radius: cfg.radius(0), tier: 0, bodies: bodies, config: cfg) != nil {
                    exposed[side] += Double(b.value)
                }
            }
            f += exposed + biggest + small
            return f
        }
        let header = "g,ply,newMoves,diff,turns,Tself,Topp1,Topp2,Bself,Bopp,hasBself,hasBopp,pendSelf,pendOpp,Eself,Eopp,"
            + "meterSelf,meterOpp,expSelf,expOpp,bigSelf,bigOpp,smallSelf,smallOpp,d2,d4,d6,final"
        DispatchQueue.concurrentPerform(iterations: threads) { c in
            for g in stride(from: c, to: games, by: threads) {
                let newSeat = g % 2
                var m = Match(setup: MatchSetup(seed: seedBase &+ UInt32(g / 2), firstSeat: (g / 2) % 2,
                                                sets: setPairs[(g / 2) % setPairs.count]))
                var rows: [(ply: Int, seat: Int, f: [Double])] = []
                var diffs: [Int] = []   // seat-0 view, before each ply
                while m.phase != .finished {
                    let seat = m.currentSeat
                    rows.append((diffs.count, seat, features(m)))
                    diffs.append(m.score(seat: 0) - m.score(seat: 1))
                    let salt = UInt64(g) &* 1_000_003 &+ UInt64(m.ply)
                    _ = Self.think(seat == newSeat ? .current : .baseline, &m, level: level, salt: salt)
                    _ = m.simulateToTurnEnd()
                }
                diffs.append(m.score(seat: 0) - m.score(seat: 1))
                var local: [String] = []
                for r in rows {
                    let sign = r.seat == 0 ? 1 : -1
                    func ahead(_ k: Int) -> Int { sign * (diffs[min(r.ply + k, diffs.count - 1)] - diffs[r.ply]) }
                    let vals = r.f.map { String(format: "%.2f", $0) }.joined(separator: ",")
                    local.append("\(g),\(r.ply),\(r.seat == newSeat ? 1 : 0),\(vals),\(ahead(2)),\(ahead(4)),\(ahead(6)),\(ahead(1000))")
                }
                out.lock.lock()
                out.lines += local
                out.lock.unlock()
            }
        }
        try ([header] + out.lines).joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8)
        print("AIFEATURES wrote \(out.lines.count) rows to \(path)")
    }

    /// Diagnostic: two-ply regret. At each of the current AI's drops (in games against the
    /// baseline) compare its choice with the best drop of a very wide two-ply search, both
    /// judged by the same wide answer scan. `SIM=1 REGRET=1` (GAMES, PAR, LEVELS, SEED, AIP).
    func testRegret() throws {
        let env = ProcessInfo.processInfo.environment
        guard env["SIM"] == "1", env["REGRET"] == "1" else { throw XCTSkip("set SIM=1 REGRET=1") }
        let games = Int(env["GAMES"] ?? "8") ?? 8
        let threads = max(Int(env["PAR"] ?? "1") ?? 1, 1)
        let level = AILevel.allCases.first { "\($0)" == (env["LEVELS"] ?? "normal") } ?? .normal
        let seedBase = UInt32(env["SEED"] ?? "9000") ?? 9000
        let p = Self.profile(level)
        var wide = MatchAI.profile(.hard)
        wide.grid = 41; wide.targets = 10; wide.replyRoots = 82; wide.replyGrid = 31; wide.replyTargets = 10
        wide.deepRoots = 0; wide.budget = 1_000_000; wide.seconds = 1000
        let fine = wide
        final class Rows: @unchecked Sendable {
            let lock = NSLock()
            var regrets: [Double] = []
            var lines: [String] = []
        }
        let out = Rows()
        let setPairs = [["A", "B"], ["B", "C"], ["C", "A"], ["B", "A"], ["C", "B"], ["A", "C"]]
        DispatchQueue.concurrentPerform(iterations: threads) { c in
            for g in stride(from: c, to: games, by: threads) {
                let newSeat = g % 2
                var m = Match(setup: MatchSetup(seed: seedBase &+ UInt32(g / 2), firstSeat: (g / 2) % 2,
                                                sets: setPairs[(g / 2) % setPairs.count]))
                while m.phase != .finished {
                    let salt = UInt64(g) &* 1_000_003 &+ UInt64(m.ply)
                    guard m.currentSeat == newSeat, m.turnsLeft(seat: Seat.other(newSeat)) > 0 else {
                        _ = Self.think(m.currentSeat == newSeat ? .current : .baseline, &m, level: level, salt: salt)
                        _ = m.simulateToTurnEnd()
                        continue
                    }
                    if m.canCallHero(seat: newSeat) && MatchAI.shouldCallHero(m, profile: p) {
                        m.callHero(); _ = m.simulateToTurnEnd()
                    }
                    let mv = MatchAI.chooseMove(m, profile: p, salt: salt)
                    let best = MatchAI.search(m, profile: fine, allowSwap: true).first
                    var after = m
                    after.drop(x: mv.x, useNext: mv.useNext)
                    _ = after.simulateToTurnEnd()
                    var budget = MatchAI.Budget(left: 1_000_000)
                    var killers: [MatchAI.Reply] = []
                    let mine = MatchAI.answerValue(after, seat: newSeat, profile: fine, alpha: -.infinity, budget: &budget,
                                                   killers: &killers)
                    if let best {
                        let r = max(0, best.v - mine)
                        out.lock.lock()
                        out.regrets.append(r)
                        if r >= 30 {
                            out.lines.append(String(format: "AIREGRET game %d ply %d: chose %@ x %.0f (%.0f), best %@ x %.0f (%.0f)",
                                                    g, m.ply, mv.useNext ? "next" : "cur", mv.x, mine,
                                                    best.useNext ? "next" : "cur", best.x, best.v))
                        }
                        out.lock.unlock()
                    }
                    m = after
                }
            }
        }
        let rs = out.regrets
        for l in out.lines { print(l) }
        print(String(format: "AIREGRET %d drops: total regret %.0f (%.1f per game), %d drops 30+ (%.0f), %d drops 100+",
                     rs.count, rs.reduce(0, +), rs.reduce(0, +) / Double(max(games, 1)), rs.filter { $0 >= 30 }.count,
                     rs.filter { $0 >= 30 }.reduce(0, +), rs.filter { $0 >= 100 }.count))
    }

    /// Diagnostic: where each side's points come from (summed score swings per kind of turn).
    /// `SIM=1 BREAKDOWN=1` (GAMES, PAR, LEVELS, SEED, AIP).
    func testBreakdown() throws {
        let env = ProcessInfo.processInfo.environment
        guard env["SIM"] == "1", env["BREAKDOWN"] == "1" else { throw XCTSkip("set SIM=1 BREAKDOWN=1") }
        let games = Int(env["GAMES"] ?? "24") ?? 24
        let threads = max(Int(env["PAR"] ?? "1") ?? 1, 1)
        let level = AILevel.allCases.first { "\($0)" == (env["LEVELS"] ?? "normal") } ?? .normal
        let seedBase = UInt32(env["SEED"] ?? "9000") ?? 9000
        final class Sums: @unchecked Sendable {
            let lock = NSLock()
            /// [side: 0 new, 1 base][kind] -> (turns, swing for the mover)
            var sums: [[String: (n: Int, v: Int)]] = [[:], [:]]
        }
        let out = Sums()
        let setPairs = [["A", "B"], ["B", "C"], ["C", "A"], ["B", "A"], ["C", "B"], ["A", "C"]]
        DispatchQueue.concurrentPerform(iterations: threads) { c in
            for g in stride(from: c, to: games, by: threads) {
                let newSeat = g % 2
                var m = Match(setup: MatchSetup(seed: seedBase &+ UInt32(g / 2), firstSeat: (g / 2) % 2,
                                                sets: setPairs[(g / 2) % setPairs.count]))
                var local: [[String: (n: Int, v: Int)]] = [[:], [:]]
                while m.phase != .finished {
                    let seat = m.currentSeat
                    let salt = UInt64(g) &* 1_000_003 &+ UInt64(m.ply)
                    let before = m.score(seat: seat) - m.score(seat: Seat.other(seat))
                    let heroes = m.heroUsed[seat]
                    _ = Self.think(seat == newSeat ? .current : .baseline, &m, level: level, salt: salt)
                    let bubble = m.world.bodies.last?.tier == 0
                    let hero = m.heroUsed[seat] > heroes
                    let events = m.simulateToTurnEnd()
                    var caps = 0, overflow = 0
                    for e in events {
                        switch e {
                        case .world(.merged(let mi)) where mi.captured: caps += 1
                        case .overflow(let bs): overflow += bs.count
                        default: break
                        }
                    }
                    let swing = m.score(seat: seat) - m.score(seat: Seat.other(seat)) - before
                    var kind = hero ? "hero" : (bubble ? "bubble" : (caps >= 3 ? "chain3+" : (caps > 0 ? "capture" : "quiet")))
                    if overflow > 0 { kind += "+overflow" }
                    let side = seat == newSeat ? 0 : 1
                    let old = local[side][kind] ?? (0, 0)
                    local[side][kind] = (old.n + 1, old.v + swing)
                    let tot = local[side]["ALL"] ?? (0, 0)
                    local[side]["ALL"] = (tot.n + 1, tot.v + swing)
                    let big = swing >= 100 ? "swing>=100" : (swing <= -100 ? "swing<=-100" : "")
                    if !big.isEmpty {
                        let b = local[side][big] ?? (0, 0)
                        local[side][big] = (b.n + 1, b.v + swing)
                    }
                }
                out.lock.lock()
                for side in 0..<2 {
                    for (k, a) in local[side] {
                        let o = out.sums[side][k] ?? (0, 0)
                        out.sums[side][k] = (o.n + a.n, o.v + a.v)
                    }
                }
                out.lock.unlock()
            }
        }
        for side in 0..<2 {
            for k in out.sums[side].keys.sorted() {
                let a = out.sums[side][k]!
                print(String(format: "AIBREAK %@ %-18@ turns %4d  swing total %+6d  per turn %+6.1f", side == 0 ? "new " : "base",
                             k, a.n, a.v, Double(a.v) / Double(max(a.n, 1))))
            }
        }
    }

    /// Diagnostic: how often the baseline's actual answer hurts more than the current AI's search
    /// predicted, and whether a much finer answer scan (61 positions per piece, hero included)
    /// would have seen it. `SIM=1 SURPRISE=1` (GAMES, PAR, LEVELS, SEED; use AIP="deepRoots=0").
    func testSurprise() throws {
        let env = ProcessInfo.processInfo.environment
        guard env["SIM"] == "1", env["SURPRISE"] == "1" else { throw XCTSkip("set SIM=1 SURPRISE=1") }
        let games = Int(env["GAMES"] ?? "8") ?? 8
        let threads = max(Int(env["PAR"] ?? "1") ?? 1, 1)
        let level = AILevel.allCases.first { "\($0)" == (env["LEVELS"] ?? "normal") } ?? .normal
        let seedBase = UInt32(env["SEED"] ?? "9000") ?? 9000
        let p = Self.profile(level)
        final class Rows: @unchecked Sendable {
            let lock = NSLock()
            var rows: [(pred: Double, actual: Double, fine: Double)] = []
        }
        let out = Rows()
        let setPairs = [["A", "B"], ["B", "C"], ["C", "A"], ["B", "A"], ["C", "B"], ["A", "C"]]
        DispatchQueue.concurrentPerform(iterations: threads) { c in
            for g in stride(from: c, to: games, by: threads) {
                let newSeat = g % 2
                var m = Match(setup: MatchSetup(seed: seedBase &+ UInt32(g / 2), firstSeat: (g / 2) % 2,
                                                sets: setPairs[(g / 2) % setPairs.count]))
                while m.phase != .finished {
                    let salt = UInt64(g) &* 1_000_003 &+ UInt64(m.ply)
                    guard m.currentSeat == newSeat, m.turnsLeft(seat: Seat.other(newSeat)) > 0 else {
                        _ = Self.think(m.currentSeat == newSeat ? .current : .baseline, &m, level: level, salt: salt)
                        _ = m.simulateToTurnEnd()
                        continue
                    }
                    if m.canCallHero(seat: newSeat) && MatchAI.shouldCallHero(m, profile: p) {
                        m.callHero(); _ = m.simulateToTurnEnd()
                    }
                    guard let pick = MatchAI.search(m, profile: p, allowSwap: true).first else { break }
                    m.drop(x: pick.x, useNext: pick.useNext)
                    _ = m.simulateToTurnEnd()
                    guard m.phase == .aiming, m.currentSeat != newSeat else { continue }
                    // The finest scan of the opponent's answers.
                    var starts = [m]
                    if m.canCallHero(seat: m.currentSeat) {
                        var h = m
                        h.callHero(); _ = h.simulateToTurnEnd()
                        if h.phase == .aiming && h.currentSeat == m.currentSeat { starts.append(h) }
                    }
                    var fine = Double.infinity
                    for st in starts {
                        for useNext in [false, true] {
                            let tier = max(useNext ? st.nextPiece(seat: st.currentSeat) : st.currentPiece(seat: st.currentSeat), 1)
                            for x in MatchAI.gridPositions(st, tier: tier, count: 61) {
                                var r = st
                                r.drop(x: x, useNext: useNext)
                                _ = r.simulateToTurnEnd()
                                fine = min(fine, MatchAI.evaluate(r, seat: newSeat, profile: p))
                            }
                        }
                    }
                    let salt2 = UInt64(g) &* 1_000_003 &+ UInt64(m.ply)
                    _ = Self.think(.baseline, &m, level: level, salt: salt2)
                    _ = m.simulateToTurnEnd()
                    let actual = MatchAI.evaluate(m, seat: newSeat, profile: p)
                    out.lock.lock()
                    out.rows.append((pick.v, actual, fine))
                    out.lock.unlock()
                }
            }
        }
        let rows = out.rows
        let n = Double(max(rows.count, 1))
        let surprised = rows.filter { $0.actual < $0.pred - 30 }
        let seen = surprised.filter { $0.fine <= $0.actual + 10 }
        print(String(format: "AISURPRISE %d moves: mean(pred-actual) %.1f  mean(pred-fine) %.1f", rows.count,
                     rows.map { $0.pred - $0.actual }.reduce(0, +) / n, rows.map { $0.pred - $0.fine }.reduce(0, +) / n))
        print(String(format: "AISURPRISE answers 30+ worse than predicted: %d (lost %.0f in total); a fine scan saw %d of them (%.0f)",
                     surprised.count, surprised.map { $0.pred - $0.actual }.reduce(0, +), seen.count,
                     seen.map { $0.pred - $0.actual }.reduce(0, +)))
        let fineWorse = rows.filter { $0.fine < $0.pred - 30 }
        print("AISURPRISE moves where the fine scan finds an answer 30+ worse than predicted: \(fineWorse.count)")
    }

    /// The shape of `MatchTests.testHardAIBeatsRandomMostOfTheTime` over more seeds: the AI
    /// (no hero calls) against uniformly random drops. `SIM=1 RANDOM=1`; GAMES (default 24),
    /// LEVELS, TURNS (default 16). Seeds 100... as in the unit test, so its 6 games come first.
    func testAgainstRandom() throws {
        let env = ProcessInfo.processInfo.environment
        guard env["SIM"] == "1", env["RANDOM"] == "1" else { throw XCTSkip("set SIM=1 RANDOM=1") }
        let games = Int(env["GAMES"] ?? "24") ?? 24
        let turns = Int(env["TURNS"] ?? "16") ?? 16
        let threads = max(Int(env["PAR"] ?? "1") ?? 1, 1)
        let levels = (env["LEVELS"] ?? "normal").split(separator: ",").compactMap { name -> AILevel? in
            AILevel.allCases.first { "\($0)" == name }
        }
        if let gs = env["TRACE"], let g = Int(gs), let level = levels.first {
            let p = Self.profile(level)
            var m = Match(setup: MatchSetup(seed: UInt32(100 + g), firstSeat: g % 2, sets: ["A", "B"], turnsEach: turns))
            var rng = SplitMix64(seed: UInt64(g))
            while m.phase != .finished {
                Self.traceTurn(&m, newSeat: 0) { (mm: inout Match) in
                    if mm.currentSeat == 0 {
                        let mv = MatchAI.chooseMove(mm, profile: p, salt: UInt64(g))
                        mm.drop(x: mv.x, useNext: mv.useNext)
                    } else {
                        mm.drop(x: rng.nextDouble() * 360)
                    }
                }
            }
            print("TRACE final \(m.scores)")
            return
        }
        for level in levels {
            let p = Self.profile(level)
            let results = Results()
            DispatchQueue.concurrentPerform(iterations: threads) { c in
                for g in stride(from: c, to: games, by: threads) {
                    var m = Match(setup: MatchSetup(seed: UInt32(100 + g), firstSeat: g % 2, sets: ["A", "B"],
                                                    turnsEach: turns))
                    var rng = SplitMix64(seed: UInt64(g))
                    while m.phase != .finished {
                        if m.currentSeat == 0 {
                            let mv = MatchAI.chooseMove(m, profile: p, salt: UInt64(g))
                            m.drop(x: mv.x, useNext: mv.useNext)
                        } else {
                            m.drop(x: rng.nextDouble() * 360)
                        }
                        _ = m.simulateToTurnEnd()
                    }
                    var r = Game()
                    r.result = m.winner == 0 ? 1 : (m.winner == nil ? 0 : -1)
                    r.margin = m.score(seat: 0) - m.score(seat: 1)
                    results.lock.lock()
                    results.games[g] = r
                    results.lock.unlock()
                }
            }
            var line = "", wins = 0, firstSix = 0
            for g in 0..<games {
                guard let r = results.games[g] else { continue }
                line += r.result > 0 ? "W" : (r.result < 0 ? "L" : "D")
                if r.result > 0 { wins += 1; if g < 6 { firstSix += 1 } }
            }
            let margins = (0..<games).compactMap { results.games[$0]?.margin }
            print("AIRANDOM \(level): \(wins)/\(games) won (unit-test games: \(firstSix)/6)  \(line)  margins \(margins)")
        }
    }
}

/// Think-time benchmark on mid-game positions. Run with
/// `SIM=1 swift test -c release --filter AIThinkTime`.
final class AIThinkTime: XCTestCase {
    /// Positions after `plies` drops of baseline self play (easy play leaves busier jars,
    /// closer to what a human leaves behind).
    static func positions(plies: [Int], seeds: [UInt32], level: AILevel = .normal) -> [Match] {
        var out: [Match] = []
        for seed in seeds {
            var m = Match(setup: MatchSetup(seed: seed, firstSeat: Int(seed % 2), sets: ["A", "B"]))
            var ply = 0
            while m.phase != .finished && ply <= (plies.max() ?? 0) {
                if plies.contains(ply) { out.append(m) }
                let mv = BaselineAI.chooseMove(m, level: level, salt: UInt64(seed) &+ UInt64(ply))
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
            + Self.positions(plies: [16, 26, 36, 46], seeds: [14, 15, 16], level: .easy)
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
        let env = ProcessInfo.processInfo.environment
        let levels = (env["LEVELS"] ?? "easy,normal,hard").split(separator: ",").compactMap { name -> AILevel? in
            AILevel.allCases.first { "\($0)" == name }
        }
        // Every third position: the side to move has a full hero meter (the slowest turns).
        let positions = ps.enumerated().map { i, p -> Match in
            guard i % 3 == 2 else { return p }
            var m = p
            var snap = m.snapshot()
            snap.heroMeter[m.currentSeat] = Match.heroMax
            m.apply(snap)
            return m
        }
        for level in levels {
            var times: [Double] = [], baseTimes: [Double] = []
            let prof = AIStrengthSimulation.profile(level)
            for (i, p) in positions.enumerated() {
                start = Date()
                var m = p
                if m.canCallHero(seat: m.currentSeat)
                    && (level == .easy || AIStrengthSimulation.heroDecision(m, level: level, profile: prof, salt: UInt64(i))) {
                    m.callHero(); _ = m.simulateToTurnEnd()
                }
                _ = MatchAI.chooseMove(m, profile: prof, salt: UInt64(i))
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

final class AIBehaviourTests: XCTestCase {
    /// A position where the opponent's character sits exposed and we hold the same tier.
    func capturePosition(seed: UInt32) -> (Match, victimId: Int, victimValue: Int) {
        var m = Match(setup: MatchSetup(seed: seed, firstSeat: 0, sets: ["A", "B"], skillsEnabled: false,
                                        bubbleEveryBags: 0))
        let cfg = m.world.config
        let t = m.currentPiece(seat: 0)
        let filler = t >= 3 ? 1 : 4
        var snap = m.snapshot()
        let rv = cfg.radius(t), rf = cfg.radius(filler)
        snap.bodies = [
            Body(id: 1, tier: t, owner: 1, pos: Vec2(cfg.width - rv - 2, rv), radius: rv, targetRadius: rv),
            Body(id: 2, tier: filler, owner: 0, pos: Vec2(rf + 2, rf), radius: rf, targetRadius: rf),
            Body(id: 3, tier: filler + 1, owner: 1, pos: Vec2(cfg.width / 2, cfg.radius(filler + 1)),
                 radius: cfg.radius(filler + 1), targetRadius: cfg.radius(filler + 1)),
        ]
        snap.nextId = 4
        m.apply(snap)
        return (m, 1, Tier.value(t))
    }

    func testNormalAndHardTakeAnExposedCapture() {
        for level in [AILevel.normal, .hard] {
            for seed: UInt32 in [3, 4] {
                let (m, victim, _) = capturePosition(seed: seed)
                let mv = MatchAI.chooseMove(m, level: level, salt: 1)
                var after = m
                after.drop(x: mv.x, useNext: mv.useNext)
                _ = after.simulateToTurnEnd()
                XCTAssertNil(after.world.body(id: victim), "\(level) seed \(seed) should capture the exposed piece")
                XCTAssertGreaterThan(after.score(seat: 0), after.score(seat: 1))
            }
        }
    }

    func testEveryLevelReturnsAPlayableMoveAtTheLastTurn() {
        var m = Match(setup: MatchSetup(seed: 21, sets: ["C", "A"], turnsEach: 3))
        var rng = SplitMix64(seed: 21)
        while m.turnsLeft(seat: 0) + m.turnsLeft(seat: 1) > 1 {
            m.drop(x: 40 + rng.nextDouble() * 280)
            _ = m.simulateToTurnEnd()
        }
        for level in AILevel.allCases {
            let mv = MatchAI.chooseMove(m, level: level, salt: 2)
            let tier = max(mv.useNext ? m.nextPiece(seat: m.currentSeat) : m.currentPiece(seat: m.currentSeat), 1)
            XCTAssertEqual(mv.x, m.world.config.clampDropX(mv.x, tier: tier))
        }
    }
}
