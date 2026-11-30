import MergeCore
import Observation
import SwiftUI
import UIKit

/// Drives a solo "经典" game: physics, rendering, feedback and the HUD state.
@Observable
final class SoloController: JarSceneDriver {
    let set: String
    let daily: Bool
    let scene: JarScene
    /// Changes every frame; views read the cached values below instead.
    @ObservationIgnored private(set) var game: SoloGame
    private(set) var score = 0
    private(set) var best: Int
    private(set) var current = 1
    private(set) var next = 1
    private(set) var heroMeter = 0
    private(set) var danger: Double = 0
    private(set) var immunity: Double = 0
    private(set) var isOver = false
    /// The finished run beat the previous best (a tie is not a record).
    private(set) var newRecord = false
    private(set) var toast: Toast?
    private(set) var report: GameReport?
    private(set) var drops = 0
    private(set) var bestChain = 0
    /// Whole seconds of line immunity left (守护 / 拍立得), for the HUD.
    private(set) var shieldSeconds = 0
    /// The 3D hero entrance over the jar while it plays.
    private(set) var heroShowcase: HeroShowcase?
    /// The "新角色收录！" card on screen.
    private(set) var discovery: Discovery?
    /// The latest merge chain (2+), flashed in the HUD for a moment.
    private(set) var combo: ComboFlash?
    var paused = false

    @ObservationIgnored private var aimX: Double = 180
    @ObservationIgnored private var madeTiers: [Int] = []
    @ObservationIgnored private var heartbeatClock: Double = 0
    @ObservationIgnored private var toastClock: Double = 0
    @ObservationIgnored private weak var app: AppModel?
    @ObservationIgnored private var recorded = false
    @ObservationIgnored private var autoClock: Double = 1
    /// A release that happened during the drop cooldown; dropped as soon as allowed.
    @ObservationIgnored private var queuedRelease: Double?
    /// Seconds of slow motion left after a big chain (4 连+), so the moment lands.
    @ObservationIgnored private var hitStop: Double = 0
    @ObservationIgnored private var showcaseClock: Double = 0
    @ObservationIgnored private var comboClock: Double = 0
    @ObservationIgnored private var discoveries = DiscoveryFeed()

    init(set: String, daily: Bool = false, app: AppModel) {
        self.set = set
        self.daily = daily
        self.app = app
        best = daily ? (app.profile.dailyBest[Daily.dayKey()] ?? 0) : (app.profile.soloBest[set] ?? 0)
        let saved: SoloGame? = daily ? nil : UserDefaults.standard.data(forKey: Self.saveKey(set))
            .flatMap { try? JSONDecoder().decode(SoloGame.self, from: $0) }
        let resumed = saved.map { !$0.isOver } ?? false
        let g = resumed ? saved! : SoloGame(set: set, seed: daily ? Daily.seed() : UInt64.random(in: 1...UInt64.max))
        game = g
        scene = JarScene(config: g.world.config, ownerSets: [set], versus: false)
        scene.driver = self
        scene.aimEnabled = true
        scene.showTierNumbers = app.settings.tierNumbers
        refreshHeld()
        if resumed {
            score = g.score
            drops = g.drops
            heroMeter = g.heroMeter
            // Tiers made before the save still unlock album entries at game over.
            madeTiers = g.tiersMade.sorted()
            // Characters made before the save were announced then: not again.
            discoveries.markKnown(madeTiers.compactMap { (t: Int) -> CharacterInfo? in Catalog.shared.character(set: set, tier: t) })
            scene.sync(g.world.bodies)
            show("已恢复上一局", "继续加油!")
        }
    }

    static func saveKey(_ set: String) -> String { "solo.save.v1.\(set)" }

    /// Saves the run so it survives the app being closed.
    func save() {
        guard !daily, !isOver, game.drops > 0, let data = try? JSONEncoder().encode(game) else { return }
        UserDefaults.standard.set(data, forKey: Self.saveKey(set))
    }

    private func clearSave() {
        UserDefaults.standard.removeObject(forKey: Self.saveKey(set))
    }

