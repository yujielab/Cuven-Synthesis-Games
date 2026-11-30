import Foundation
import XCTest
@testable import MergeCore

// TEMPORARY experiments (to be deleted).
final class AIExperiments: XCTestCase {
    func staticEval(_ m: Match, seat: Int) -> Double {
        // score diff treating bodies above the line as overflowed
        var v = Double(m.score(seat: seat) - m.score(seat: Seat.other(seat)))
        for b in m.world.bodies where b.top > m.world.config.dangerLineY && b.tier > 0 {
            v += b.owner == seat ? -2 * Double(b.value) : 2 * Double(b.value)
        }
        return v
    }

    func testFastAndCap() throws {
        guard ProcessInfo.processInfo.environment["EXP"] == "1" else { throw XCTSkip("EXP") }
        let ps = AIThinkTime.positions(plies: [10, 20, 30, 40, 50], seeds: [21, 22])
        var steps: [Int] = []
        var realT = 0.0, fastT = 0.0
        var agreeFast = 0, agreeCap = [Int: Int](), total = 0
        var diffsFast: [Double] = [], diffsCap = [Int: [Double]]()
        var top1Fast = 0, top1Cap = [Int: Int](), pos = 0
        for p in ps {
            let seat = p.currentSeat
            var fastCfg = JarConfig.fast; fastCfg.sizeScale = p.world.config.sizeScale
            var fm = Match(setup: p.setup, skills: p.world.skills, config: fastCfg)
            fm.apply(p.snapshot())
            var realV: [Double] = [], fastV: [Double] = [], capV = [Int: [Double]]()
            for k in 0..<15 {
                let x = 30 + Double(k) * 21.5
                var m = p
                var t0 = Date()
                m.drop(x: x)
                var n = 0
                var capped = [Int: Double]()
                while m.isResolving && n < 2000 {
                    _ = m.step(); n += 1
                    for cap in [120, 180, 240, 300] where n == cap { capped[cap] = staticEval(m, seat: seat) }
                }
                realT += Date().timeIntervalSince(t0)
                steps.append(n)
                let rv = staticEval(m, seat: seat)
                realV.append(rv)
                for cap in [120, 180, 240, 300] { capV[cap, default: []].append(capped[cap] ?? rv) }
                var f = fm
                t0 = Date()
                f.drop(x: x)
                _ = f.simulateToTurnEnd()
                fastT += Date().timeIntervalSince(t0)
                fastV.append(staticEval(f, seat: seat))
                total += 1
                if abs(fastV.last! - rv) < 0.5 { agreeFast += 1 }
                diffsFast.append(abs(fastV.last! - rv))
                for cap in [120, 180, 240, 300] {
                    if abs(capV[cap]!.last! - rv) < 0.5 { agreeCap[cap, default: 0] += 1 }
                    diffsCap[cap, default: []].append(abs(capV[cap]!.last! - rv))
                }
            }
            pos += 1
            let bestReal = realV.max()!
            func isTop(_ vs: [Double]) -> Bool { let i = vs.firstIndex(of: vs.max()!)!; return realV[i] >= bestReal - 0.5 }
            if isTop(fastV) { top1Fast += 1 }
            for cap in [120, 180, 240, 300] where isTop(capV[cap]!) { top1Cap[cap, default: 0] += 1 }
        }
        let s = steps.sorted()
        print("EXP steps per sim: avg \(steps.reduce(0,+)/steps.count) p50 \(s[s.count/2]) p90 \(s[s.count*9/10]) max \(s.last!)")
        print(String(format: "EXP real %.2f ms/sim, fast %.2f ms/sim", realT * 1000 / Double(total), fastT * 1000 / Double(total)))
        print("EXP fast exact-agree \(agreeFast)/\(total) meanAbsDiff \(diffsFast.reduce(0,+)/Double(total)) top1 \(top1Fast)/\(pos)")
        for cap in [120, 180, 240, 300] {
            print("EXP cap \(cap): agree \(agreeCap[cap, default: 0])/\(total) meanAbsDiff \(diffsCap[cap]!.reduce(0,+)/Double(total)) top1 \(top1Cap[cap, default: 0])/\(pos)")
        }
    }
}
