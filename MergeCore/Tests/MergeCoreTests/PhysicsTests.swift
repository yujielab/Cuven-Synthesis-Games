import XCTest
@testable import MergeCore

final class PhysicsTests: XCTestCase {
    func run(_ w: inout World, seconds: Double) -> [WorldEvent] {
        var all: [WorldEvent] = []
        for _ in 0..<Int(seconds * 120) { all += w.step() }
        return all
    }

    func testBodyFallsAndRestsOnFloor() {
        var w = World(ownerSets: ["A"])
        w.spawn(tier: 3, owner: 0, at: Vec2(180, 500))
        _ = run(&w, seconds: 3)
        let b = w.bodies[0]
        XCTAssertEqual(b.pos.y, Tier.radius(3), accuracy: 1.0)
        XCTAssertTrue(w.isSettled)
    }

    func testSameTierMerge() {
        var w = World(ownerSets: ["A"])
        w.spawn(tier: 2, owner: 0, at: Vec2(150, Tier.radius(2)))
        w.spawn(tier: 2, owner: 0, at: Vec2(165, 120))
        let events = run(&w, seconds: 2)
        let merges = events.compactMap { e -> MergeInfo? in if case .merged(let m) = e { return m } else { return nil } }
        XCTAssertEqual(merges.count, 1)
        XCTAssertEqual(merges.first?.tier, 3)
        XCTAssertEqual(w.bodies.count, 1)
        XCTAssertEqual(w.bodies.first?.tier, 3)
    }

    func testDifferentTiersDoNotMerge() {
        var w = World(ownerSets: ["A"])
        w.spawn(tier: 2, owner: 0, at: Vec2(180, 30))
        w.spawn(tier: 3, owner: 0, at: Vec2(180, 140))
        _ = run(&w, seconds: 2)
        XCTAssertEqual(w.bodies.count, 2)
    }

    func testPileStaysInsideJarWithoutBigOverlap() {
        var w = World(skills: .none, ownerSets: ["A"])
        var rng = SplitMix64(seed: 42)
        for i in 0..<40 {
            let tier = 1 + rng.nextInt(5)
            let x = w.config.clampDropX(20 + rng.nextDouble() * 320, tier: tier)
            w.spawn(tier: tier, owner: 0, at: Vec2(x, 560))
            _ = run(&w, seconds: 0.6)
            if i % 10 == 9 { _ = run(&w, seconds: 2) }
        }
        _ = run(&w, seconds: 4)
        for b in w.bodies {
            XCTAssertFalse(b.pos.x.isNaN || b.pos.y.isNaN)
            XCTAssertGreaterThanOrEqual(b.pos.x, b.radius - 0.5)
            XCTAssertLessThanOrEqual(b.pos.x, w.config.width - b.radius + 0.5)
            XCTAssertGreaterThanOrEqual(b.pos.y, b.radius - 0.5)
        }
        var worst = 0.0
        for i in 0..<w.bodies.count {
            for j in (i + 1)..<w.bodies.count {
                let a = w.bodies[i], b = w.bodies[j]
                let pen = a.radius + b.radius - (a.pos - b.pos).length
                worst = max(worst, pen)
            }
        }
        XCTAssertLessThan(worst, 3.0, "bodies overlap too much: \(worst)")
    }

    func testMergeOwnerAndCapture() {
        var w = World(skills: .none, ownerSets: ["A", "B"])
        w.mergeOwner = 1
        w.spawn(tier: 4, owner: 0, at: Vec2(150, Tier.radius(4)))
        w.spawn(tier: 4, owner: 1, at: Vec2(170, 150))
        let events = run(&w, seconds: 2)
        let merge = events.compactMap { e -> MergeInfo? in if case .merged(let m) = e { return m } else { return nil } }.first
        XCTAssertEqual(merge?.owner, 1)
        XCTAssertEqual(merge?.captured, true)
        XCTAssertEqual(w.boardValue(owner: 1), Tier.value(5))
        XCTAssertEqual(w.boardValue(owner: 0), 0)
    }

    func testBubbleUpgradesAndCaptures() {
        var w = World(skills: .none, ownerSets: ["A", "B"])
        w.mergeOwner = 1
        let target = w.spawn(tier: 3, owner: 0, at: Vec2(180, 30))
        w.spawn(tier: 0, owner: 1, at: Vec2(180, 200))
        _ = run(&w, seconds: 2)
        XCTAssertEqual(w.bodies.count, 1)
        XCTAssertEqual(w.body(id: target)?.tier, 4)
        XCTAssertEqual(w.body(id: target)?.owner, 1)
    }

    func testCrownsGraduate() {
        var w = World(skills: .none, ownerSets: ["A"])
        w.spawn(tier: 12, owner: 0, at: Vec2(101, 101))
        w.spawn(tier: 12, owner: 0, at: Vec2(259, 330))
        let events = run(&w, seconds: 3)
        XCTAssertTrue(events.contains { if case .graduated = $0 { return true } else { return false } })
        XCTAssertTrue(w.bodies.isEmpty)
    }

    func testChainsHappenAndCountUp() {
        // Property: across a long random game, chains of 2+ occur, and every chain
        // step is exactly one more than the previous merge's step (or restarts at 1).
        var w = World(skills: .none, ownerSets: ["A"])
        var rng = SplitMix64(seed: 1234)
        var maxChain = 0
        var last = 0
        for _ in 0..<120 {
            let t = 1 + rng.nextInt(4)
            w.resetChain()
            last = 0
            w.spawn(tier: t, owner: 0, at: Vec2(w.config.clampDropX(rng.nextDouble() * 360, tier: t), 560))
            for _ in 0..<90 {
                for e in w.step() {
                    if case .merged(let m) = e {
                        XCTAssertTrue(m.chain == last + 1 || m.chain == 1, "chain jumped from \(last) to \(m.chain)")
                        last = m.chain
                        maxChain = max(maxChain, m.chain)
                    }
                }
            }
            _ = w.removeOverflow()
        }
        XCTAssertGreaterThanOrEqual(maxChain, 2)
    }

    func testDeterministic() {
        func simulate() -> [Body] {
            var w = World(ownerSets: ["A"])
            var rng = SplitMix64(seed: 7)
            for _ in 0..<25 {
                let t = 1 + rng.nextInt(5)
                w.spawn(tier: t, owner: 0, at: Vec2(w.config.clampDropX(rng.nextDouble() * 360, tier: t), 560))
                for _ in 0..<70 { _ = w.step() }
            }
            return w.bodies
        }
        XCTAssertEqual(simulate(), simulate())
    }
}