    func restart() {
        clearSave()
        // Same jar as the scene: a run saved before the bigger solo characters resumed at its old size.
        game = SoloGame(set: set, seed: daily ? Daily.seed() : UInt64.random(in: 1...UInt64.max), config: scene.config)
        scene.reset()
        isOver = false
        newRecord = false
        report = nil
        recorded = false
        madeTiers = []
        // A tap queued just before the jar overflowed must not drop into the new game.
        queuedRelease = nil
        toast = nil
        hitStop = 0
        score = 0
        drops = 0
        bestChain = 0
        heroMeter = 0
        danger = 0
        shieldSeconds = 0
        heroShowcase = nil
        combo = nil
        discovery = nil
        // The abandoned run was not recorded: its characters are still new to the album.
        discoveries.clear(forget: true)
        scene.aimEnabled = true
        refreshHeld()
    }

    private func refreshHeld() {
        current = game.current
        next = game.next
        // Keep showing the next piece during the short cooldown so aiming never stops.
        scene.setHeld(tier: game.isOver ? nil : game.current, owner: 0, x: aimX)
        scene.setHeldReady(game.canDrop)
        scene.updateAim(x: aimX, bodies: game.world.bodies)
    }

    // MARK: JarSceneDriver

    func jarTick(_ dt: Double) {
        tickPresentation(dt)
        guard !paused, !isOver else { return }
        let wasReady = game.canDrop
        let events = game.advance(hitStop > 0 ? dt * 0.35 : dt)
        hitStop = max(0, hitStop - dt)
        for e in events { handle(e) }
        scene.sync(game.world.bodies)
        if game.canDrop, let x = queuedRelease {
            queuedRelease = nil
            jarRelease(x: x)
        }
        if game.canDrop != wasReady || game.current != current || game.next != next {
            refreshHeld()
        } else {
            scene.updateAim(x: aimX, bodies: game.world.bodies)
        }
        if score != game.score { score = game.score }
        if heroMeter != game.heroMeter { heroMeter = game.heroMeter }
        if drops != game.drops { drops = game.drops }
        if bestChain != game.bestChain { bestChain = game.bestChain }
        let d = (game.dangerProgress * 20).rounded() / 20
        if d != danger { danger = d }
        immunity = game.immunity
        let shield = game.immunity > 0 ? Int(game.immunity.rounded(.up)) : 0
        if shield != shieldSeconds { shieldSeconds = shield }
        scene.dangerLevel = danger
        if danger > 0, app?.settings.gentle == false {
            heartbeatClock -= dt
            if heartbeatClock <= 0 {
                Haptics.shared.heartbeat()
                heartbeatClock = HapticCurve.heartbeatInterval(danger: danger)
            }
        }
        if toast != nil {
            toastClock -= dt
            if toastClock <= 0 { toast = nil }
        }
        if DebugLaunch.autoplay && game.canDrop {
            autoClock -= dt
            if autoClock <= 0 {
                autoClock = 0.55
                jarRelease(x: Double.random(in: 20...340))
            }
        }
    }

    /// HUD extras: the hero layer and combo flash run on (also while paused or over, so they
    /// always clear); discovery cards wait while paused. A new card waits for a hero entrance
    /// to finish, so the two big moments play one after the other instead of on top of each other.
    private func tickPresentation(_ dt: Double) {
        if heroShowcase != nil {
            showcaseClock -= dt
            if showcaseClock <= 0 { heroShowcase = nil }
        }
        if combo != nil {
            comboClock -= dt
            if comboClock <= 0 { combo = nil }
        }
        guard !paused, !isOver else { return }
        let card = discoveries.tick(dt, startNew: heroShowcase == nil)
        if card?.id != discovery?.id { discovery = card }
    }

    /// Announces a first-time character (per the saved profile).
    private func discover(tier: Int) {
        guard let app, let c = Catalog.shared.character(set: set, tier: tier) else { return }
        discoveries.offer(c, captured: false, profile: app.profile)
    }

    func jarAim(x: Double) {
        aimX = x
        scene.updateAim(x: x, bodies: game.world.bodies)
    }

