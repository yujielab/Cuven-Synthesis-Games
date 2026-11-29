import MergeCore
import Observation
import SwiftUI
import UIKit

/// Drives a solo "经典" game: physics, rendering, feedback and the HUD state.
@Observable
final class SoloController: JarSceneDriver {
    let set: String
    let scene: JarScene
    private(set) var game: SoloGame
    private(set) var score = 0
    private(set) var best: Int
    private(set) var current = 1
    private(set) var next = 1
    private(set) var heroMeter = 0
    private(set) var danger: Double = 0
    private(set) var immunity: Double = 0
    private(set) var isOver = false
    private(set) var toast: Toast?
    private(set) var report: GameReport?
    private(set) var drops = 0
    private(set) var bestChain = 0
    var paused = false

    @ObservationIgnored private var aimX: Double = 180
    @ObservationIgnored private var madeTiers: [Int] = []
    @ObservationIgnored private var heartbeatClock: Double = 0
    @ObservationIgnored private var toastClock: Double = 0
    @ObservationIgnored private weak var app: AppModel?
    @ObservationIgnored private var recorded = false
    @ObservationIgnored private var autoClock: Double = 1

    init(set: String, app: AppModel) {
        self.set = set
        self.app = app
        best = app.profile.soloBest[set] ?? 0
        let g = SoloGame(set: set, seed: UInt64.random(in: 1...UInt64.max))
        game = g
        scene = JarScene(config: g.world.config, ownerSets: [set], versus: false)
        scene.driver = self
        scene.aimEnabled = true
        refreshHeld()
    }

    func restart() {
        game = SoloGame(set: set, seed: UInt64.random(in: 1...UInt64.max))
        scene.reset()
        isOver = false
        report = nil
        recorded = false
        madeTiers = []
        score = 0
        drops = 0
        bestChain = 0
        heroMeter = 0
        danger = 0
        scene.aimEnabled = true
        refreshHeld()
    }

    private func refreshHeld() {
        current = game.current
        next = game.next
        scene.setHeld(tier: game.canDrop ? game.current : nil, owner: 0, x: aimX)
        scene.updateAim(x: aimX, bodies: game.world.bodies)
    }

    // MARK: JarSceneDriver

    func jarTick(_ dt: Double) {
        guard !paused, !isOver else { return }
        let wasReady = game.canDrop
        let events = game.advance(dt)
        for e in events { handle(e) }
        scene.sync(game.world.bodies)
        if game.canDrop != wasReady || game.current != current || game.next != next {
            refreshHeld()
        } else if game.canDrop {
            scene.updateAim(x: aimX, bodies: game.world.bodies)
        }
        if score != game.score { score = game.score }
        if heroMeter != game.heroMeter { heroMeter = game.heroMeter }
        if drops != game.drops { drops = game.drops }
        if bestChain != game.bestChain { bestChain = game.bestChain }
        let d = (game.dangerProgress * 20).rounded() / 20
        if d != danger { danger = d }
        immunity = game.immunity
        scene.dangerLevel = danger
        if danger > 0, app?.settings.gentle == false {
            heartbeatClock -= dt
            if heartbeatClock <= 0 {
                Haptics.shared.heartbeat()
                heartbeatClock = 0.83 - 0.3 * danger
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

    func jarAim(x: Double) {
        aimX = x
        scene.updateAim(x: x, bodies: game.world.bodies)
    }

    func jarRelease(x: Double) {
        aimX = x
        guard game.canDrop else { return }
        if game.drop(at: x) != nil {
            SoundEngine.shared.drop()
            Haptics.shared.select()
            refreshHeld()
        }
    }

    func callHero() {
        guard game.canCallHero, let crown = Catalog.shared.crown(of: set) else { return }
        let skill = game.heroSkill
        for e in game.callHero() { handle(e) }
        scene.heroCutIn(character: crown, title: "\(crown.name) 登场!", subtitle: skill.soloText,
                        color: UIColor(Theme.setColor(set)))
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
            case .merged(let m): madeTiers.append(m.tier)
            case .bubblePopped(_, _, let t, _, _, _): madeTiers.append(t)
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
        scene.aimEnabled = false
        scene.setHeld(tier: nil, owner: 0, x: aimX)
        SoundEngine.shared.lose()
        guard !recorded, let app else { return }
        recorded = true
        let made = Set(madeTiers).compactMap { Catalog.shared.character(set: set, tier: $0) }
        let xp = min(120, 8 + game.score / 60)
        let newBest = game.score > best
        report = app.record(made: made, captured: [], xp: xp) { p in
            p.soloGames += 1
            p.lastSet = set
            p.bestChain = max(p.bestChain, game.bestChain)
            if game.score > p.soloBest[set] ?? 0 { p.soloBest[set] = game.score }
        }
        if newBest { best = game.score }
    }
}
