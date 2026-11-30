// Turn bookkeeping for a versus match seen from one device. Used for both the
// computer opponent and online play, so the online rules are unit-testable:
// - the player whose turn it is simulates their drop and (online) sends the
//   resulting snapshot; that snapshot is authoritative for both devices;
// - the other device animates the same drop locally and adopts the snapshot;
// - reconnects rebuild from a server sync; rejected moves ask for a resync.

public enum SessionNotice: Equatable, Sendable {
    case opponentAim(x: Double)
    case opponentDrop(seat: Int, x: Double, tier: Int)
    case opponentHero(seat: Int)
    /// The match was replaced (new match / reconnect sync).
    case rebuilt
    /// An authoritative snapshot replaced the local state.
    case corrected
    /// The server rejected a move: reconnect to receive a full sync.
    case needResync
    case forfeit(loser: Int)
    case rematchVote(seat: Int)
    case emote(seat: Int, id: Int)
    case peer(seat: Int, connected: Bool)
    case finished(winner: Int?)
}

public struct SessionOutput: Sendable {
    public var events: [MatchEvent] = []
    public var send: [ClientMessage] = []
    public var notices: [SessionNotice] = []

    public init() {}

    mutating func merge(_ o: SessionOutput) {
        events += o.events
        send += o.send
        notices += o.notices
    }
}

public struct VersusSession: Sendable {
    public private(set) var match: Match
    public private(set) var localSeat: Int
    public private(set) var matchId: Int
    /// Online sessions exchange results; computer matches don't.
    public let networked: Bool
    public private(set) var finished = false
    public private(set) var winner: Int?
    public private(set) var forfeitLoser: Int?
    /// Seat whose drop is being resolved (nil while aiming).
    public private(set) var dropSeat: Int?
    private var dropPly: Int?
    private var pendingResults: [Int: MatchSnapshot] = [:]
    private let skills: SkillBook
    private let config: JarConfig?

    public init(setup: MatchSetup, localSeat: Int, matchId: Int = 0, networked: Bool,
                skills: SkillBook = .standard, config: JarConfig? = nil) {
        self.localSeat = localSeat
        self.matchId = matchId
        self.networked = networked
        self.skills = skills
        self.config = config
        match = Match(setup: setup, skills: skills, config: config)
    }

    public var opponentSeat: Int { Seat.other(localSeat) }
    public var isMyTurn: Bool { !finished && match.phase == .aiming && match.currentSeat == localSeat }
    public var isOpponentsTurn: Bool { !finished && match.phase == .aiming && match.currentSeat != localSeat }

    // MARK: Moves

    /// The local player drops. Returns the message(s) to send.
    public mutating func localDrop(x: Double, useNext: Bool) -> SessionOutput {
        guard isMyTurn else { return SessionOutput() }
        return drop(seat: localSeat, ply: match.ply, x: x, useNext: useNext, announce: networked)
    }

    /// A drop by the opponent (computer, or relayed by the server).
    public mutating func remoteDrop(seat: Int, ply: Int, x: Double, useNext: Bool) -> SessionOutput {
        guard seat != localSeat, !finished, match.phase == .aiming, match.currentSeat == seat, ply == match.ply else {
            return SessionOutput()
        }
        var out = drop(seat: seat, ply: ply, x: x, useNext: useNext, announce: false)
        let tier: Int
        if case .dropped(_, _, let t, _, _)? = out.events.first { tier = t } else { tier = 1 }
        out.notices.insert(.opponentDrop(seat: seat, x: x, tier: tier), at: 0)
        return out
    }

    private mutating func drop(seat: Int, ply: Int, x: Double, useNext: Bool, announce: Bool) -> SessionOutput {
        var out = SessionOutput()
        guard let e = match.drop(x: x, useNext: useNext) else { return out }
        dropSeat = seat
        dropPly = ply
        out.events.append(e)
        if announce, case .dropped(_, _, _, let cx, _) = e { out.send.append(.drop(ply: ply, x: cx, useNext: useNext)) }
        return out
    }

    public mutating func localHero() -> SessionOutput {
        guard isMyTurn, match.canCallHero(seat: localSeat) else { return SessionOutput() }
        var out = SessionOutput()
        if networked { out.send.append(.hero(ply: match.ply)) }
        out.events = match.callHero()
        return out
    }

    public mutating func remoteHero(seat: Int, ply: Int) -> SessionOutput {
        guard seat != localSeat, !finished, ply == match.ply, match.phase == .aiming, match.currentSeat == seat else {
            return SessionOutput()
        }
        var out = SessionOutput()
        out.events = match.callHero()
        if !out.events.isEmpty { out.notices.append(.opponentHero(seat: seat)) }
        return out
    }

    // MARK: Simulation

    public mutating func advance(_ dt: Double) -> SessionOutput {
        process(match.advance(dt))
    }

