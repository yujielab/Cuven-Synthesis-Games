import XCTest
@testable import MergeCore

/// A Swift port of the room server's rules (server/src/index.ts) with simulated
/// network latency. Each connection is FIFO, like a WebSocket.
final class FakeRoom {
    var setup: MatchSetup
    var matchId = 1
    var ply = 0
    var currentSeat: Int
    var snapshot: MatchSnapshot?
    var pendingDrop: PendingDrop?
    var heroCalled: HeroCall?
    var finished = false
    var connected = [true, true]
    private var toClient: [[(at: Int, msg: ServerMessage)]] = [[], []]
    private var toServer: [[(at: Int, msg: ClientMessage)]] = [[], []]
    private var lastAt = [[0, 0], [0, 0]]   // [direction][seat]
    private var rng: SplitMix64
    let maxDelay: Int

    init(setup: MatchSetup, seed: UInt64, maxDelay: Int) {
        self.setup = setup
        currentSeat = setup.firstSeat
        rng = SplitMix64(seed: seed)
        self.maxDelay = maxDelay
    }

    private func delay(_ dir: Int, _ seat: Int, now: Int) -> Int {
        let at = max(lastAt[dir][seat], now + 1 + rng.nextInt(maxDelay + 1))
        lastAt[dir][seat] = at
        return at
    }

    // client -> server
    func clientSend(_ seat: Int, _ msgs: [ClientMessage], now: Int) {
        guard connected[seat] else { return }   // lost while offline
        for m in msgs { toServer[seat].append((delay(0, seat, now: now), m)) }
    }

    private func send(_ seat: Int, _ m: ServerMessage, now: Int) {
        guard connected[seat] else { return }
        toClient[seat].append((delay(1, seat, now: now), m))
    }

    func deliverToClient(_ seat: Int, now: Int) -> [ServerMessage] {
        let due = toClient[seat].filter { $0.at <= now }.map(\.msg)
        toClient[seat].removeAll { $0.at <= now }
        return due
    }

    func pumpServer(now: Int) {
        for seat in 0..<2 {
            let due = toServer[seat].filter { $0.at <= now }.map(\.msg)
            toServer[seat].removeAll { $0.at <= now }
            for m in due { handle(from: seat, m, now: now) }
        }
    }

    func disconnect(_ seat: Int) {
        connected[seat] = false
        toClient[seat].removeAll()
        toServer[seat].removeAll()
    }

    func reconnect(_ seat: Int, now: Int) {
        connected[seat] = true
        send(seat, .sync(setup: setup, matchId: matchId, snapshot: snapshot, pendingDrop: pendingDrop,
                         heroCalled: heroCalled, finished: finished), now: now)
    }

    private func handle(from seat: Int, _ m: ClientMessage, now: Int) {
        let other = 1 - seat
        switch m {
        case .aim(let x):
            if !finished && seat == currentSeat { send(other, .aim(seat: seat, x: x), now: now) }
        case .hero(let p):
            guard !finished, seat == currentSeat, p == ply, pendingDrop == nil, heroCalled == nil else {
                return send(seat, .error(code: "bad_turn", message: ""), now: now)
            }
            heroCalled = HeroCall(seat: seat, ply: p)
            send(other, .hero(seat: seat, ply: p), now: now)
        case let .drop(p, x, useNext):
            guard !finished, seat == currentSeat, p == ply, pendingDrop == nil else {
                return send(seat, .error(code: "bad_turn", message: ""), now: now)
            }
            pendingDrop = PendingDrop(seat: seat, ply: p, x: x, useNext: useNext)
            send(other, .drop(seat: seat, ply: p, x: x, useNext: useNext), now: now)
        case let .result(p, snap):
            guard let pd = pendingDrop, pd.seat == seat, pd.ply == p else {
                return send(seat, .error(code: "bad_result", message: ""), now: now)
            }
            snapshot = snap
            ply = snap.ply
            currentSeat = snap.currentSeat
            finished = snap.finished
            pendingDrop = nil
            heroCalled = nil
            send(other, .result(seat: seat, ply: p, snapshot: snap), now: now)
        default:
            break
        }
    }

    var idle: Bool { toClient.allSatisfy(\.isEmpty) && toServer.allSatisfy(\.isEmpty) }
}

final class OnlineSessionTests: XCTestCase {
    struct Outcome {
        var sessions: [VersusSession]
        var room: FakeRoom
        var ticks: Int
        var resyncs: Int
        var corrections: Int
    }

