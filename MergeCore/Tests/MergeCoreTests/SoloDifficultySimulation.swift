import Foundation
import XCTest
@testable import MergeCore

/// Solo difficulty report: a look-ahead bot and a random bot play solo games.
/// Run with `SIM=1 swift test -c release --filter SoloDifficultySimulation` (add RULES=classic for the old rules).
/// Env: GAMES (seeds, default 40), CAP (max drops per game, default 1500), BOTS ("smart,random", or spam).
final class SoloDifficultySimulation: XCTestCase {
    struct Run: Sendable {
        var drops = 0
        var score = 0
        var highestTier = 0
        var seconds = 0.0
        var capped = false
        var heroes = 0
    }

    /// smart: look-ahead bot; random: random x, waits for the pile like the smart bot;
    /// spam: random x as fast as the drop cooldown allows (a frantic tapper).
    enum Bot: String { case smart, random, spam }

    /// RULES=classic|standard picks the preset; DANGER, GRACE, HEROMAX, HEROMIN, BUBBLE, SCALE, SUBJ and STRICT
    /// override single fields for tuning experiments.
    static func rules(_ env: [String: String]) -> SoloRules {
        var r = env["RULES"] == "classic" ? SoloRules.classic : SoloRules.standard
        if let v = env["DANGER"].flatMap(Double.init) { r.dangerSeconds = v }
        if let v = env["GRACE"].flatMap(Double.init) { r.newPieceGrace = v }
        if let v = env["HEROMAX"].flatMap(Int.init) { r.heroMax = v }
        if let v = env["HEROMIN"].flatMap(Int.init) { r.heroMinTier = v }
        if let v = env["BUBBLE"].flatMap(Int.init) { r.bubbleEveryBags = v }
        if let v = env["SCALE"].flatMap(Double.init) { r.sizeScale = v }
        if let v = env["SUBJ"].flatMap(Int.init) { r.subjugateMaxTier = v }
        if let v = env["STRICT"] { r.strictImmunity = v == "1" }
        return r
    }

