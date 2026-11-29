import Foundation
import XCTest
@testable import MergeCore

/// Balance report: AI vs AI matches. Run with `SIM=1 swift test -c release --filter BalanceSimulation`.
final class BalanceSimulation: XCTestCase {
    func testBalanceReport() throws {
        guard ProcessInfo.processInfo.environment["SIM"] == "1" else { throw XCTSkip("set SIM=1") }
        let games = Int(ProcessInfo.processInfo.environment["GAMES"] ?? "24") ?? 24
        let setPairs = [["A", "B"], ["B", "C"], ["C", "A"], ["A", "A"], ["B", "B"], ["C", "C"]]
        var setWins = [String: Int](), setGames = [String: Int]()
        var firstSeatWins = 0, draws = 0
        var leadChanges: [Int] = [], margins: [Double] = [], captures: [Int] = [], overflows: [Int] = []
        var turnSeconds: [Double] = [], maxChains: [Int] = [], crowns = 0
        var skillCounts = [Skill: Int]()
        var finalTotals: [Int] = []
        var heroes = 0
        var fillTops: [Double] = [], bodyCounts: [Int] = []
        var leaderAt80Wins = 0

        for g in 0..<games {
            let sets = setPairs[g % setPairs.count]
            let scale = Double(ProcessInfo.processInfo.environment["SCALE"] ?? "") ?? MatchSetup.defaultSizeScale
            var m = Match(setup: MatchSetup(seed: UInt32(1000 + g), firstSeat: g % 2, sets: sets, sizeScale: scale))
            var leader: Int? = nil
            var changes = 0, caps = 0, ovf = 0, maxChain = 0
            var leaderAt80: Int? = nil
            var steps = 0
            while m.phase != .finished {
                let lvl: AILevel = m.currentSeat == 0 ? .normal : .normal
                if MatchAI.shouldCallHero(m, level: lvl, salt: 1) {
                    heroes += 1
                    for e in m.callHero() { if case .world(.skill(let s)) = e { skillCounts[s.skill, default: 0] += 1 } }
                    _ = m.simulateToTurnEnd()
                }
                let x = MatchAI.chooseDrop(m, level: lvl, salt: UInt64(g * 31 + m.ply))
                m.drop(x: x)
                var n = 0
                for e in m.simulateToTurnEnd() {
                    switch e {
                    case .world(.merged(let mi)):
                        if mi.captured { caps += 1 }
                        maxChain = max(maxChain, mi.chain)
                    case .world(.bubblePopped(_, _, _, let prev, let owner, _)):
                        if prev != owner { caps += 1 }
                    case .world(.graduated): crowns += 1
                    case .world(.skill(let s)): skillCounts[s.skill, default: 0] += 1
                    case .overflow(let b): ovf += b.count
                    default: break
                    }
                    n += 1
                }
                steps += 1
                let s = m.scores
                let now: Int? = s[0] == s[1] ? leader : (s[0] > s[1] ? 0 : 1)
                if let l = leader, let nw = now, l != nw, m.ply > 6 { changes += 1 }
                leader = now
                if m.ply == Int(Double(m.totalTurns) * 0.8) { leaderAt80 = now }
            }
            if let l = leaderAt80, l == m.winner { leaderAt80Wins += 1 }
            let s = m.scores
            for (i, set) in sets.enumerated() {
                setGames[set, default: 0] += 1
                if m.winner == i { setWins[set, default: 0] += 1 }
            }
            if m.winner == nil { draws += 1 } else if m.winner == m.setup.firstSeat { firstSeatWins += 1 }
            leadChanges.append(changes)
            margins.append(Double(abs(s[0] - s[1])) / Double(max(s[0] + s[1], 1)))
            captures.append(caps)
            overflows.append(ovf)
            maxChains.append(maxChain)
            finalTotals.append(s[0] + s[1])
            fillTops.append(m.world.bodies.map(\.top).max() ?? 0)
            bodyCounts.append(m.world.bodies.count)
            _ = steps
        }
        // Estimate real duration per turn: think ~6 s + simulated settle time.
        var settle: [Double] = []
        do {
            var m = Match(setup: MatchSetup(seed: 77, sets: ["A", "B"]))
            while m.phase != .finished {
                m.drop(x: MatchAI.chooseDrop(m, level: .easy, salt: 3))
                var n = 0
                while m.phase == .simulating { _ = m.step(); n += 1 }
                settle.append(Double(n) * World.dt)
            }
        }
        turnSeconds = settle
        func avg(_ a: [Double]) -> Double { a.isEmpty ? 0 : a.reduce(0, +) / Double(a.count) }
        func avgI(_ a: [Int]) -> Double { avg(a.map(Double.init)) }
        print("=== Balance report (\(games) games, normal vs normal) ===")
        print(String(format: "lead changes/game: %.1f   captures/game: %.1f   overflow pieces/game: %.1f", avgI(leadChanges), avgI(captures), avgI(overflows)))
        print(String(format: "final margin (share of total): %.2f   max chain avg: %.1f   crowns graduated: %d", avg(margins), avgI(maxChains), crowns))
        print(String(format: "first seat win rate: %.2f   draws: %d   total points avg: %.0f", Double(firstSeatWins) / Double(games), draws, avgI(finalTotals)))
        print("set win rates:", setWins.keys.sorted().map { "\($0)=\(String(format: "%.2f", Double(setWins[$0]!) / Double(setGames[$0]!)))" })
        print(String(format: "heroes called/game: %.1f   leader at 80%% wins: %.2f", Double(heroes) / Double(games), Double(leaderAt80Wins) / Double(games)))
        print(String(format: "end-of-match highest body top: %.0f (line 540), bodies left: %.1f", avg(fillTops), avgI(bodyCounts)))
        print("skills fired:", Skill.allCases.map { "\($0.title)=\(skillCounts[$0, default: 0])" })
        print(String(format: "settle time per turn avg %.2fs (max %.2fs) -> est. match length %.1f min", avg(turnSeconds), turnSeconds.max() ?? 0, (avg(turnSeconds) + 6.5) * 60 / 60))
    }
}