    /// Two clients play a full match through the fake room.
    func play(seed: UInt64, maxDelay: Int, turns: Int = 8, configB: JarConfig? = nil,
              outage: ClosedRange<Int>? = nil, useAI: Bool = false) -> Outcome {
        let setup = MatchSetup(seed: UInt32(seed), firstSeat: Int(seed % 2), sets: ["A", "C"], turnsEach: turns)
        let room = FakeRoom(setup: setup, seed: seed &* 31, maxDelay: maxDelay)
        var s = [VersusSession(setup: setup, localSeat: 0, networked: true),
                 VersusSession(setup: setup, localSeat: 1, networked: true,
                               config: configB.map { c in var c = c; c.sizeScale = setup.sizeScale; return c })]
        var rng = SplitMix64(seed: seed)
        var think = [0, 0]
        var resyncs = 0, corrections = 0
        var tick = 0
        while tick < 60_000 {
            tick += 1
            if let o = outage {
                if tick == o.lowerBound { room.disconnect(1) }
                if tick == o.upperBound { room.reconnect(1, now: tick) }
            }
            for seat in 0..<2 {
                var outs: [SessionOutput] = []
                for m in room.deliverToClient(seat, now: tick) { outs.append(s[seat].receive(m)) }
                // Think a little, then move.
                if s[seat].isMyTurn {
                    think[seat] += 1
                    if think[seat] > 30 {
                        think[seat] = 0
                        if s[seat].match.canCallHero(seat: seat) && rng.nextInt(2) == 0 {
                            outs.append(s[seat].localHero())
                        } else if useAI {
                            let mv = MatchAI.chooseMove(s[seat].match, level: .easy, salt: seed)
                            outs.append(s[seat].localDrop(x: mv.x, useNext: mv.useNext))
                        } else {
                            outs.append(s[seat].localDrop(x: rng.nextDouble() * 360, useNext: rng.nextInt(3) == 0))
                        }
                    }
                }
                outs.append(s[seat].step())
                for o in outs {
                    room.clientSend(seat, o.send, now: tick)
                    for n in o.notices {
                        switch n {
                        case .needResync:
                            resyncs += 1
                            room.reconnect(seat, now: tick)
                        case .corrected:
                            corrections += 1
                        default:
                            break
                        }
                    }
                }
            }
            room.pumpServer(now: tick)
            if room.finished && s.allSatisfy(\.finished) && room.idle && s.allSatisfy({ !$0.match.isResolving }) { break }
        }
        return Outcome(sessions: s, room: room, ticks: tick, resyncs: resyncs, corrections: corrections)
    }

    func assertConverged(_ o: Outcome, file: StaticString = #filePath, line: UInt = #line) {
        print("ONLINE ticks=\(o.ticks) turns=\(o.sessions[0].match.regularTurns) resyncs=\(o.resyncs) corrections=\(o.corrections) scores=\(o.sessions[0].match.scores) winner=\(String(describing: o.sessions[0].winner))")
        XCTAssertTrue(o.room.finished, "server match not finished after \(o.ticks) ticks", file: file, line: line)
        XCTAssertTrue(o.sessions.allSatisfy(\.finished), "a client did not finish", file: file, line: line)
        let a = o.sessions[0].match.snapshot(), b = o.sessions[1].match.snapshot()
        XCTAssertEqual(a.bodies, b.bodies, "final boards differ", file: file, line: line)
        XCTAssertEqual(a.banks, b.banks, file: file, line: line)
        XCTAssertEqual(o.sessions[0].match.scores, o.sessions[1].match.scores, file: file, line: line)
        XCTAssertEqual(o.sessions[0].winner, o.sessions[1].winner, "clients disagree on the winner", file: file, line: line)
        if let server = o.room.snapshot { XCTAssertEqual(server.bodies, a.bodies, file: file, line: line) }
    }

    func testFullMatchNoLatency() {
        let o = play(seed: 1, maxDelay: 0)
        assertConverged(o)
        XCTAssertEqual(o.sessions[0].match.regularTurns, [8, 8])
    }

    func testFullMatchWithLatency() {
        for seed in UInt64(2)...UInt64(7) {
            assertConverged(play(seed: seed, maxDelay: 60))   // up to 0.5 s each way
        }
    }

    func testHighLatencyWithAIPlayers() {
        assertConverged(play(seed: 11, maxDelay: 180, turns: 6, useAI: true))   // up to 1.5 s each way
    }

