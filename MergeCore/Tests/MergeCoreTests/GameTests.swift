import Foundation
import XCTest
@testable import MergeCore

final class BagTests: XCTestCase {
    func testBagCompositionAndBubbles() {
        var bag = Bag(seed: 99, bubbleEveryBags: 2)
        var counts = [Int: Int]()
        var firstTwo = [bag.current, bag.next]
        for _ in 0..<40 { counts[bag.take(), default: 0] += 1 }
        XCTAssertFalse(firstTwo.contains(0), "never open with a bubble")
        firstTwo.removeAll()
        // 40 pieces = 4 bags: 2 bubbles, tier1 = 4*3-2
        XCTAssertEqual(counts[0], 2)
        XCTAssertEqual(counts[1], 10)
        XCTAssertEqual(counts[2], 12)
        XCTAssertEqual(counts[3], 8)
        XCTAssertEqual(counts[4], 4)
        XCTAssertEqual(counts[5], 4)
    }

    func testBagDeterministic() {
        var a = Bag(seed: 5), b = Bag(seed: 5)
        for _ in 0..<30 { XCTAssertEqual(a.take(), b.take()) }
    }
}

final class SkillTests: XCTestCase {
    /// Places two same-tier pieces of `seat` so they merge into `tier` next to `others`.
    func world(sets: [String], mergeOwner: Int) -> World {
        var w = World(skills: .standard, ownerSets: sets)
        w.mergeOwner = mergeOwner
        return w
    }

    func merge(into tier: Int, owner: Int, at x: Double, _ w: inout World) -> [WorldEvent] {
        w.spawn(tier: tier - 1, owner: owner, at: Vec2(x, Tier.radius(tier - 1)))
        w.spawn(tier: tier - 1, owner: owner, at: Vec2(x, Tier.radius(tier - 1) * 3 + 0.5))
        var ev: [WorldEvent] = []
        for _ in 0..<240 { ev += w.step() }
        return ev
    }

    func skillEvents(_ ev: [WorldEvent]) -> [SkillEvent] {
        ev.compactMap { if case .skill(let s) = $0 { return s } else { return nil } }
    }

    func testSpotlightStealsNearestOpponent() {
        var w = world(sets: ["A", "B"], mergeOwner: 0)
        let victim = w.spawn(tier: 3, owner: 1, at: Vec2(260, Tier.radius(3)))
        let ev = merge(into: 7, owner: 0, at: 120, &w)   // A tier 7 = 飞鼠 抢镜
        XCTAssertEqual(skillEvents(ev).first?.skill, .spotlight)
        XCTAssertEqual(w.body(id: victim)?.owner, 0)
    }

    func testGuardianBlocksOpponentMerge() {
        var w = world(sets: ["A", "B"], mergeOwner: 0)
        w.ply = 4
        let mine = w.spawn(tier: 2, owner: 0, at: Vec2(210, Tier.radius(2)))
        let ev = merge(into: 6, owner: 0, at: 150, &w)   // A tier 6 = 狮萨 守护
        XCTAssertEqual(skillEvents(ev).first?.skill, .guardian)
        XCTAssertGreaterThanOrEqual(w.body(id: mine)?.shieldUntilPly ?? -1, 5)
        // Opponent's turn: dropping a tier 2 onto the shielded piece must not merge it.
        w.mergeOwner = 1
        w.ply = 5
        w.spawn(tier: 2, owner: 1, at: Vec2(w.body(id: mine)!.pos.x, 200))
        for _ in 0..<240 { _ = w.step() }
        XCTAssertEqual(w.body(id: mine)?.owner, 0)
        XCTAssertEqual(w.body(id: mine)?.tier, 2)
    }

    func testSubjugateRemovesTouchingOpponent() {
        var w = world(sets: ["B", "A"], mergeOwner: 0)
        let target = w.spawn(tier: 5, owner: 1, at: Vec2(200, Tier.radius(5)))
        let ev = merge(into: 7, owner: 0, at: 110, &w)   // B tier 7 = 海獭师傅 讨伐
        let s = skillEvents(ev).first
        XCTAssertEqual(s?.skill, .subjugate)
        XCTAssertNil(w.body(id: target))
        XCTAssertEqual(s?.banked, Tier.value(5))
    }

