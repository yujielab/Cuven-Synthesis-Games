import MergeCore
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
