import MergeCore
import SpriteKit
import SwiftUI
import UIKit

/// Turns simulation events into sound + haptics, and builds the short
/// explanations shown when a skill fires.
enum Feedback {
    static func handle(_ e: WorldEvent, ownerSets: [String]) {
        switch e {
        case .merged(let m):
            SoundEngine.shared.merge(chain: m.chain, set: ownerSets[min(m.owner, ownerSets.count - 1)])
            // One haptic per merge: both share a throttle, so the capture tap would be dropped.
            if m.captured {
                SoundEngine.shared.capture()
                Haptics.shared.capture()
            } else {
                Haptics.shared.merge(chain: m.chain)
            }
        case .graduated:
            SoundEngine.shared.crown()
            Haptics.shared.success()
        case .bubblePopped(_, _, _, let prev, let owner, _):
            SoundEngine.shared.bubble()
            if prev != owner { Haptics.shared.capture() } else { Haptics.shared.merge(chain: 1) }
        case .skill:
            SoundEngine.shared.skill()
            Haptics.shared.skill()
        case .impact(_, let strength):
            SoundEngine.shared.land(strength: strength)
            Haptics.shared.land(strength)
        }
    }

    /// e.g. "飞鼠 · 抢镜" + "抢走身边一只 6 级以下的对手角色"
    static func skillToast(_ s: SkillEvent, ownerSets: [String], solo: Bool) -> (title: String, detail: String) {
        let set = ownerSets[min(s.owner, ownerSets.count - 1)]
        let tier = Catalog.shared.characters.first { $0.set == set && $0.skillValue == s.skill }?.tier ?? Tier.count
        let name = Catalog.shared.character(set: set, tier: tier)?.name ?? ""
        var detail = solo ? s.skill.soloText : s.skill.versusText
        if !s.affectedIds.isEmpty, s.skill == .spotlight || s.skill == .courage {
            detail = "抢到 \(s.affectedIds.count) 只!"
        } else if !s.removed.isEmpty {
            detail = "带走 \(s.removed.count) 只" + (s.banked > 0 ? "，+\(s.banked) 分" : "")
        } else if s.skill == .guardian && !solo {
            detail = "守住了 \(s.affectedIds.count) 只"
        }
        return ("\(name) · \(s.skill.title)", detail)
    }
}

/// Short message banner shown over the jar.
struct Toast: Equatable, Identifiable {
    let id = UUID()
    var title: String
    var detail: String
    var tint: UInt32
}

// MARK: - Presentation state shared by the solo and versus controllers

/// A hero entrance shown as a SwiftUI layer over the jar (the crown as a 3D figure), on top of
/// the SpriteKit cut-in, which keeps its shade, rays, ribbon and skill line.
struct HeroShowcase: Identifiable, Equatable {
    let id = UUID()
    var character: CharacterInfo
    /// The skill's name (勇气, 抢镜…).
    var skillTitle: String
    /// Title colour: the caller's set colour.
    var color: Color
    /// Versus: who called it ("我方主角" / "对手主角") and in which seat colour.
    var caller: String? = nil
    var callerColor: Color? = nil
    /// The jar's frame in window coordinates when the hero was called (nil: estimated from the layout).
    var jarFrame: CGRect? = nil

    /// Seconds the layer stays up before its 0.3 s fade. The SpriteKit cut-in (JarScene.heroCutIn)
    /// holds its shade for the same time, so the 3D figure is gone with the shade (about 1.6 s)
    /// and never floats over the live jar.
    static let duration: Double = 1.3
}

/// A character entering the album for the first time, announced while the game goes on.
struct Discovery: Identifiable, Equatable {
    let id = UUID()
    var character: CharacterInfo
    /// Captured from the opponent (versus) rather than made.
    var captured: Bool
    /// Shown again after an interruption (it is not put back a second time).
    var replay = false

    /// On screen: about 0.45 s to drop in, the figure's hop, a beat to read, then 0.22 s to leave.
    static let duration: Double = 2.4
    /// Pause between two queued cards (longer than the 0.22 s exit), so only one card (and one
    /// 3D figure) is up at a time and the next one never lands on the one leaving.
    static let gap: Double = 0.4
    /// A card interrupted before it was on screen this long is shown again later.
    static let readTime: Double = 1.2
}

/// A merge chain flashed in the HUD ("3 连锁").
struct ComboFlash: Equatable {
    var chain: Int
    /// The seat whose merge it was (solo: 0).
    var owner: Int

    static let duration: Double = 1.4

    var color: Color { Self.color(chain) }

    /// Cool to hot as the chain grows: the same colours as the jar's chain labels.
    static func color(_ chain: Int) -> Color {
        let hexes: [UInt32] = [0x4FB6F0, 0x37BF7E, 0xFF9F2E, 0xFF5C7A, 0xA061F0, 0xF2A900]
        return Color(hex: hexes[max(0, min(chain - 2, hexes.count - 1))])
    }
}

/// Characters made or captured for the first time (per the saved profile), announced one at a
/// time. The profile itself is only updated when the game is recorded, so this remembers what
/// it already announced in the current game.
struct DiscoveryFeed {
    private var pending: [Discovery] = []
    private var current: Discovery?
    private var clock: Double = 0
    private var announced: Set<Int> = []

    /// Queues `character` if the profile does not have it yet and it was not announced already.
    mutating func offer(_ character: CharacterInfo, captured: Bool, profile: Profile) {
        guard !profile.isUnlocked(character), !announced.contains(character.id) else { return }
        announced.insert(character.id)
        pending.append(Discovery(character: character, captured: captured))
        // Start loading its figure now, so the card's figure is ready (and hops) soon after it lands.
        Character3DView.preload([character])
    }

    /// Characters that must not be announced again (made before a saved game was resumed).
    mutating func markKnown(_ characters: [CharacterInfo]) {
        for c in characters { announced.insert(c.id) }
    }

    /// Advances the card clock; returns the card to show now (nil: none). With `startNew` false a
    /// card already up runs on, but the next one waits (versus: while the local player aims).
    mutating func tick(_ dt: Double, startNew: Bool = true) -> Discovery? {
        clock = max(clock - dt, -1)
        if current != nil {
            if clock <= 0 {
                current = nil
                clock = Discovery.gap
            }
        } else if clock <= 0, startNew, !pending.isEmpty {
            current = pending.removeFirst()
            clock = Discovery.duration
        }
        return current
    }

    /// Takes the card on screen away now (versus: the local player's turn began, and the card
    /// would cover the turn banner and the countdown). A card cut short before it could be read
    /// goes back to the front of the queue, as a new card, for a later quiet moment (once).
    mutating func interrupt() {
        guard let card = current else { return }
        if !card.replay && Discovery.duration - clock < Discovery.readTime {
            pending.insert(Discovery(character: card.character, captured: card.captured, replay: true), at: 0)
        }
        current = nil
        clock = Discovery.gap
    }

    /// Drops the queue and the card on screen; `forget` also forgets what was announced (new game).
    mutating func clear(forget: Bool) {
        pending = []
        current = nil
        clock = 0
        if forget { announced = [] }
    }
}

extension JarScene {
    /// The jar's frame in window coordinates (the SpriteKit view that presents the scene),
    /// or nil while it is not on screen.
    var hostFrameInWindow: CGRect? {
        guard let host = view, host.window != nil, host.bounds.width > 1, host.bounds.height > 1 else { return nil }
        return host.convert(host.bounds, to: nil)
    }
}