    func testFeastEatsSmallPieces() {
        var w = world(sets: ["C", "A"], mergeOwner: 0)
        w.spawn(tier: 1, owner: 1, at: Vec2(190, Tier.radius(1)))
        w.spawn(tier: 2, owner: 0, at: Vec2(300, Tier.radius(2)))
        let ev = merge(into: 7, owner: 0, at: 120, &w)   // C tier 7 = 栗子馒头 开饭
        let s = skillEvents(ev).first
        XCTAssertEqual(s?.skill, .feast)
        XCTAssertGreaterThan(s?.removed.count ?? 0, 0)
        XCTAssertFalse(w.bodies.contains { $0.tier <= 2 && $0.tier > 0 && (s?.removed.map(\.id) ?? []).contains($0.id) })
    }

    func testArmorIsHeavy() {
        var w = world(sets: ["B", "A"], mergeOwner: 0)
        let ev = merge(into: 6, owner: 0, at: 180, &w)   // B tier 6 = 劳克 铠甲
        let s = skillEvents(ev).first
        XCTAssertEqual(s?.skill, .armor)
        XCTAssertEqual(w.body(id: s!.sourceId)?.massScale, 3)
    }

    func testSnapshotGrantsBonusDropInMatch() {
        var m = Match(setup: MatchSetup(seed: 1, sets: ["C", "A"]))
        // Build two tier-11 pieces of seat 0 directly, then let seat 0 drop anything.
        var bodies: [Body] = []
        let r11 = Tier.radius(11)
        bodies.append(Body(id: 1, tier: 11, owner: 0, pos: Vec2(r11, r11), radius: r11, targetRadius: r11))
        bodies.append(Body(id: 2, tier: 11, owner: 0, pos: Vec2(r11 * 2 + 0.5, r11 + 1), radius: r11, targetRadius: r11))
        var snap = m.snapshot()
        snap.bodies = bodies
        snap.nextId = 3
        m.apply(snap)
        m.drop(x: 340)
        let ev = m.simulateToTurnEnd()
        let skill = ev.compactMap { e -> SkillEvent? in if case .world(.skill(let s)) = e { return s } else { return nil } }.first
        XCTAssertEqual(skill?.skill, .snapshot)
        XCTAssertEqual(m.currentSeat, 0, "seat 0 drops again")
        XCTAssertEqual(m.regularTurns[0], 1)
        m.drop(x: 30)
        _ = m.simulateToTurnEnd()
        XCTAssertEqual(m.regularTurns[0], 1, "bonus drop does not use a turn")
        XCTAssertEqual(m.currentSeat, 1)
    }

    func testSoloSkillsUseSoloVariants() {
        var w = World(skills: .standard, ownerSets: ["A"])
        let small = w.spawn(tier: 2, owner: 0, at: Vec2(260, Tier.radius(2)))
        let ev = merge(into: 7, owner: 0, at: 120, &w)
        let s = skillEvents(ev).first
        XCTAssertEqual(s?.skill, .spotlight)
        XCTAssertNil(w.body(id: small))
        XCTAssertEqual(s?.banked, Tier.value(2) * 2)
    }
}

final class MatchTests: XCTestCase {
    func playRandom(seed: UInt32, turns: Int = 30) -> Match {
        var m = Match(setup: MatchSetup(seed: seed, sets: ["A", "B"], turnsEach: turns))
        var rng = SplitMix64(seed: UInt64(seed))
        var guardCount = 0
        while m.phase != .finished && guardCount < 400 {
            m.drop(x: rng.nextDouble() * 360)
            _ = m.simulateToTurnEnd()
            guardCount += 1
        }
        return m
    }

    func testFullMatchFinishes() {
        let m = playRandom(seed: 11)
        XCTAssertEqual(m.phase, .finished)
        XCTAssertEqual(m.regularTurns, [30, 30])
        let s = m.scores
        XCTAssertEqual(s[0], m.world.boardValue(owner: 0) + m.banks[0])
        XCTAssertGreaterThan(s[0] + s[1], 0)
    }