    func testDivergentPhysicsStillConverges() {
        // Device B simulates with different solver settings, so its local physics drifts.
        // Authoritative results must still give both devices the same board and winner.
        var cfg = JarConfig()
        cfg.substeps = 2
        cfg.velocityIterations = 3
        cfg.friction = 0.3
        var corrections = 0
        for seed in UInt64(20)...UInt64(23) {
            let o = play(seed: seed, maxDelay: 40, configB: cfg)
            assertConverged(o)
            corrections += o.corrections
            XCTAssertEqual(o.sessions[0].match.regularTurns, [8, 8])
        }
        XCTAssertGreaterThan(corrections, 0, "divergent physics should have needed corrections")
    }

    func testDisconnectAndReconnectMidMatch() {
        for seed in UInt64(30)...UInt64(33) {
            let o = play(seed: seed, maxDelay: 30, outage: 400...1400)
            assertConverged(o)
            XCTAssertEqual(o.sessions[1].match.regularTurns, [8, 8])
        }
    }

    func testStaleMoveTriggersResyncAndRecovers() {
        // Seat 1 is offline while it is (or becomes) its turn; its drop is lost and the
        // server later rejects stale messages. The client must resync and finish the match.
        let o = play(seed: 41, maxDelay: 20, outage: 100...2500)
        assertConverged(o)
        XCTAssertEqual(o.sessions[0].match.regularTurns, [8, 8])
    }
}

/// Cross-language wire check with the real room server:
/// 1) FIXTURE_DIR=... writes real Swift-encoded client messages,
/// 2) server/test/wire.mjs replays them against the server and records replies,
/// 3) RESP_FILE=... decodes every reply with the Swift decoder.
final class WireCompatibilityTests: XCTestCase {
    static func fixtureMatch() -> (MatchSetup, Match) {
        let setup = MatchSetup(seed: 4242, firstSeat: 0, sets: ["A", "B"], names: ["甲", "乙"])
        var m = Match(setup: setup)
        m.drop(x: 123.5, useNext: true)
        _ = m.simulateToTurnEnd()
        return (setup, m)
    }

    func testWriteProtocolFixtures() throws {
        guard let dir = ProcessInfo.processInfo.environment["FIXTURE_DIR"] else { throw XCTSkip("set FIXTURE_DIR") }
        let (_, m) = Self.fixtureMatch()
        let msgs: [String: ClientMessage] = [
            "aim": .aim(x: 100.25),
            "drop": .drop(ply: 0, x: 123.5, useNext: true),
            "result": .result(ply: 0, snapshot: m.snapshot()),
            "emote": .emote(id: 3),
            "ping": .ping(t: 12345.5),
        ]
        for (name, msg) in msgs {
            try Data(msg.jsonString().utf8).write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).json"))
        }
    }

    func testDecodeServerResponses() throws {
        guard let path = ProcessInfo.processInfo.environment["RESP_FILE"] else { throw XCTSkip("set RESP_FILE") }
        let lines = try String(contentsOfFile: path, encoding: .utf8).split(separator: "\n")
        XCTAssertGreaterThan(lines.count, 5)
        var types = Set<String>()
        let (_, m) = Self.fixtureMatch()
        for line in lines {
            guard let msg = ServerMessage.decode(Data(line.utf8)) else { return XCTFail("undecodable: \(line.prefix(120))") }
            switch msg {
            case .unknown(let t): XCTFail("unknown type \(t)")
            case .welcome: types.insert("welcome")
            case .lobby(let p): types.insert("lobby"); XCTAssertFalse(p.isEmpty)
            case .start(let setup, _):
                types.insert("start")
                // The server only sends seed/firstSeat/sets/names; the rest must default identically.
                XCTAssertEqual(setup.turnsEach, MatchSetup(seed: 1, sets: ["A", "B"]).turnsEach)
                XCTAssertEqual(setup.sizeScale, MatchSetup.defaultSizeScale)
            case .aim(_, let x): types.insert("aim"); XCTAssertEqual(x, 100.25)
            case .drop(_, let ply, let x, let useNext):
                types.insert("drop"); XCTAssertEqual(ply, 0); XCTAssertEqual(x, 123.5); XCTAssertTrue(useNext)
            case .result(_, _, let snap):
                types.insert("result")
                XCTAssertEqual(snap, m.snapshot(), "snapshot changed on its way through the server")
            case .emote(_, let id): types.insert("emote"); XCTAssertEqual(id, 3)
            case .pong(let t): types.insert("pong"); XCTAssertEqual(t, 12345.5)
            case .sync(_, _, let snap, _, _, _):
                types.insert("sync"); if let snap { XCTAssertEqual(snap, m.snapshot()) }
            default: break
            }
        }
        for t in ["welcome", "lobby", "start", "aim", "drop", "result", "emote", "pong", "sync"] {
            XCTAssertTrue(types.contains(t), "no \(t) reply decoded")
        }
    }
}
