// Character skills: some characters do something special the moment they are
// created by a merge. Skills are data-driven (set + tier -> skill) so new sets
// can add new combinations without touching the rules.

public enum Skill: String, Codable, Sendable, CaseIterable {
    /// 守护 — your characters around it can't be merged away by the opponent next turn.
    case guardian
    /// 抢镜 — steals the nearest opponent character of tier 6 or lower.
    case spotlight
    /// 勇气 — every opponent character of tier 3 or lower becomes yours.
    case courage
    /// 铠甲 — becomes three times heavier and presses the pile down.
    case armor
    /// 讨伐 — knocks out the biggest nearby opponent character (tier 8 or lower); you score it.
    case subjugate
    /// 大跳 — the whole jar jumps; everything bounces and reshuffles.
    case bigJump
    /// 配对 — the closest same-tier pair in the jar rushes together.
    case matchmaker
    /// 开饭 — eats every nearby tier 1-2 character; you score double.
    case feast
    /// 拍立得 — you immediately get one bonus drop.
    case snapshot

    public var title: String {
        switch self {
        case .guardian: "守护"
        case .spotlight: "抢镜"
        case .courage: "勇气"
        case .armor: "铠甲"
        case .subjugate: "讨伐"
        case .bigJump: "大跳"
        case .matchmaker: "配对"
        case .feast: "开饭"
        case .snapshot: "拍立得"
        }
    }

    /// One-line explanation shown when the skill fires (versus rules).
    public var versusText: String {
        switch self {
        case .guardian: "身边你的角色，下回合不会被对手合走"
        case .spotlight: "抢走身边一只 6 级以下的对手角色"
        case .courage: "所有 3 级以下的对手角色都归你"
        case .armor: "变重 3 倍，把整堆往下压"
        case .subjugate: "打倒身边最大的对手角色（8 级以下），分数归你"
        case .bigJump: "整个罐子跳起来，全部重新洗牌"
        case .matchmaker: "罐子里最近的一对同级角色冲向彼此"
        case .feast: "吃掉身边的 1–2 级角色，双倍得分"
        case .snapshot: "马上再投一次"
        }
    }

    /// One-line explanation for solo play, where there is no opponent.
    public var soloText: String {
        switch self {
        case .guardian: "6 秒内顶线不会判负"
        case .spotlight: "叼走身边一只 4 级以下的角色，双倍得分"
        case .courage: "清空所有 3 级以下的角色，双倍得分"
        case .armor: "变重 3 倍，把整堆往下压"
        case .subjugate: "打倒身边最大的角色（5 级以下），得分"
        case .bigJump: "整个罐子跳起来，全部重新洗牌"
        case .matchmaker: "罐子里最近的一对同级角色冲向彼此"
        case .feast: "吃掉身边的 1–2 级角色，双倍得分"
        case .snapshot: "危险计时清零，8 秒内顶线不会判负"
        }
    }
}

public struct SkillEntry: Codable, Sendable, Equatable {
    public var set: String
    public var tier: Int
    public var skill: Skill

    public init(set: String, tier: Int, skill: Skill) {
        self.set = set
        self.tier = tier
        self.skill = skill
    }
}

/// Lookup table (set, tier) -> skill.
public struct SkillBook: Codable, Sendable, Equatable {
    public var entries: [SkillEntry]

    public init(entries: [SkillEntry]) { self.entries = entries }

    public func skill(set: String, tier: Int) -> Skill? {
        entries.first { $0.set == set && $0.tier == tier }?.skill
    }

    public static let none = SkillBook(entries: [])

    /// The main character's skill for a set (its tier-12 skill), used by the hero meter.
    public func heroSkill(set: String) -> Skill {
        skill(set: set, tier: Tier.count) ?? .bigJump
    }

    /// Default skills for the three built-in sets.
    /// A 毛茸茸睡衣派对: 狮萨 守护 (6), 飞鼠 抢镜 (7), 吉伊卡哇 勇气 (12)
    /// B 万圣讨伐夜:     劳克 铠甲 (6), 海獭师傅 讨伐 (7), 乌萨奇 大跳 (12)
    /// C 打工点心铺:     机器君 配对 (6), 栗子馒头 开饭 (7), 小八 拍立得 (12)
    /// Tier-12 skills double as the main character's "hero" entrance in versus play.
    public static let standard = SkillBook(entries: [
        SkillEntry(set: "A", tier: 6, skill: .guardian),
        SkillEntry(set: "A", tier: 7, skill: .spotlight),
        SkillEntry(set: "A", tier: 12, skill: .courage),
        SkillEntry(set: "B", tier: 6, skill: .armor),
        SkillEntry(set: "B", tier: 7, skill: .subjugate),
        SkillEntry(set: "B", tier: 12, skill: .bigJump),
        SkillEntry(set: "C", tier: 6, skill: .matchmaker),
        SkillEntry(set: "C", tier: 7, skill: .feast),
        SkillEntry(set: "C", tier: 12, skill: .snapshot),
    ])
}