    func testValueIsConservedOrBanked() {
        // Every point in play comes from dropped pieces: total score == sum of dropped values
        // minus nothing (merges conserve value, overflow/skills move it to banks)...
        // except feast/subjugate/courage(solo)/spotlight(solo) which can double. Disable skills to check.
        var m = Match(setup: MatchSetup(seed: 3, sets: ["A", "B"], turnsEach: 20, skillsEnabled: false, bubbleEveryBags: 0,
                                        heroEnabled: false))
        var dropped = 0
        var rng = SplitMix64(seed: 3)
        while m.phase != .finished {
            let t = m.currentPiece(seat: m.currentSeat)
            dropped += Tier.value(t)
            m.drop(x: rng.nextDouble() * 360)
            _ = m.simulateToTurnEnd()
        }
        XCTAssertEqual(m.scores[0] + m.scores[1], dropped)
    }

    func testSnapshotRoundTripAndReplicaConverges() throws {
        var host = Match(setup: MatchSetup(seed: 21, sets: ["A", "C"]))
        var replica = Match(setup: MatchSetup(seed: 21, sets: ["A", "C"]))
        var rng = SplitMix64(seed: 21)
        for _ in 0..<12 {
            let x = rng.nextDouble() * 360
            host.drop(x: x)
            _ = host.simulateToTurnEnd()
            replica.drop(x: x)
            _ = replica.simulateToTurnEnd()
            let data = try JSONEncoder().encode(host.snapshot())
            let snap = try JSONDecoder().decode(MatchSnapshot.self, from: data)
            XCTAssertEqual(snap, host.snapshot())
            replica.apply(snap)
            XCTAssertEqual(replica.snapshot(), host.snapshot())
        }
    }

    func testOverflowGoesToOpponent() {
        var m = Match(setup: MatchSetup(seed: 2, sets: ["A", "B"], skillsEnabled: false, bubbleEveryBags: 0))
        // Fill the jar with seat-0 pieces up to the line, then let seat 0 drop on top.
        var snap = m.snapshot()
        var bodies: [Body] = []
        var id = 1
        let r = Tier.radius(10)
        for row in 0..<4 {
            for col in 0..<2 {
                let tier = row % 2 == 0 ? 10 : 9
                let rr = Tier.radius(tier)
                bodies.append(Body(id: id, tier: tier, owner: 0, pos: Vec2(rr + Double(col) * (360 - 2 * rr), r + Double(row) * 2 * r),
                                   radius: rr, targetRadius: rr))
                id += 1
            }
        }
        snap.bodies = bodies
        snap.nextId = id
        m.apply(snap)
        let before = m.banks[1]
        m.drop(x: 180)
        let ev = m.simulateToTurnEnd()
        let removed = ev.compactMap { e -> [Body]? in if case .overflow(let b) = e { return b } else { return nil } }.flatMap { $0 }
        XCTAssertFalse(removed.isEmpty)
        let ownRemoved = removed.filter { $0.owner == 0 }.reduce(0) { $0 + $1.value }
        XCTAssertEqual(m.banks[1] - before, ownRemoved)
    }

    func testAIChoosesValidMoveQuickly() {
        var m = playRandom(seed: 8, turns: 25)
        _ = m
        m = Match(setup: MatchSetup(seed: 8, sets: ["A", "B"]))
        var rng = SplitMix64(seed: 8)
        for _ in 0..<16 {
            m.drop(x: rng.nextDouble() * 360)
            _ = m.simulateToTurnEnd()
        }
        for level in AILevel.allCases {
            let start = Date()
            let x = MatchAI.chooseDrop(m, level: level, salt: 1)
            let elapsed = Date().timeIntervalSince(start)
            let r = Tier.radius(max(m.currentPiece(seat: m.currentSeat), 1))
            XCTAssertGreaterThanOrEqual(x, r)
            XCTAssertLessThanOrEqual(x, 360 - r)
            print("AI \(level) took \(String(format: "%.2f", elapsed))s")
        }
    }