    /// One fixed physics step (tests / headless play).
    public mutating func step() -> SessionOutput {
        process(match.step())
    }

    /// Resolves the current drop/hero to completion without rendering.
    public mutating func settle(maxSteps: Int = 2000) -> SessionOutput {
        var out = SessionOutput()
        var n = 0
        while match.isResolving && n < maxSteps {
            out.merge(step())
            n += 1
        }
        return out
    }

    private mutating func process(_ events: [MatchEvent]) -> SessionOutput {
        var out = SessionOutput()
        out.events = events
        for e in events {
            if case .turnEnded = e { out.merge(turnEnded()) }
        }
        if match.phase == .finished && !finished { out.merge(finish()) }
        return out
    }

    private mutating func turnEnded() -> SessionOutput {
        var out = SessionOutput()
        let seat = dropSeat
        let ply = dropPly
        dropSeat = nil
        dropPly = nil
        guard networked, let seat, let ply else { return out }
        if seat == localSeat {
            out.send.append(.result(ply: ply, snapshot: match.snapshot()))
        } else if let snap = pendingResults.removeValue(forKey: ply) {
            match.apply(snap)
            out.notices.append(.corrected)
        }
        return out
    }

    private mutating func finish(winner w: Int? = nil, forfeit loser: Int? = nil) -> SessionOutput {
        var out = SessionOutput()
        finished = true
        forfeitLoser = loser
        winner = loser.map(Seat.other) ?? w ?? match.winner
        out.notices.append(.finished(winner: winner))
        return out
    }

    // MARK: Server messages

    public mutating func receive(_ m: ServerMessage) -> SessionOutput {
        var out = SessionOutput()
        switch m {
        case let .aim(seat, x):
            if seat != localSeat { out.notices.append(.opponentAim(x: x)) }

        case let .hero(seat, ply):
            out.merge(remoteHero(seat: seat, ply: ply))

        case let .drop(seat, ply, x, useNext):
            out.merge(remoteDrop(seat: seat, ply: ply, x: x, useNext: useNext))

        case let .result(seat, ply, snapshot):
            guard seat != localSeat else { break }
            if match.isResolving && dropSeat == seat && dropPly == ply {
                // Still animating that drop: adopt the result when it settles.
                pendingResults[ply] = snapshot
            } else if snapshot.ply >= match.ply && !(match.isResolving && dropSeat == localSeat) {
                match.apply(snapshot)
                dropSeat = nil
                dropPly = nil
                out.notices.append(.corrected)
                if snapshot.finished {
                    if finished {
                        winner = match.winner
                        out.notices.append(.finished(winner: winner))
                    } else {
                        out.merge(finish())
                    }
                }
            }

        case let .sync(setup, id, snapshot, pending, hero, serverFinished):
            guard let setup else { break }
            rebuild(setup: setup, snapshot: snapshot, matchId: id)
            out.notices.append(.rebuilt)
            if serverFinished && snapshot?.finished == true {
                out.merge(finish())
                break
            }
            if let hero, hero.ply == match.ply, match.phase == .aiming {
                _ = match.callHero()
                _ = match.simulateToTurnEnd()
            }
            if let pd = pending, pd.ply == match.ply, match.phase == .aiming, match.currentSeat == pd.seat {
                // Replay the drop that was in flight; if it was ours, its result goes out at turn end.
                out.merge(drop(seat: pd.seat, ply: pd.ply, x: pd.x, useNext: pd.useNext ?? false, announce: false))
            }

        case let .start(setup, id):
            rebuild(setup: setup, snapshot: nil, matchId: id)
            out.notices.append(.rebuilt)

        case let .forfeit(loser):
            match.forceFinish()
            out.merge(finish(forfeit: loser))

        case let .rematchVote(seat):
            out.notices.append(.rematchVote(seat: seat))

        case let .emote(seat, id):
            if seat != localSeat { out.notices.append(.emote(seat: seat, id: id)) }

        case let .peer(seat, connected):
            if seat != localSeat { out.notices.append(.peer(seat: seat, connected: connected)) }

        case let .error(code, _):
            if code == "bad_turn" || code == "bad_result" { out.notices.append(.needResync) }

        case let .welcome(seat, _, _):
            localSeat = seat

        case .lobby, .pong, .unknown:
            break
        }
        return out
    }

    /// Replaces the match (new match, rematch or reconnect).
    public mutating func rebuild(setup: MatchSetup, snapshot: MatchSnapshot?, matchId id: Int) {
        var m = Match(setup: setup, skills: skills, config: config)
        if let snapshot { m.apply(snapshot) }
        match = m
        matchId = id
        finished = false
        winner = nil
        forfeitLoser = nil
        dropSeat = nil
        dropPly = nil
        pendingResults = [:]
    }

    /// Ends the match locally (e.g. the player leaves).
    public mutating func concede() -> SessionOutput {
        match.forceFinish()
        return finish(forfeit: localSeat)
    }
}
