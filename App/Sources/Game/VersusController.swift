import MergeCore
import Observation
import SwiftUI
import UIKit

/// Drives a versus match (「合成占领」) against the computer or an online player.
@Observable
final class VersusController: JarSceneDriver {
    enum Opponent {
        case ai(AILevel)
        case online(RoomClient)
    }

    let opponent: Opponent
    let scene: JarScene
    private(set) var localSeat: Int
    private(set) var match: Match
    private(set) var matchNumber = 1

    // HUD state
    private(set) var scores = [0, 0]
    private(set) var turnsLeft = [30, 30]
    private(set) var currentSeat = 0
    private(set) var phase: MatchPhase = .aiming
    private(set) var heroMeter = [0, 0]
    private(set) var pieces: [[Int]] = [[1, 1], [1, 1]]
    private(set) var useNext = false
    private(set) var timeLeft: Double = 12
    private(set) var toast: Toast?
    private(set) var finished = false
    private(set) var winner: Int?
    private(set) var forfeitLoser: Int?
    private(set) var report: GameReport?
    private(set) var opponentThinking = false
    private(set) var rematchVotes: Set<Int> = []
    private(set) var captures = [0, 0]
    private(set) var bestChain = [0, 0]
    private(set) var heroes = [0, 0]
    private(set) var lead: Int?
    /// Latest emote bubble to show (seat + emoji).
    private(set) var emote: (seat: Int, text: String)?
    static let emotes = ["👋", "😆", "😭", "😤", "👍", "🙏"]
    var paused = false

    @ObservationIgnored private weak var app: AppModel?
    @ObservationIgnored private var aimX: Double = 180
    @ObservationIgnored private var lastAimSent: Double = -1
    @ObservationIgnored private var aimSendClock: Double = 0
    @ObservationIgnored private var aiDecision: (hero: Bool, move: MatchAI.Move)?
    @ObservationIgnored private var aiTask: Task<Void, Never>?
    @ObservationIgnored private var aiClock: Double = 0
    @ObservationIgnored private var aiHeroDone = false
    @ObservationIgnored private var remoteAimX: Double?
    @ObservationIgnored private var dropSeat: Int?
    @ObservationIgnored private var dropPly: Int?
    @ObservationIgnored private var pendingResults: [Int: MatchSnapshot] = [:]
    @ObservationIgnored private var madeTiers: [Int] = []
    @ObservationIgnored private var capturedChars: [CharacterInfo] = []
    @ObservationIgnored private var toastClock: Double = 0
    @ObservationIgnored private var lastTickSecond = 99
    @ObservationIgnored private var recorded = false
    @ObservationIgnored private var turnAnnounced = -1
    @ObservationIgnored private var emoteClock: Double = 0

    var setup: MatchSetup { match.setup }
    var sets: [String] { match.setup.sets }
    var names: [String] { match.setup.names }
    var opponentSeat: Int { Seat.other(localSeat) }
    var isOnline: Bool { if case .online = opponent { return true } else { return false } }
    var isMyTurn: Bool { phase == .aiming && currentSeat == localSeat && !finished }
    var canCallHero: Bool { isMyTurn && match.canCallHero(seat: localSeat) }
    var aiLevel: AILevel? { if case .ai(let l) = opponent { return l } else { return nil } }
    var client: RoomClient? { if case .online(let c) = opponent { return c } else { return nil } }

    init(mySet: String, level: AILevel, app: AppModel) {
        self.app = app
        opponent = .ai(level)
        localSeat = 0
        let aiSet = ["A", "B", "C"].filter { $0 != mySet }.randomElement() ?? "B"
        let setup = MatchSetup(seed: UInt32.random(in: 1...UInt32.max), firstSeat: Int.random(in: 0...1),
                               sets: [mySet, aiSet], names: [app.nickname, "电脑 · \(level.title)"],
                               turnsEach: DebugLaunch.turns ?? 30)
        let m = Match(setup: setup)
        match = m
        scene = JarScene(config: m.world.config, ownerSets: setup.sets, versus: true)
        scene.driver = self
        scene.showTierNumbers = app.settings.tierNumbers
        scene.localSeat = 0
        beginTurn()
    }

