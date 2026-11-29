import Foundation
import XCTest
@testable import MergeCore

/// How much does skill matter? Run with `SIM=1 swift test -c release --filter SkillExpression`.
final class SkillExpressionSimulation: XCTestCase {
    enum Player { case random, ai(AILevel) }

    func play(_ p0: Player, _ p1: Player, games: Int, turns: Int) -> (Int, Int, Int) {
        var w0 = 0, w1 = 0, d = 0
        for g in 0..<games {
            let env = ProcessInfo.processInfo.environment
            var m = Match(setup: MatchSetup(seed: UInt32(5000 + g), firstSeat: g % 2,
                                            sets: [["A","B","C"][g % 3], ["B","C","A"][g % 3]], turnsEach: turns,
                                            skillsEnabled: env["SKILLS"] != "0", bubbleEveryBags: env["BUBBLE"] == "0" ? 0 : 2,
                                            escalate: env["ESC"] != "0", heroEnabled: env["HERO"] != "0"))
            var rng = SplitMix64(seed: UInt64(g) &+ 99)
            while m.phase != .finished {
                let p = m.currentSeat == 0 ? p0 : p1
                switch p {
                case .random:
                    if m.canCallHero(seat: m.currentSeat) { m.callHero(); _ = m.simulateToTurnEnd() }
                    m.drop(x: rng.nextDouble() * 360)
                case .ai(let lvl):
                    if MatchAI.shouldCallHero(m, level: lvl, salt: UInt64(g)) { m.callHero(); _ = m.simulateToTurnEnd() }
                    let mv = MatchAI.chooseMove(m, level: lvl, salt: UInt64(g * 7 + m.ply),
                                                allowSwap: ProcessInfo.processInfo.environment["SWAP"] != "0")
                    m.drop(x: mv.x, useNext: mv.useNext)
                }
                _ = m.simulateToTurnEnd()
            }
            switch m.winner { case 0: w0 += 1; case 1: w1 += 1; default: d += 1 }
        }
        return (w0, w1, d)
    }

    func testSkillExpression() throws {
        guard ProcessInfo.processInfo.environment["SIM"] == "1" else { throw XCTSkip("set SIM=1") }
        let games = Int(ProcessInfo.processInfo.environment["GAMES"] ?? "20") ?? 20
        let turns = Int(ProcessInfo.processInfo.environment["TURNS"] ?? "30") ?? 30
        let only = ProcessInfo.processInfo.environment["ONLY"]
        for (name, a, b) in [("easy vs random", Player.ai(.easy), Player.random),
                             ("normal vs random", Player.ai(.normal), Player.random),
                             ("hard vs random", Player.ai(.hard), Player.random),
                             ("hard vs normal", Player.ai(.hard), Player.ai(.normal))] where only == nil || name == only {
            let (w0, w1, d) = play(a, b, games: games, turns: turns)
            print("SKILL \(name): \(w0)-\(w1) (draws \(d))")
        }
    }
}