    func jarRelease(x: Double) {
        aimX = x
        guard !isOver else { return }
        guard game.canDrop else { queuedRelease = x; return }
        if game.drop(at: x) != nil {
            SoundEngine.shared.drop()
            Haptics.shared.select()
            // The HUD keys its piece previews on the drop count: publish it with the new pieces,
            // so a preview never shows the new character for a frame before its swap starts.
            if drops != game.drops { drops = game.drops }
            refreshHeld()
            if game.drops % 3 == 0 { save() }
        }
    }

    func callHero() {
        guard game.canCallHero, let crown = Catalog.shared.crown(of: set) else { return }
        let skill = game.heroSkill
        for e in game.callHero() { handle(e) }
        scene.heroCutIn(character: crown, title: "\(crown.name) 登场!", subtitle: skill.soloText,
                        color: UIColor(Theme.setColor(set)))
        heroShowcase = HeroShowcase(character: crown, skillTitle: skill.title, color: Theme.setColor(set),
                                    jarFrame: scene.hostFrameInWindow)
        showcaseClock = HeroShowcase.duration
        SoundEngine.shared.hero()
        Haptics.shared.hero()
        app?.updateProfile { $0.heroesCalled += 1 }
    }

    private func show(_ title: String, _ detail: String, tint: UInt32 = 0xFF8A3D) {
        toast = Toast(title: title, detail: detail, tint: tint)
        toastClock = 2.2
    }

    private func handle(_ e: SoloEvent) {
        switch e {
        case .world(let w):
            scene.play(w)
            Feedback.handle(w, ownerSets: [set])
            switch w {
            case .merged(let m):
                madeTiers.append(m.tier)
                discover(tier: m.tier)
                if m.chain >= 4 { hitStop = 0.3 }
                if m.chain >= 2 {
                    combo = ComboFlash(chain: m.chain, owner: 0)
                    comboClock = ComboFlash.duration
                }
            case .bubblePopped(_, _, let t, _, _, _):
                madeTiers.append(t)
                discover(tier: t)
            case .skill(let s):
                let t = Feedback.skillToast(s, ownerSets: [set], solo: true)
                show(t.title, t.detail)
            case .graduated:
                show("王冠毕业!", "两位主角一起飞走了 +4096")
            default: break
            }
        case .scored(let pts, _, let at):
            if pts >= 16 {
                scene.floatText("+\(pts)", at: scene.scenePoint(Vec2(at.x, at.y - 10)), color: UIColor(Theme.ink), size: 15)
            }
        case .dropped:
            break
        case .heroCalled:
            break
        case .gameOver:
            finish()
        }
    }

    private func finish() {
        isOver = true
        clearSave()
        // The result card lists the new characters; the HUD extras give way to it.
        discoveries.clear(forget: false)
        discovery = nil
        heroShowcase = nil
        combo = nil
        scene.aimEnabled = false
        scene.setHeld(tier: nil, owner: 0, x: aimX)
        // A new record ends on a celebration, matching the 新纪录! headline.
        newRecord = game.score > best && game.score > 0
        if newRecord {
            SoundEngine.shared.win()
            Haptics.shared.success()
        } else {
            SoundEngine.shared.lose()
        }
        guard !recorded, let app else { return }
        recorded = true
        let made = madeTiers.compactMap { Catalog.shared.character(set: set, tier: $0) }
        let xp = min(120, 8 + game.score / 60)
        let newBest = game.score > best
        let score = game.score
        let chain = game.bestChain
        let isDaily = daily
        let today = Daily.dayKey()
        let yesterday = Daily.dayKey(Date(timeIntervalSinceNow: -86_400))
        report = app.record(made: made, captured: [], xp: xp + (isDaily ? 15 : 0)) { p in
            p.soloGames += 1
            p.bestChain = max(p.bestChain, chain)
            if isDaily {
                if p.lastDailyDay != today {
                    p.dailyStreak = p.lastDailyDay == yesterday ? p.dailyStreak + 1 : 1
                    p.lastDailyDay = today
                }
                p.dailyBest[today] = max(p.dailyBest[today] ?? 0, score)
            } else {
                p.lastSet = set
                if score > p.soloBest[set] ?? 0 { p.soloBest[set] = score }
            }
        }
        if newBest { best = game.score }
    }
}