    init(client: RoomClient, setup: MatchSetup, matchId: Int, app: AppModel) {
        self.app = app
        opponent = .online(client)
        localSeat = client.seat ?? 0
        let m = Match(setup: setup)
        match = m
        matchNumber = matchId
        scene = JarScene(config: m.world.config, ownerSets: setup.sets, versus: true)
        scene.driver = self
        scene.showTierNumbers = app.settings.tierNumbers
        scene.localSeat = localSeat
        client.onMessage = { [weak self] m in self?.onServer(m) }
        beginTurn()
    }

    // MARK: Turn flow

    private func beginTurn() {
        refreshHUD()
        guard !finished else { return }
        timeLeft = Double(match.setup.turnSeconds)
        lastTickSecond = 99
        useNext = false
        aiDecision = nil
        aiHeroDone = false
        aiClock = 0
        remoteAimX = nil
        let seat = match.currentSeat
        scene.setHeld(tier: match.currentPiece(seat: seat), owner: seat, x: aimX)
        scene.aimEnabled = seat == localSeat
        scene.updateAim(x: seat == localSeat ? aimX : 180, bodies: match.world.bodies)
        if seat == localSeat && turnAnnounced != match.ply {
            turnAnnounced = match.ply
            SoundEngine.shared.yourTurn()
            Haptics.shared.select()
        }
    }

    private func refreshHUD() {
        scores = match.scores
        turnsLeft = [match.turnsLeft(seat: 0), match.turnsLeft(seat: 1)]
        currentSeat = match.currentSeat
        phase = match.phase
        heroMeter = match.heroMeter
        pieces = [[match.currentPiece(seat: 0), match.nextPiece(seat: 0)], [match.currentPiece(seat: 1), match.nextPiece(seat: 1)]]
        let s = scores
        lead = s[0] == s[1] ? nil : (s[0] > s[1] ? 0 : 1)
    }

    // MARK: JarSceneDriver

    func jarTick(_ dt: Double) {
        if toast != nil {
            toastClock -= dt
            if toastClock <= 0 { toast = nil }
        }
        if emote != nil {
            emoteClock -= dt
            if emoteClock <= 0 { emote = nil }
        }
        guard !paused else { return }
        if finished { scene.sync(match.world.bodies); return }

        switch match.phase {
        case .aiming:
            tickAiming(dt)
        case .simulating, .heroing:
            for e in match.advance(dt) { handle(e) }
            if match.phase == .aiming && phase != .aiming { beginTurnIfReady() }
        case .finished:
            break
        }
        scene.sync(match.world.bodies)
        if phase != match.phase || scores != match.scores || heroMeter != match.heroMeter { refreshHUD() }
    }

    private func beginTurnIfReady() {
        // After a hero entrance the same seat continues aiming.
        refreshHUD()
        let seat = match.currentSeat
        scene.setHeld(tier: useNext ? match.nextPiece(seat: seat) : match.currentPiece(seat: seat), owner: seat, x: aimX)
        scene.aimEnabled = seat == localSeat
    }

    private func tickAiming(_ dt: Double) {
        let seat = match.currentSeat
        timeLeft = max(0, timeLeft - dt)
        if seat == localSeat && DebugLaunch.autoplay && !isOnline {
            driveAI(.normal, dt)
            return
        }
        if seat == localSeat {
            let sec = Int(ceil(timeLeft))
            if sec <= 3 && sec != lastTickSecond && sec > 0 {
                lastTickSecond = sec
                SoundEngine.shared.tick()
            }
            if timeLeft <= 0 { jarRelease(x: aimX) }
            if let c = client {
                aimSendClock -= dt
                if aimSendClock <= 0 && abs(lastAimSent - aimX) > 0.5 {
                    aimSendClock = 0.08
                    lastAimSent = aimX
                    c.send(.aim(x: aimX))
                }
            }
            return
        }
        switch opponent {
        case .ai(let level):
            driveAI(level, dt)
        case .online:
            if let x = remoteAimX { scene.glideHeld(to: x, bodies: match.world.bodies) }
        }
    }

    // MARK: Local input

    func jarAim(x: Double) {
        guard isMyTurn else { return }
        aimX = x
        scene.updateAim(x: x, bodies: match.world.bodies)
    }

    func jarRelease(x: Double) {
        guard isMyTurn else { return }
        aimX = x
        let x = scene.heldX
        let ply = match.ply
        let choice = useNext
        guard match.drop(x: x, useNext: choice) != nil else { return }
        dropSeat = localSeat
        dropPly = ply
        client?.send(.drop(ply: ply, x: x, useNext: choice))
        afterDrop()
    }