    static func makeGame(set: String, seed: UInt64, rules: SoloRules) -> SoloGame {
        SoloGame(set: set, seed: seed, rules: rules)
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

    static func play(_ bot: Bot, set: String, seed: UInt64, cap: Int, rules: SoloRules) -> Run {
        var g = makeGame(set: set, seed: seed, rules: rules)
        var rng = SplitMix64(seed: seed &* 31 &+ 7)
        var run = Run()
        while !g.isOver && g.drops < cap {
            switch bot {
            case .smart:
                if shouldCallHero(g) { _ = g.callHero(); run.heroes += 1 }
                g.drop(at: smartX(g))
            case .random, .spam:
                if g.canCallHero { _ = g.callHero(); run.heroes += 1 }
                g.drop(at: rng.nextDouble() * g.world.config.width)
            }
            if bot == .spam {
                repeat { _ = g.advance(1.0 / 60); run.seconds += 1.0 / 60 } while !g.isOver && !g.canDrop
            } else {
                run.seconds += wait(&g, maxWait: 2.0)
            }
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

    static func report(_ bot: Bot, games: Int, cap: Int, label: String, rules: SoloRules) {
        let box = Box()
        let sets = ["A", "B", "C"]
        DispatchQueue.concurrentPerform(iterations: games) { i in
            box.put(i, play(bot, set: sets[i % 3], seed: UInt64(20_000 + i * 7919), cap: cap, rules: rules))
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
        // Real time: simulated time plus ~1 s of aiming per drop (the tapper does not aim).
        let aim = bot == .spam ? 0.0 : 1.0
        let minutes = runs.map { ($0.seconds + Double($0.drops) * aim) / 60 }
        print("SOLO [\(label)] \(bot.rawValue) bot, \(runs.count) games, cap \(cap) drops")
        print(String(format: "  drops survived: avg %.1f  median %.0f  min %.0f  max %.0f  (capped %d)",
                     avg(drops), median(drops), drops.min() ?? 0, drops.max() ?? 0, runs.filter(\.capped).count))
        print(String(format: "  final score:    avg %.0f  median %.0f  max %.0f", avg(scores), median(scores), scores.max() ?? 0))
        print(String(format: "  highest tier:   avg %.2f  reach>=10 %.2f  >=11 %.2f  12 %.2f   hist %@",
                     avg(runs.map { Double($0.highestTier) }), share(10), share(11), share(12), tiers.description))
        print(String(format: "  heroes/game %.1f   est. duration avg %.1f min (median %.1f)",
                     avg(runs.map { Double($0.heroes) }), avg(minutes), median(minutes)))
        for (k, set) in sets.enumerated() {
            let rs = (0..<games).filter { $0 % 3 == k }.compactMap { box.runs[$0] }
            print(String(format: "  set %@: drops avg %.1f median %.0f  score avg %.0f  tier avg %.2f  tier12 %d/%d",
                         set, avg(rs.map { Double($0.drops) }), median(rs.map { Double($0.drops) }),
                         avg(rs.map { Double($0.score) }), avg(rs.map { Double($0.highestTier) }),
                         rs.filter { $0.highestTier >= 12 }.count, rs.count))
        }
    }

    func testSoloDifficultyReport() throws {
        let env = ProcessInfo.processInfo.environment
        guard env["SIM"] == "1" else { throw XCTSkip("set SIM=1") }
        let games = Int(env["GAMES"] ?? "") ?? 40
        let cap = Int(env["CAP"] ?? "") ?? 1500
        let bots = (env["BOTS"] ?? "smart,random").split(separator: ",").compactMap { Bot(rawValue: String($0)) }
        let rules = Self.rules(env)
        let label = env["LABEL"] ?? (env["RULES"] ?? "standard")
        print("SOLO rules [\(label)]: \(rules)")
        for bot in bots { Self.report(bot, games: games, cap: cap, label: label, rules: rules) }
    }
}

/// Solo-only difficulty rules: the shared jar and versus are untouched, old saves still load.
final class SoloRulesTests: XCTestCase {
    func testSoloUsesItsOwnJarAndRules() {
        let g = SoloGame(set: "A", seed: 1)
        XCTAssertEqual(g.rules, .standard)
        XCTAssertEqual(g.world.config.sizeScale, SoloRules.standard.sizeScale)
        XCTAssertEqual(g.bag.bubbleEveryBags, SoloRules.standard.bubbleEveryBags)
        XCTAssertEqual(SoloGame.heroMax, SoloRules.standard.heroMax)
        // Versus and the shared jar are untouched.
        XCTAssertEqual(JarConfig.standard.sizeScale, 1)
        XCTAssertEqual(MatchSetup.defaultSizeScale, 1.3)
        XCTAssertEqual(Bag.template, [1, 1, 1, 2, 2, 2, 3, 3, 4, 5])
    }

    func testSoloIsHarderThanClassic() {
        let r = SoloRules.standard, c = SoloRules.classic
        XCTAssertLessThan(r.dangerSeconds, c.dangerSeconds)
        XCTAssertLessThan(r.newPieceGrace, c.newPieceGrace)
        XCTAssertGreaterThan(r.sizeScale, c.sizeScale)
        XCTAssertGreaterThan(r.heroMax, c.heroMax)
        XCTAssertGreaterThan(r.bubbleEveryBags, c.bubbleEveryBags)
        XCTAssertGreaterThan(r.heroMinTier, c.heroMinTier)
        XCTAssertLessThan(r.subjugateMaxTier, c.subjugateMaxTier)
        XCTAssertTrue(r.strictImmunity)
    }

    func testClassicRulesRoundTrip() throws {
        var g = SoloGame(set: "C", seed: 8, rules: .classic)
        for i in 0..<12 {
            if g.canDrop { g.drop(at: Double(40 + (i * 53) % 280)) }
            for _ in 0..<40 { _ = g.advance(1.0 / 60) }
        }
        var r = try JSONDecoder().decode(SoloGame.self, from: JSONEncoder().encode(g))
        XCTAssertEqual(r.rules, .classic)
        XCTAssertEqual(r.world.config.sizeScale, 1)
        var a = g
        a.drop(at: 200); r.drop(at: 200)
        for _ in 0..<120 { _ = a.advance(1.0 / 60); _ = r.advance(1.0 / 60) }
        XCTAssertEqual(a.world.bodies, r.world.bodies)
        XCTAssertEqual(a.score, r.score)
    }

    /// Set B: a new 7 (讨伐) next to an 8 and a 4. Solo now knocks out the 4 and keeps the 8.
    func subjugateTarget(rules: SoloRules) throws -> (removed: [Int], left: [Int]) {
        let cfg = rules.jarConfig
        var w = World(config: cfg, skills: .standard, ownerSets: ["B"])
        let r6 = cfg.radius(6), r8 = cfg.radius(8), r4 = cfg.radius(4)
        w.spawn(tier: 8, owner: 0, at: Vec2(180 - r6 - r8 - 5, r8))
        w.spawn(tier: 4, owner: 0, at: Vec2(180 + r6 + r4 + 5, r4))
        w.spawn(tier: 6, owner: 0, at: Vec2(180, r6))
        w.spawn(tier: 6, owner: 0, at: Vec2(180, r6 * 3 + 0.5))
        var obj = try XCTUnwrap(JSONSerialization.jsonObject(
            with: JSONEncoder().encode(SoloGame(set: "B", seed: 1, rules: rules))) as? [String: Any])
        obj["world"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(w))
        var g = try JSONDecoder().decode(SoloGame.self, from: JSONSerialization.data(withJSONObject: obj))
        var removed: [Int] = []
        var banked = 0
        for _ in 0..<30 {
            for e in g.advance(1.0 / 60) {
                if case .world(.skill(let s)) = e, s.skill == .subjugate {
                    removed += s.removed.map(\.tier)
                    banked += s.banked
                }
            }
        }
        XCTAssertEqual(banked, removed.reduce(0) { $0 + Tier.value($1) })
        return (removed, g.world.bodies.map(\.tier).sorted())
    }

    func testSoloSubjugateIsCapped() throws {
        XCTAssertTrue(Skill.subjugate.soloText.contains("\(SoloRules.standard.subjugateMaxTier) 级以下"))
        let capped = try subjugateTarget(rules: .standard)
        XCTAssertEqual(capped.removed, [4])
        XCTAssertEqual(capped.left, [7, 8])
        let classic = try subjugateTarget(rules: .classic)
        XCTAssertEqual(classic.removed, [8])
        XCTAssertEqual(classic.left, [4, 7])
    }

    /// Tapping as fast as possible in one spot keeps making 守护 (set A, tier 6). Its immunity used to
    /// restart on every one and clear the danger clock, so the pile could grow far over the top line
    /// without ever losing.
    func spamOneSpot(rules: SoloRules, seconds: Double) -> SoloGame {
        var g = SoloGame(set: "A", seed: 21, config: .standard, rules: rules)
        for i in 0..<15 {
            if g.canDrop { g.drop(at: Double(30 + (i * 41) % 300)) }
            for _ in 0..<40 { _ = g.advance(1.0 / 60) }
        }
        var t = 0.0
        while !g.isOver && t < seconds {
            if g.canDrop { g.drop(at: 180) }
            _ = g.advance(1.0 / 60)
            t += 1.0 / 60
        }
        return g
    }

    func testGuardianImmunityDoesNotChainForever() {
        var lenient = SoloRules.standard
        lenient.strictImmunity = false
        let old = spamOneSpot(rules: lenient, seconds: 300)
        XCTAssertFalse(old.isOver, "chained immunity survives 600 drops in one spot")
        XCTAssertGreaterThan(old.world.bodies.map(\.top).max() ?? 0, 640, "far over the line (540)")
        let now = spamOneSpot(rules: .standard, seconds: 300)
        XCTAssertTrue(now.isOver, "the pile crossed the line once immunity ran out")
        XCTAssertLessThan(now.drops, old.drops)
    }

    /// A save written before `rules` existed loads and continues under the current rules
    /// (in the jar it was started in).
    func testSaveFromBeforeSoloRulesStillLoads() throws {
        var g = SoloGame(set: "A", seed: 21, config: .standard, rules: .classic)
        for i in 0..<15 {
            if g.canDrop { g.drop(at: Double(30 + (i * 41) % 300)) }
            for _ in 0..<40 { _ = g.advance(1.0 / 60) }
        }
        var obj = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(g)) as? [String: Any])
        obj["rules"] = nil
        let old = try JSONSerialization.data(withJSONObject: obj)
        var r = try JSONDecoder().decode(SoloGame.self, from: old)
        XCTAssertEqual(r.rules, .standard)
        XCTAssertEqual(r.score, g.score)
        XCTAssertEqual(r.drops, g.drops)
        XCTAssertEqual(r.current, g.current)
        XCTAssertEqual(r.next, g.next)
        XCTAssertEqual(r.world.bodies.count, g.world.bodies.count)
        XCTAssertEqual(r.world.config.sizeScale, 1, "the saved jar keeps its piece size")
        XCTAssertEqual(r.bag.bubbleEveryBags, SoloRules.standard.bubbleEveryBags)
        XCTAssertLessThanOrEqual(r.heroMeter, SoloGame.heroMax)
        var t = 0.0
        while !r.isOver && t < 900 {
            if r.canDrop { r.drop(at: 180) }
            _ = r.advance(1.0 / 60)
            t += 1.0 / 60
        }
        XCTAssertTrue(r.isOver)
        XCTAssertGreaterThan(r.drops, g.drops)
    }
}