    func testHardAIBeatsRandomMostOfTheTime() {
        var wins = 0
        let games = 6
        for g in 0..<games {
            var m = Match(setup: MatchSetup(seed: UInt32(100 + g), firstSeat: g % 2, sets: ["A", "B"], turnsEach: 16))
            var rng = SplitMix64(seed: UInt64(g))
            while m.phase != .finished {
                if m.currentSeat == 0 {
                    let mv = MatchAI.chooseMove(m, level: .normal, salt: UInt64(g))
                    m.drop(x: mv.x, useNext: mv.useNext)
                } else {
                    m.drop(x: rng.nextDouble() * 360)
                }
                _ = m.simulateToTurnEnd()
            }
            if m.winner == 0 { wins += 1 }
        }
        XCTAssertGreaterThanOrEqual(wins, games - 1, "AI should beat random play")
    }
}

final class HeroTests: XCTestCase {
    func testHeroSnapshotBonusFollowsTheNormalDrop() {
        // 小八「拍立得」: after the hero the seat makes its normal drop, then the bonus drop.
        var m = Match(setup: MatchSetup(seed: 4, firstSeat: 0, sets: ["C", "A"], turnsEach: 4, skillsEnabled: false,
                                        bubbleEveryBags: 0))
        var snap = m.snapshot()
        snap.heroMeter = [Match.heroMax, 0]
        m.apply(snap)
        XCTAssertTrue(m.callHero().contains(.heroCalled(seat: 0, skill: .snapshot)))
        _ = m.simulateToTurnEnd()
        XCTAssertEqual(m.phase, .aiming)
        XCTAssertEqual(m.currentSeat, 0)
        guard case .dropped(_, _, _, _, let firstBonus)? = m.drop(x: 60) else { return XCTFail("no drop") }
        XCTAssertFalse(firstBonus, "the drop after the hero is the normal turn")
        _ = m.simulateToTurnEnd()
        XCTAssertEqual(m.regularTurns[0], 1)
        XCTAssertEqual(m.currentSeat, 0, "the bonus drop comes straight after")
        guard case .dropped(_, _, _, _, let secondBonus)? = m.drop(x: 300) else { return XCTFail("no bonus drop") }
        XCTAssertTrue(secondBonus)
        _ = m.simulateToTurnEnd()
        XCTAssertEqual(m.regularTurns[0], 1)
        XCTAssertEqual(m.currentSeat, 1)
        var n = 0
        while m.phase != .finished && n < 40 {
            m.drop(x: Double(40 + (n * 53) % 280))
            _ = m.simulateToTurnEnd()
            n += 1
        }
        XCTAssertEqual(m.phase, .finished)
        XCTAssertEqual(m.regularTurns, [4, 4], "both seats get exactly turnsEach turns")
    }

    func testBubbleDoesNotUpgradeOrStealAKing() {
        var w = World(skills: .none, ownerSets: ["A", "B"])
        w.mergeOwner = 0
        let rk = Tier.radius(12)
        let king = w.spawn(tier: 12, owner: 1, at: Vec2(180, rk))
        w.spawn(tier: 0, owner: 0, at: Vec2(180, rk * 2 + 22))
        var popped = false
        for _ in 0..<600 {
            for e in w.step() { if case .bubblePopped = e { popped = true } }
        }
        XCTAssertFalse(popped)
        XCTAssertEqual(w.body(id: king)?.tier, 12)
        XCTAssertEqual(w.body(id: king)?.owner, 1)
    }

    func testLosingPiecesChargesMeterAndHeroFires() {
        var m = Match(setup: MatchSetup(seed: 9, sets: ["A", "B"], skillsEnabled: false, bubbleEveryBags: 0))
        // Seat 1 owns lots of small pieces; seat 0 (吉伊卡哇 set) has a full meter.
        var snap = m.snapshot()
        var bodies: [Body] = []
        for i in 0..<6 {
            let r = Tier.radius(2)
            bodies.append(Body(id: i + 1, tier: 2, owner: 1, pos: Vec2(r + Double(i) * (2 * r + 2), r), radius: r, targetRadius: r))
        }
        snap.bodies = bodies
        snap.nextId = 7
        snap.heroMeter = [Match.heroMax, 0]
        m.apply(snap)
        XCTAssertTrue(m.canCallHero(seat: 0))
        let ev = m.callHero()
        XCTAssertTrue(ev.contains(.heroCalled(seat: 0, skill: .courage)))
        _ = m.simulateToTurnEnd()
        XCTAssertEqual(m.phase, .aiming, "hero resolves, then the same seat still drops")
        XCTAssertEqual(m.currentSeat, 0)
        XCTAssertEqual(m.world.bodies.filter { $0.owner == 0 }.count, 6, "courage flips all tier<=3")
        XCTAssertEqual(m.heroMeter[1], 6, "victim charged one per stolen piece")
        XCTAssertFalse(m.canCallHero(seat: 0))
    }