    /// Swap between the two visible pieces.
    func toggleNext() {
        guard isMyTurn else { return }
        useNext.toggle()
        let tier = useNext ? match.nextPiece(seat: localSeat) : match.currentPiece(seat: localSeat)
        scene.setHeld(tier: tier, owner: localSeat, x: aimX)
        scene.updateAim(x: aimX, bodies: match.world.bodies)
        SoundEngine.shared.swap()
        Haptics.shared.select()
    }

    func callHero() {
        guard canCallHero else { return }
        client?.send(.hero(ply: match.ply))
        performHero()
    }

    private func performHero() {
        let seat = match.currentSeat
        let events = match.callHero()
        guard !events.isEmpty else { return }
        heroes[seat] += 1
        for e in events { handle(e) }
        refreshHUD()
        scene.aimEnabled = false
    }

    private func afterDrop() {
        if let seat = dropSeat, seat != localSeat { scene.markDrop(x: scene.heldX, owner: seat) }
        SoundEngine.shared.drop()
        scene.setHeld(tier: nil, owner: 0, x: aimX)
        scene.aimEnabled = false
        scene.clearHighlight()
        useNext = false
        opponentThinking = false
        refreshHUD()
    }

    // MARK: AI

    private func driveAI(_ level: AILevel, _ dt: Double) {
        aiClock += dt
        if aiDecision == nil && aiTask == nil {
            opponentThinking = true
            let snapshot = match
            let salt = UInt64.random(in: 1...UInt64.max)
            aiTask = Task { [weak self] in
                let result = await Task.detached(priority: .userInitiated) { () -> (Bool, MatchAI.Move) in
                    let hero = MatchAI.shouldCallHero(snapshot, level: level, salt: salt)
                    var m = snapshot
                    if hero {
                        m.callHero()
                        _ = m.simulateToTurnEnd()
                    }
                    return (hero, MatchAI.chooseMove(m, level: level, salt: salt))
                }.value
                guard let self else { return }
                self.aiDecision = (result.0, result.1)
                self.aiTask = nil
            }
            return
        }
        guard let d = aiDecision, aiClock > 0.7 else { return }
        if d.hero && !aiHeroDone {
            aiHeroDone = true
            performHero()
            return
        }
        // Show the AI choosing its piece and aiming, then drop.
        let tier = d.move.useNext ? match.nextPiece(seat: match.currentSeat) : match.currentPiece(seat: match.currentSeat)
        if scene.heldTier != tier { scene.setHeld(tier: tier, owner: match.currentSeat, x: scene.heldX) }
        scene.glideHeld(to: d.move.x, bodies: match.world.bodies)
        if aiClock > 1.3 && abs(scene.heldX - match.world.config.clampDropX(d.move.x, tier: max(tier, 1))) < 1.5 {
            dropSeat = match.currentSeat
            dropPly = match.ply
            if match.drop(x: d.move.x, useNext: d.move.useNext) != nil { afterDrop() }
        }
    }

    // MARK: Events

    private func show(_ title: String, _ detail: String, tint: UInt32) {
        toast = Toast(title: title, detail: detail, tint: tint)
        toastClock = 2.4
    }

    private func handle(_ e: MatchEvent) {
        switch e {
        case .world(let w):
            scene.play(w)
            Feedback.handle(w, ownerSets: sets)
            track(w)
        case .dropped:
            break
        case .overflow(let removed):
            scene.playOverflow(removed)
            SoundEngine.shared.overflow()
            Haptics.shared.warning()
            let mine = removed.filter { $0.owner == localSeat }.reduce(0) { $0 + $1.value }
            let theirs = removed.filter { $0.owner != localSeat }.reduce(0) { $0 + $1.value }
            if mine > 0 { show("被挤出去了!", "对手 +\(mine) 分", tint: Theme.seatHex[1]) }
            if theirs > 0 { show("挤出对手!", "你 +\(theirs) 分", tint: Theme.seatHex[0]) }
        case .turnEnded(let ply, _, let bonus):
            onTurnEnded(ply: ply, bonus: bonus)
        case .heroCalled(let seat, let skill):
            if let crown = Catalog.shared.crown(of: sets[seat]) {
                scene.heroCutIn(character: crown, title: "\(crown.name) 登场!", subtitle: skill.versusText,
                                color: Theme.seatColor(seat == localSeat ? 0 : 1))
            }
            SoundEngine.shared.hero()
            Haptics.shared.hero()
        case .heroMeter(let seat, let value):
            if value >= Match.heroMax && seat == localSeat {
                show("主角能量满了!", "轮到你时可以呼叫主角", tint: 0xF5B700)
                Haptics.shared.success()
            }
        case .finished:
            // Use the current state: an authoritative snapshot may have just been applied.
            finish(winner: match.winner)
        }
    }

