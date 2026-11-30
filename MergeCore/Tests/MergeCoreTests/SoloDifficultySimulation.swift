import Foundation
import XCTest
@testable import MergeCore

/// Solo difficulty report: a look-ahead bot and a random bot play solo games.
/// Run with `SIM=1 swift test -c release --filter SoloDifficultySimulation`.
/// Env: GAMES (seeds, default 40), CAP (max drops per game, default 400), BOTS ("smart,random").
final class SoloDifficultySimulation: XCTestCase {
    struct Run: Sendable {
        var drops = 0
        var score = 0
        var highestTier = 0
        var seconds = 0.0
        var capped = false
        var heroes = 0
    }

    enum Bot: String { case smart, random }

    static func makeGame(set: String, seed: UInt64) -> SoloGame {
        SoloGame(set: set, seed: seed)
    }

    // MARK: - Pacing

    /// Lets the jar settle after a drop, like a player waiting for the pile before aiming again
    /// (hurrying when something is already over the line).
    static func wait(_ g: inout SoloGame, maxWait: Double) -> Double {
        var t = 0.0
        let dt = 1.0 / 30
        repeat {
            _ = g.advance(dt)
            t += dt
            if g.isOver { break }
            if g.canDrop && (g.world.isSettled || g.dangerTime > 0) { break }
        } while t < maxWait
        return t
    }

    // MARK: - Smart bot

    static func candidates(_ g: SoloGame, count: Int) -> [Double] {
        let cfg = g.world.config
        let r = cfg.radius(max(g.current, 1))
        let lo = r + 1, hi = cfg.width - r - 1
        return (0..<count).map { lo + (hi - lo) * Double($0) / Double(count - 1) }
    }

    /// Higher is better: low stack, nothing over the line, same tiers touching, few bodies.
    static func evaluate(_ g: SoloGame) -> Double {
        if g.isOver { return -1_000_000 }
        let line = g.world.config.dangerLineY
        let bodies = g.world.bodies
        var v = 0.0
        var maxTop = 0.0
        for b in bodies {
            maxTop = max(maxTop, b.top)
            if b.top > line { v -= 600 }
        }
        let h = max(0, maxTop - (line - 220))
        v -= h * h * 0.01
        v -= g.dangerTime * 500
        v -= Double(bodies.count) * 1.5
        for i in bodies.indices {
            let a = bodies[i]
            guard a.tier > 0 else { continue }
            for j in (i + 1)..<max(bodies.count, i + 1) where bodies[j].tier == a.tier {
                let b = bodies[j]
                let rs = a.targetRadius + b.targetRadius + 8
                if (a.pos - b.pos).lengthSquared <= rs * rs { v += Double(a.tier) * 1.5 }
            }
        }
        return v
    }

    static func lookahead(_ g: SoloGame, x: Double) -> Double {
        var c = g
        guard c.drop(at: x) != nil else { return -.infinity }
        var gain = 0.0
        var t = 0.0
        let dt = 1.0 / 30
        while t < 1.6 {
            for e in c.advance(dt) {
                if case .world(.merged(let m)) = e { gain += Double(m.tier) * 3 + Double(max(m.chain - 1, 0)) * 2 }
                if case .world(.graduated) = e { gain += 60 }
            }
            t += dt
            if c.isOver { break }
            if t >= 0.5 && c.world.isSettled { break }
        }
        return evaluate(c) + gain
    }

    static func smartX(_ g: SoloGame) -> Double {
        var best = 180.0, bestV = -Double.infinity
        for x in candidates(g, count: 15) {
            let v = lookahead(g, x: x)
            if v > bestV { bestV = v; best = x }
        }
        return best
    }

    static func shouldCallHero(_ g: SoloGame) -> Bool {
        guard g.canCallHero else { return false }
        let line = g.world.config.dangerLineY
        let top = g.world.bodies.map(\.top).max() ?? 0
        return g.dangerTime > 0 || top > line - 90
    }

    // MARK: - Games