    func testCaptureChargesVictim() {
        var w = Match(setup: MatchSetup(seed: 1, sets: ["A", "B"], skillsEnabled: false, bubbleEveryBags: 0))
        var snap = w.snapshot()
        let r = Tier.radius(3)
        snap.bodies = [Body(id: 1, tier: 3, owner: 1, pos: Vec2(180, r), radius: r, targetRadius: r)]
        snap.nextId = 2
        snap.currentSeat = 0
        snap.bags[0] = { var b = Bag(seed: 1); while b.current != 3 { b.take() }; return b }()
        w.apply(snap)
        w.drop(x: 180)
        _ = w.simulateToTurnEnd()
        XCTAssertEqual(w.heroMeter[1], 1)
        XCTAssertEqual(w.world.bodies.first?.owner, 0)
    }
}

final class SoloTests: XCTestCase {
    func testSoloSaveRoundTrip() throws {
        var g = SoloGame(set: "B", seed: 12)
        for i in 0..<20 {
            if g.canDrop { g.drop(at: Double(30 + (i * 37) % 300)) }
            for _ in 0..<40 { _ = g.advance(1.0 / 60) }
        }
        let data = try JSONEncoder().encode(g)
        var r = try JSONDecoder().decode(SoloGame.self, from: data)
        XCTAssertEqual(r.world.bodies, g.world.bodies)
        XCTAssertEqual(r.score, g.score)
        XCTAssertEqual(r.current, g.current)
        // Both continue identically.
        var a = g
        a.drop(at: 100); r.drop(at: 100)
        for _ in 0..<120 { _ = a.advance(1.0 / 60); _ = r.advance(1.0 / 60) }
        XCTAssertEqual(a.world.bodies, r.world.bodies)
    }

    func testSoloEndsWhenStackingOnePoint() {
        var g = SoloGame(set: "A", seed: 4)
        var t = 0.0
        while !g.isOver && t < 600 {
            if g.canDrop { g.drop(at: 180) }
            _ = g.advance(1.0 / 60)
            t += 1.0 / 60
        }
        XCTAssertTrue(g.isOver)
        XCTAssertGreaterThan(g.score, 0)
    }
}

final class ProtocolTests: XCTestCase {
    func testClientMessagesRoundTrip() throws {
        let m = Match(setup: MatchSetup(seed: 1, sets: ["A", "B"]))
        let msgs: [ClientMessage] = [
            .hello(name: "小八", set: "C", token: nil, version: protocolVersion),
            .aim(x: 12.5), .hero(ply: 2), .drop(ply: 3, x: 100, useNext: true), .result(ply: 3, snapshot: m.snapshot()),
            .rematch, .emote(id: 2), .leave, .ping(t: 1.5),
        ]
        for msg in msgs {
            let data = try JSONEncoder().encode(msg)
            XCTAssertEqual(try JSONDecoder().decode(ClientMessage.self, from: data), msg)
        }
    }

    func testServerMessagesDecode() throws {
        let json = #"{"type":"start","matchId":2,"setup":{"seed":123,"firstSeat":1,"sets":["A","B"],"names":["a","b"],"turnsEach":25,"turnSeconds":10,"skillsEnabled":true,"bubbleEveryBags":2}}"#
        guard case .start(let setup, let id)? = ServerMessage.decode(Data(json.utf8)) else { return XCTFail() }
        XCTAssertEqual(id, 2)
        XCTAssertEqual(setup.firstSeat, 1)
        XCTAssertEqual(ServerMessage.decode(Data(#"{"type":"weird"}"#.utf8)), .unknown(type: "weird"))
    }

    func testRngStateEncodedAsString() throws {
        let data = try JSONEncoder().encode(SplitMix64(seed: UInt64.max - 3))
        XCTAssertEqual(String(decoding: data, as: UTF8.self), "\"\(UInt64.max - 3)\"")
    }
}