    private func seatColorIndex(_ seat: Int) -> Int { seat == localSeat ? 0 : 1 }

    private func track(_ w: WorldEvent) {
        switch w {
        case .merged(let m):
            bestChain[m.owner] = max(bestChain[m.owner], m.chain)
            if m.owner == localSeat { madeTiers.append(m.tier) }
            if m.captured {
                captures[m.owner] += 1
                if m.owner == localSeat, let c = Catalog.shared.character(set: sets[opponentSeat], tier: m.tier - 1) {
                    capturedChars.append(c)
                }
            }
        case .bubblePopped(_, _, let tier, let prev, let owner, _):
            if owner == localSeat { madeTiers.append(tier) }
            if prev != owner {
                captures[owner] += 1
                if owner == localSeat, let c = Catalog.shared.character(set: sets[opponentSeat], tier: max(tier - 1, 1)) {
                    capturedChars.append(c)
                }
            }
        case .skill(let s):
            let t = Feedback.skillToast(s, ownerSets: sets, solo: false)
            show(t.title, t.detail, tint: Theme.seatHex[seatColorIndex(s.owner)])
            if s.skill == .spotlight || s.skill == .courage { captures[s.owner] += s.affectedIds.count }
        case .graduated(_, let owner, _, _, _, _):
            show("王冠毕业!", "+4096 分归\(owner == localSeat ? "你" : "对手")", tint: 0xF5B700)
        case .impact:
            break
        }
    }

    private func onTurnEnded(ply: Int, bonus: Bool) {
        let seat = dropSeat
        let p = dropPly ?? (ply - 1)
        dropSeat = nil
        dropPly = nil
        if let c = client {
            if seat == localSeat {
                c.send(.result(ply: p, snapshot: match.snapshot()))
            } else if let snap = pendingResults.removeValue(forKey: p) {
                match.apply(snap)
            }
        }
        if bonus { show("拍立得!", "\(match.currentSeat == localSeat ? "你" : "对手")再投一次", tint: 0xFF8A3D) }
        if match.phase == .aiming { beginTurn() }
    }

    // MARK: Online

    private func onServer(_ m: ServerMessage) {
        switch m {
        case let .aim(seat, x):
            if seat != localSeat { remoteAimX = x }
        case let .hero(seat, ply):
            if seat != localSeat && ply == match.ply && match.phase == .aiming { performHero() }
        case let .drop(seat, ply, x, useNext):
            guard seat != localSeat else { return }
            if ply == match.ply && match.phase == .aiming {
                let tier = useNext ? match.nextPiece(seat: seat) : match.currentPiece(seat: seat)
                scene.setHeld(tier: tier, owner: seat, x: x)
                dropSeat = seat
                dropPly = ply
                if match.drop(x: x, useNext: useNext) != nil { afterDrop() }
            }
        case let .result(seat, ply, snapshot):
            guard seat != localSeat else { return }
            if match.isResolving && dropPly == ply && dropSeat == seat {
                // Still animating that drop locally: adopt the result when it settles.
                pendingResults[ply] = snapshot
            } else if snapshot.ply >= match.ply && !(match.isResolving && dropSeat == localSeat) {
                // The sender's simulation is authoritative for its own turn.
                match.apply(snapshot)
                scene.sync(match.world.bodies)
                if snapshot.finished {
                    if finished {
                        winner = match.winner
                        refreshHUD()
                    } else {
                        finish(winner: match.winner)
                    }
                } else {
                    beginTurn()
                }
            }
        case let .error(code, _):
            if code == "bad_turn" || code == "bad_result" {
                // Out of step with the server: reconnect to receive a full sync.
                show("同步中…", "正在和对手重新对齐", tint: 0x8A8A8A)
                client?.resync()
            }
        case let .sync(setup, _, snapshot, pending, hero, finishedFlag):
            guard let setup else { return }
            rebuild(setup: setup, snapshot: snapshot)
            if finishedFlag && snapshot?.finished == true { finish(winner: match.winner); return }
            if let hero, hero.ply == match.ply {
                _ = match.callHero()
                _ = match.simulateToTurnEnd()
            }
            if let pd = pending, pd.ply == match.ply {
                dropSeat = pd.seat
                dropPly = pd.ply
                if match.drop(x: pd.x, useNext: pd.useNext ?? false) != nil { afterDrop() }
            } else {
                beginTurn()
            }
        case let .start(setup, matchId):
            matchNumber = matchId
            rebuild(setup: setup, snapshot: nil)
            beginTurn()
        case let .forfeit(loser):
            forfeitLoser = loser
            match.forceFinish()
            finish(winner: Seat.other(loser))
        case let .rematchVote(seat):
            rematchVotes.insert(seat)
        case let .emote(seat, id):
            if seat != localSeat { showEmote(seat: seat, id: id); Haptics.shared.select() }
        case let .peer(_, connected):
            if !connected { show("对手掉线了", "等待对方重连（60 秒）", tint: 0x8A8A8A) }
            else { show("对手回来了", "继续对战!", tint: 0x5CC46B) }
        default:
            break
        }
    }