    static func play(_ bot: Bot, set: String, seed: UInt64, cap: Int) -> Run {
        var g = makeGame(set: set, seed: seed)
        var rng = SplitMix64(seed: seed &* 31 &+ 7)
        var run = Run()
        while !g.isOver && g.drops < cap {
            switch bot {
            case .smart:
                if shouldCallHero(g) { _ = g.callHero(); run.heroes += 1 }
                g.drop(at: smartX(g))
            case .random:
                if g.canCallHero { _ = g.callHero(); run.heroes += 1 }
                g.drop(at: rng.nextDouble() * g.world.config.width)
            }
            run.seconds += wait(&g, maxWait: 2.0)
        }
        // Finish off a pending overflow so the drop count is the true survival.
        var extra = 0.0
        while !g.isOver && g.dangerTime > 0 && extra < 5 { _ = g.advance(1.0 / 30); extra += 1.0 / 30 }
        run.capped = !g.isOver
        run.drops = g.drops
        run.score = g.score
        run.highestTier = g.highestTier
        return run
    }

    final class Box: @unchecked Sendable {
        let lock = NSLock()
        var runs: [Int: Run] = [:]
        func put(_ i: Int, _ r: Run) { lock.lock(); runs[i] = r; lock.unlock() }
    }

    static func report(_ bot: Bot, games: Int, cap: Int, label: String) {
        let box = Box()
        let sets = ["A", "B", "C"]
        DispatchQueue.concurrentPerform(iterations: games) { i in
            box.put(i, play(bot, set: sets[i % 3], seed: UInt64(20_000 + i * 7919), cap: cap))
        }
        let runs = (0..<games).compactMap { box.runs[$0] }
        func avg(_ a: [Double]) -> Double { a.isEmpty ? 0 : a.reduce(0, +) / Double(a.count) }
        func median(_ a: [Double]) -> Double {
            let s = a.sorted()
            return s.isEmpty ? 0 : (s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2)
        }
        let drops = runs.map { Double($0.drops) }
        let scores = runs.map { Double($0.score) }
        func share(_ t: Int) -> Double { Double(runs.filter { $0.highestTier >= t }.count) / Double(max(runs.count, 1)) }
        let tiers = (1...12).map { t in runs.filter { $0.highestTier == t }.count }
        // Real time: simulated settle time plus ~1 s of aiming per drop.
        let minutes = runs.map { ($0.seconds + Double($0.drops) * 1.0) / 60 }
        print("SOLO [\(label)] \(bot.rawValue) bot, \(runs.count) games, cap \(cap) drops")
        print(String(format: "  drops survived: avg %.1f  median %.0f  min %.0f  max %.0f  (capped %d)",
                     avg(drops), median(drops), drops.min() ?? 0, drops.max() ?? 0, runs.filter(\.capped).count))
        print(String(format: "  final score:    avg %.0f  median %.0f  max %.0f", avg(scores), median(scores), scores.max() ?? 0))
        print(String(format: "  highest tier:   avg %.2f  reach>=10 %.2f  >=11 %.2f  12 %.2f   hist %@",
                     avg(runs.map { Double($0.highestTier) }), share(10), share(11), share(12), tiers.description))
        print(String(format: "  heroes/game %.1f   est. duration avg %.1f min (median %.1f)",
                     avg(runs.map { Double($0.heroes) }), avg(minutes), median(minutes)))
    }

    func testSoloDifficultyReport() throws {
        let env = ProcessInfo.processInfo.environment
        guard env["SIM"] == "1" else { throw XCTSkip("set SIM=1") }
        let games = Int(env["GAMES"] ?? "") ?? 40
        let cap = Int(env["CAP"] ?? "") ?? 400
        let bots = (env["BOTS"] ?? "smart,random").split(separator: ",").compactMap { Bot(rawValue: String($0)) }
        for bot in bots { Self.report(bot, games: games, cap: cap, label: env["LABEL"] ?? "current") }
    }
}
