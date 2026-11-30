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
    /// Turn bookkeeping (shared, unit-tested logic in MergeCore). It changes every
    /// frame, so it is not observed; views read the cached HUD values below.
    @ObservationIgnored private(set) var session: VersusSession
    var match: Match { session.match }
    private(set) var localSeat: Int
    private(set) var setup: MatchSetup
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
    /// Counts emotes, so the same emoji sent twice pops a fresh bubble.
    private(set) var emoteSerial = 0
    /// The ply whose turn the HUD shows (changes once per turn, also for a bonus turn of the
    /// same seat), so the turn banner can announce each new turn.
    private(set) var turnPly = 0
    static let emotes = ["👋", "😆", "😭", "😤", "👍", "🙏"]
    /// The 3D hero entrance over the jar while it plays (either seat).
    private(set) var heroShowcase: HeroShowcase?
    /// The "新角色收录！" card on screen (my own new characters and trophies).
    private(set) var discovery: Discovery?
    /// The latest merge chain (2+), flashed in the HUD for a moment.
    private(set) var combo: ComboFlash?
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
    /// The ply whose turn UI was last started (detects turn changes from corrections).
    @ObservationIgnored private var begunPly = -1
    @ObservationIgnored private var madeTiers: [Int] = []
    @ObservationIgnored private var capturedChars: [CharacterInfo] = []
    @ObservationIgnored private var toastClock: Double = 0
    @ObservationIgnored private var lastTickSecond = 99
    @ObservationIgnored private var recorded = false
    @ObservationIgnored private var turnAnnounced = -1
    @ObservationIgnored private var emoteClock: Double = 0
    /// Exact turn clock; `timeLeft` publishes it in 0.1 s steps so the HUD is not rebuilt every frame.
    @ObservationIgnored private var turnClock: Double = 12
    /// Match whose stats (captures, chains, album unlocks, recorded result) are being tallied.
    /// A reconnect sync of the same match keeps them; only a new match resets them.
    @ObservationIgnored private var statsMatchId = -1
    /// A "对手掉线了" notice was shown and not yet answered by "对手回来了".
    @ObservationIgnored private var peerAway = false
    @ObservationIgnored private var showcaseClock: Double = 0
    @ObservationIgnored private var comboClock: Double = 0
    @ObservationIgnored private var discoveries = DiscoveryFeed()

    var sets: [String] { setup.sets }
    var names: [String] { setup.names }
    var opponentSeat: Int { Seat.other(localSeat) }
    var isOnline: Bool { if case .online = opponent { return true } else { return false } }
    var isMyTurn: Bool { phase == .aiming && currentSeat == localSeat && !finished }
    var canCallHero: Bool { isMyTurn && match.canCallHero(seat: localSeat) }
    var aiLevel: AILevel? { if case .ai(let l) = opponent { return l } else { return nil } }
    var client: RoomClient? { if case .online(let c) = opponent { return c } else { return nil } }

    init(mySet: String, level: AILevel, app: AppModel) {
        self.app = app
        opponent = .ai(level)
        let aiSet = ["A", "B", "C"].filter { $0 != mySet }.randomElement() ?? "B"
        let setup = MatchSetup(seed: UInt32.random(in: 1...UInt32.max), firstSeat: Int.random(in: 0...1),
                               sets: [mySet, aiSet], names: [app.nickname, "电脑 · \(level.title)"],
                               turnsEach: DebugLaunch.turns ?? 30)
        let sess = VersusSession(setup: setup, localSeat: 0, networked: false)
        session = sess
        localSeat = 0
        self.setup = setup
        scene = JarScene(config: sess.match.world.config, ownerSets: setup.sets, versus: true)
        scene.driver = self
        scene.showTierNumbers = app.settings.tierNumbers
        scene.localSeat = 0
        beginTurn()
    }

    init(client: RoomClient, setup: MatchSetup, matchId: Int, app: AppModel) {
        self.app = app
        opponent = .online(client)
        let sess = VersusSession(setup: setup, localSeat: client.seat ?? 0, matchId: matchId, networked: true)
        session = sess
        localSeat = sess.localSeat
        self.setup = setup
        matchNumber = matchId
        statsMatchId = matchId
        scene = JarScene(config: sess.match.world.config, ownerSets: setup.sets, versus: true)
        scene.driver = self
        scene.showTierNumbers = app.settings.tierNumbers
        scene.localSeat = sess.localSeat
        client.onMessage = { [weak self] m in
            guard let self else { return }
            self.apply(self.session.receive(m))
        }
        beginTurn()
        // Rejoining a running (or finished) match from the lobby: adopt the server's state.
        if let s = client.rejoinSync {
            apply(session.receive(s))
            if let f = client.rejoinForfeit { apply(session.receive(f)) }
        }
    }

    // MARK: Turn flow

    private func beginTurn() {
        refreshHUD()
        guard !finished else { return }
        begunPly = match.ply
        if turnPly != match.ply { turnPly = match.ply }
        turnClock = Double(match.setup.turnSeconds)
        timeLeft = turnClock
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
        if localSeat != session.localSeat { localSeat = session.localSeat }
        if setup != match.setup { setup = match.setup }
        if finished != session.finished { finished = session.finished }
        if winner != session.winner { winner = session.winner }
        if forfeitLoser != session.forfeitLoser { forfeitLoser = session.forfeitLoser }
        // Runs every frame while a drop resolves: only write (and so notify views) on change.
        let s = match.scores
        if scores != s { scores = s }
        let left = [match.turnsLeft(seat: 0), match.turnsLeft(seat: 1)]
        if turnsLeft != left { turnsLeft = left }
        if currentSeat != match.currentSeat { currentSeat = match.currentSeat }
        if phase != match.phase { phase = match.phase }
        if heroMeter != match.heroMeter { heroMeter = match.heroMeter }
        let p = [[match.currentPiece(seat: 0), match.nextPiece(seat: 0)], [match.currentPiece(seat: 1), match.nextPiece(seat: 1)]]
        if pieces != p { pieces = p }
        let l: Int? = s[0] == s[1] ? nil : (s[0] > s[1] ? 0 : 1)
        if lead != l { lead = l }
    }

    // MARK: JarSceneDriver

    func jarTick(_ dt: Double) {
        tickPresentation(dt)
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
            // apply() refreshes the HUD phase, so remember whether this was a hero entrance first.
            let wasHeroing = match.phase == .heroing
            apply(session.advance(dt))
            // After a hero entrance the same seat continues aiming (no turnEnded event).
            if wasHeroing && match.phase == .aiming { beginTurnIfReady() }
        case .finished:
            break
        }
        scene.sync(match.world.bodies)
        if phase != match.phase || scores != match.scores || heroMeter != match.heroMeter { refreshHUD() }
    }

    /// HUD extras: the hero layer and combo flash always run on (so they clear); discovery
    /// cards wait while paused.
    private func tickPresentation(_ dt: Double) {
        if heroShowcase != nil {
            showcaseClock -= dt
            if showcaseClock <= 0 { heroShowcase = nil }
        }
        if combo != nil {
            comboClock -= dt
            if comboClock <= 0 { combo = nil }
        }
        guard !paused, !finished else { return }
        // A card covers the HUD (turn banner and countdown): none starts while I aim, and one
        // still up when my turn begins leaves at once (shown again later if it was cut short).
        // None starts during a hero entrance either, so the two never play on top of each other.
        if isMyTurn && discovery != nil { discoveries.interrupt() }
        let card = discoveries.tick(dt, startNew: !isMyTurn && heroShowcase == nil)
        if card?.id != discovery?.id { discovery = card }
    }

    /// Announces a first-time character (per the saved profile).
    private func discover(_ c: CharacterInfo?, captured: Bool) {
        guard let app, let c else { return }
        discoveries.offer(c, captured: captured, profile: app.profile)
    }

    private func beginTurnIfReady() {
        // After a hero entrance the same seat continues aiming.
        refreshHUD()
        let seat = match.currentSeat
        // The cut-in ran while the clock was frozen: leave at least 5 s to re-aim after it.
        if turnClock < 5 {
            turnClock = 5
            timeLeft = 5
            lastTickSecond = 99
        }
        scene.setHeld(tier: useNext ? match.nextPiece(seat: seat) : match.currentPiece(seat: seat), owner: seat,
                      x: seat == localSeat ? aimX : scene.heldX)
        scene.aimEnabled = seat == localSeat
        if seat == localSeat { scene.updateAim(x: aimX, bodies: match.world.bodies) }
    }

    private func tickAiming(_ dt: Double) {
        let seat = match.currentSeat
        turnClock = max(0, turnClock - dt)
        let shown = (turnClock * 10).rounded(.up) / 10
        if shown != timeLeft { timeLeft = shown }
        if seat == localSeat && DebugLaunch.autoplay && !isOnline {
            driveAI(.normal, dt)
            return
        }
        if seat == localSeat {
            let sec = Int(ceil(turnClock))
            if sec <= 3 && sec != lastTickSecond && sec > 0 {
                lastTickSecond = sec
                SoundEngine.shared.tick()
                // A light tap with each of the last three ticks (the banner pulses with it).
                if app?.settings.gentle != true { Haptics.shared.select() }
            }
            if turnClock <= 0 { jarRelease(x: aimX) }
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
        guard session.isMyTurn else { return }
        aimX = x
        scene.updateAim(x: x, bodies: match.world.bodies)
    }

    func jarRelease(x: Double) {
        guard session.isMyTurn else { return }
        aimX = x
        let out = session.localDrop(x: scene.heldX, useNext: useNext)
        guard !out.events.isEmpty else { return }
        apply(out)
        afterDrop()
    }

    /// Swap between the two visible pieces.
    func toggleNext() {
        guard session.isMyTurn else { return }
        useNext.toggle()
        let tier = useNext ? match.nextPiece(seat: localSeat) : match.currentPiece(seat: localSeat)
        scene.setHeld(tier: tier, owner: localSeat, x: aimX)
        scene.updateAim(x: aimX, bodies: match.world.bodies)
        SoundEngine.shared.swap()
        Haptics.shared.select()
    }

    func callHero() {
        guard session.isMyTurn, match.canCallHero(seat: localSeat) else { return }
        let out = session.localHero()
        guard !out.events.isEmpty else { return }
        heroes[localSeat] += 1
        apply(out)
        refreshHUD()
        scene.aimEnabled = false
    }

    private func afterDrop() {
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
            let seat = match.currentSeat
            if seat == localSeat {
                callHero()   // autoplay of the local seat (screenshots)
            } else {
                apply(session.remoteHero(seat: seat, ply: match.ply))
            }
            return
        }
        // Show the AI choosing its piece and aiming, then drop.
        let tier = d.move.useNext ? match.nextPiece(seat: match.currentSeat) : match.currentPiece(seat: match.currentSeat)
        if scene.heldTier != tier { scene.setHeld(tier: tier, owner: match.currentSeat, x: scene.heldX) }
        scene.glideHeld(to: d.move.x, bodies: match.world.bodies)
        if aiClock > 1.3 && abs(scene.heldX - match.world.config.clampDropX(d.move.x, tier: max(tier, 1))) < 1.5 {
            let seat = match.currentSeat
            if seat == localSeat {
                useNext = d.move.useNext
                jarRelease(x: d.move.x)   // autoplay of the local seat (screenshots)
            } else {
                apply(session.remoteDrop(seat: seat, ply: match.ply, x: d.move.x, useNext: d.move.useNext))
            }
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
            if mine > 0 && theirs > 0 {
                show("互相挤出!", "你 +\(theirs) · 对手 +\(mine)", tint: 0xFF6F61)
            } else if mine > 0 {
                show("被挤出去了!", "对手 +\(mine) 分", tint: Theme.seatHex[1])
            } else if theirs > 0 {
                show("挤出对手!", "你 +\(theirs) 分", tint: Theme.seatHex[0])
            }
        case .turnEnded(let ply, _, let bonus):
            onTurnEnded(ply: ply, bonus: bonus)
        case .heroCalled(let seat, let skill):
            if let crown = Catalog.shared.crown(of: sets[seat]) {
                scene.heroCutIn(character: crown, title: "\(crown.name) 登场!", subtitle: skill.versusText,
                                color: Theme.seatColor(seat == localSeat ? 0 : 1))
                let mine = seat == localSeat
                heroShowcase = HeroShowcase(character: crown, skillTitle: skill.title, color: Theme.setColor(sets[seat]),
                                            caller: mine ? "我方主角" : "对手主角",
                                            callerColor: Theme.seatSwiftUI(mine ? 0 : 1),
                                            jarFrame: scene.hostFrameInWindow)
                showcaseClock = HeroShowcase.duration
            }
            SoundEngine.shared.hero()
            Haptics.shared.hero()
        case .heroMeter(let seat, let value):
            if value >= Match.heroMax && seat == localSeat {
                show("主角能量满了!", "轮到你时可以呼叫主角", tint: 0xF5B700)
                Haptics.shared.success()
            }
        case .finished:
            break   // reported by the session as a notice (after authoritative results)
        }
    }

    /// Sends outgoing messages, plays events and reacts to session notices.
    private func apply(_ out: SessionOutput) {
        if let c = client { for m in out.send { c.send(m) } }
        for e in out.events { handle(e) }
        for n in out.notices { notice(n) }
        refreshHUD()
    }

    private func notice(_ n: SessionNotice) {
        switch n {
        case .opponentAim(let x):
            remoteAimX = x
        case let .opponentDrop(seat, x, tier):
            scene.markDrop(x: x, owner: seat)
            _ = tier
            afterDrop()
        case .opponentHero(let seat):
            heroes[seat] += 1
            scene.aimEnabled = false
        case .rebuilt:
            onRebuilt()
        case .corrected:
            scene.sync(match.world.bodies)
            // A late or out-of-band result can move the match to a new turn.
            if match.phase == .aiming && !finished && match.ply != begunPly { beginTurn() }
        case .needResync:
            show("同步中…", "正在和对手重新对齐", tint: 0x8A8A8A)
            client?.resync()
        case .forfeit:
            break
        case .rematchVote(let seat):
            rematchVotes.insert(seat)
        case let .emote(seat, id):
            showEmote(seat: seat, id: id)
            Haptics.shared.select()
        case let .peer(_, connected):
            // The server announces every reconnect; only answer a drop-out the player was told about.
            if !connected {
                peerAway = true
                show("对手掉线了", "等待对方重连（60 秒）", tint: 0x8A8A8A)
            } else if peerAway {
                peerAway = false
                show("对手回来了", "继续对战!", tint: 0x5CC46B)
            }
        case .finished(let w):
            finish(winner: w)
        }
    }

    private func seatColorIndex(_ seat: Int) -> Int { seat == localSeat ? 0 : 1 }

    private func track(_ w: WorldEvent) {
        switch w {
        case .merged(let m):
            bestChain[m.owner] = max(bestChain[m.owner], m.chain)
            if m.chain >= 2 {
                combo = ComboFlash(chain: m.chain, owner: m.owner)
                comboClock = ComboFlash.duration
            }
            if m.owner == localSeat {
                madeTiers.append(m.tier)
                discover(Catalog.shared.character(set: sets[localSeat], tier: m.tier), captured: false)
            }
            if m.captured {
                captures[m.owner] += 1
                if m.owner == localSeat, let c = Catalog.shared.character(set: sets[opponentSeat], tier: m.tier - 1) {
                    capturedChars.append(c)
                    discover(c, captured: true)
                }
            }
        case .bubblePopped(_, _, let tier, let prev, let owner, _):
            if owner == localSeat {
                madeTiers.append(tier)
                discover(Catalog.shared.character(set: sets[localSeat], tier: tier), captured: false)
            }
            if prev != owner {
                captures[owner] += 1
                if owner == localSeat, let c = Catalog.shared.character(set: sets[opponentSeat], tier: max(tier - 1, 1)) {
                    capturedChars.append(c)
                    discover(c, captured: true)
                }
            }
        case .skill(let s):
            let t = Feedback.skillToast(s, ownerSets: sets, solo: false)
            show(t.title, t.detail, tint: Theme.seatHex[seatColorIndex(s.owner)])
            if s.skill == .spotlight || s.skill == .courage {
                captures[s.owner] += s.affectedIds.count
                // Stolen pieces go into the 战利品图鉴 like merge captures.
                if s.owner == localSeat {
                    for id in s.affectedIds {
                        if let b = match.world.body(id: id), b.tier > 0,
                           let c = Catalog.shared.character(set: sets[opponentSeat], tier: b.tier) {
                            capturedChars.append(c)
                            discover(c, captured: true)
                        }
                    }
                }
            }
        case .graduated(_, let owner, _, _, _, _):
            show("王冠毕业!", "+4096 分归\(owner == localSeat ? "你" : "对手")", tint: 0xF5B700)
        case .impact:
            break
        }
    }

    private func onTurnEnded(ply: Int, bonus: Bool) {
        _ = ply
        if bonus { show("拍立得!", "\(match.currentSeat == localSeat ? "你" : "对手")再投一次", tint: 0xFF8A3D) }
        if match.phase == .aiming { beginTurn() }
    }

    // MARK: Rebuild

    /// The session replaced its match (new match, rematch or reconnect sync).
    private func onRebuilt() {
        matchNumber = max(matchNumber, session.matchId)
        scene.ownerSets = match.setup.sets
        scene.localSeat = localSeat
        scene.reset()
        // A reconnect sync replays the same match: keep its result and tallies, so a finished
        // match is not recorded twice and nothing gathered before the reconnect is lost.
        if session.matchId != statsMatchId {
            statsMatchId = session.matchId
            report = nil
            recorded = false
            rematchVotes = []
            captures = [0, 0]
            bestChain = [0, 0]
            heroes = [0, 0]
            madeTiers = []
            capturedChars = []
            turnAnnounced = -1
            // The last match was recorded: the profile now knows its characters.
            discoveries.clear(forget: true)
            discovery = nil
        }
        heroShowcase = nil
        combo = nil
        begunPly = -1
        aiTask?.cancel()
        aiTask = nil
        refreshHUD()
        scene.sync(match.world.bodies)
        if match.phase == .aiming { beginTurn() } else { afterDrop() }
    }

    // MARK: End

    private func finish(winner w: Int?) {
        // The result card lists the new characters; the HUD extras give way to it.
        discoveries.clear(forget: false)
        discovery = nil
        heroShowcase = nil
        combo = nil
        scene.aimEnabled = false
        scene.setHeld(tier: nil, owner: 0, x: aimX)
        refreshHUD()
        guard !recorded, let app else { return }
        let won = w == localSeat
        let draw = w == nil
        if won { SoundEngine.shared.win(); Haptics.shared.success() } else if draw { SoundEngine.shared.crown() } else { SoundEngine.shared.lose() }
        recorded = true
        let made = madeTiers.compactMap { Catalog.shared.character(set: sets[localSeat], tier: $0) }
        var xp: Int
        switch opponent {
        case .ai(let l): xp = won ? 22 + 10 * l.rawValue : (draw ? 15 + 5 * l.rawValue : 8)
        case .online: xp = won ? 45 : (draw ? 30 : 18)
        }
        xp += min(captures[localSeat], 20)
        let online = isOnline
        let level = aiLevel
        let myChain = bestChain[localSeat]
        let myHeroes = heroes[localSeat]
        report = app.record(made: made, captured: capturedChars, xp: xp) { p in
            // A draw counts as neither a win nor a loss.
            if online {
                if won { p.onlineWins += 1 } else if !draw { p.onlineLosses += 1 }
            } else {
                if won { p.versusWins += 1 } else if !draw { p.versusLosses += 1 }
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
            matchNumber += 1
            session.rebuild(setup: setup, snapshot: nil, matchId: matchNumber)
            onRebuilt()
        case .online(let c):
            rematchVotes.insert(localSeat)
            c.send(.rematch)
        }
    }

    func leave() {
        aiTask?.cancel()
        // 中途离开判负: record the loss here instead of relying on the server's echo arriving in time.
        if isOnline && !session.finished { apply(session.concede()) }
        client?.leave()
    }

    func sendEmote(_ id: Int) {
        client?.send(.emote(id: id))
        showEmote(seat: localSeat, id: id)
    }

    private func showEmote(seat: Int, id: Int) {
        guard id >= 0 && id < Self.emotes.count else { return }
        emote = (seat, Self.emotes[id])
        emoteSerial += 1
        emoteClock = 2.2
        SoundEngine.shared.tap()
    }
}