    private func rebuild(setup: MatchSetup, snapshot: MatchSnapshot?) {
        localSeat = client?.seat ?? localSeat
        var m = Match(setup: setup)
        if let snapshot { m.apply(snapshot) }
        match = m
        scene.ownerSets = setup.sets
        scene.localSeat = localSeat
        scene.reset()
        finished = false
        winner = nil
        forfeitLoser = nil
        report = nil
        recorded = false
        rematchVotes = []
        pendingResults = [:]
        captures = [0, 0]
        bestChain = [0, 0]
        heroes = [0, 0]
        madeTiers = []
        capturedChars = []
        dropSeat = nil
        dropPly = nil
        turnAnnounced = -1
        refreshHUD()
    }

    // MARK: End

    private func finish(winner w: Int?) {
        guard !finished else { return }
        finished = true
        winner = w
        scene.aimEnabled = false
        scene.setHeld(tier: nil, owner: 0, x: aimX)
        refreshHUD()
        if w == localSeat { SoundEngine.shared.win(); Haptics.shared.success() } else { SoundEngine.shared.lose() }
        guard !recorded, let app else { return }
        recorded = true
        let won = w == localSeat
        let made = madeTiers.compactMap { Catalog.shared.character(set: sets[localSeat], tier: $0) }
        var xp: Int
        switch opponent {
        case .ai(let l): xp = won ? 22 + 10 * l.rawValue : 8
        case .online: xp = won ? 45 : 18
        }
        xp += min(captures[localSeat], 20)
        let online = isOnline
        let level = aiLevel
        let myChain = bestChain[localSeat]
        let myHeroes = heroes[localSeat]
        report = app.record(made: made, captured: capturedChars, xp: xp) { p in
            if online {
                if won { p.onlineWins += 1 } else { p.onlineLosses += 1 }
            } else {
                if won { p.versusWins += 1 } else { p.versusLosses += 1 }
                if won, let level { p.aiWins[String(level.rawValue), default: 0] += 1 }
            }
            p.bestChain = max(p.bestChain, myChain)
            p.heroesCalled += myHeroes
        }
    }

    func rematch() {
        switch opponent {
        case .ai(let level):
            let old = match.setup
            let setup = MatchSetup(seed: UInt32.random(in: 1...UInt32.max), firstSeat: Seat.other(old.firstSeat),
                                   sets: old.sets, names: old.names)
            _ = level
            rebuild(setup: setup, snapshot: nil)
            matchNumber += 1
            beginTurn()
        case .online(let c):
            rematchVotes.insert(localSeat)
            c.send(.rematch)
        }
    }

    func leave() {
        aiTask?.cancel()
        client?.leave()
    }

    func sendEmote(_ id: Int) {
        client?.send(.emote(id: id))
        showEmote(seat: localSeat, id: id)
    }

    private func showEmote(seat: Int, id: Int) {
        guard id >= 0 && id < Self.emotes.count else { return }
        emote = (seat, Self.emotes[id])
        emoteClock = 2.2
        SoundEngine.shared.tap()
    }
}
