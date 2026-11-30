import MergeCore
import Observation
import SwiftUI

/// Long-term player progress, saved in UserDefaults.
struct Profile: Codable {
    var nickname: String = ""
    var xp: Int = 0
    /// Times each character (by id) was created by the player.
    var made: [String: Int] = [:]
    /// Opponent characters captured (trophies), by id.
    var trophies: [String: Int] = [:]
    var soloBest: [String: Int] = [:]
    var soloGames: Int = 0
    var versusWins: Int = 0
    var versusLosses: Int = 0
    var onlineWins: Int = 0
    var onlineLosses: Int = 0
    var aiWins: [String: Int] = [:]
    var bestChain: Int = 0
    var heroesCalled: Int = 0
    var seenTutorial: Bool = false
    var seenSoloCoach: Bool = false
    var seenVersusCoach: Bool = false
    var lastSet: String = "A"
    var lastAILevel: Int = 1
    /// Daily challenge best score per day ("yyyy-MM-dd").
    var dailyBest: [String: Int] = [:]
    var dailyStreak: Int = 0
    var lastDailyDay: String = ""

    init() {}

    /// Tolerant decoding: fields added in later versions fall back to defaults.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func v<T: Decodable>(_ k: CodingKeys, _ d: T) -> T { (try? c.decodeIfPresent(T.self, forKey: k)) ?? d }
        nickname = v(.nickname, "")
        xp = v(.xp, 0)
        made = v(.made, [:])
        trophies = v(.trophies, [:])
        soloBest = v(.soloBest, [:])
        soloGames = v(.soloGames, 0)
        versusWins = v(.versusWins, 0)
        versusLosses = v(.versusLosses, 0)
        onlineWins = v(.onlineWins, 0)
        onlineLosses = v(.onlineLosses, 0)
        aiWins = v(.aiWins, [:])
        bestChain = v(.bestChain, 0)
        heroesCalled = v(.heroesCalled, 0)
        seenTutorial = v(.seenTutorial, false)
        seenSoloCoach = v(.seenSoloCoach, false)
        seenVersusCoach = v(.seenVersusCoach, false)
        lastSet = v(.lastSet, "A")
        lastAILevel = v(.lastAILevel, 1)
        dailyBest = v(.dailyBest, [:])
        dailyStreak = v(.dailyStreak, 0)
        lastDailyDay = v(.lastDailyDay, "")
    }

    func madeCount(_ c: CharacterInfo) -> Int { made[String(c.id)] ?? 0 }
    func trophyCount(_ c: CharacterInfo) -> Int { trophies[String(c.id)] ?? 0 }
    /// Tier 1 is never made by merging (merges and bubbles start at tier 2), and it is the piece
    /// every player drops from the first game: it counts as collected from the start.
    func isUnlocked(_ c: CharacterInfo) -> Bool { c.tier == 1 || madeCount(c) > 0 || trophyCount(c) > 0 }
}

struct Settings: Codable {
    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sound = (try? c.decode(Bool.self, forKey: .sound)) ?? true
        haptics = (try? c.decode(Bool.self, forKey: .haptics)) ?? true
        music = (try? c.decode(Bool.self, forKey: .music)) ?? true
        gentle = (try? c.decode(Bool.self, forKey: .gentle)) ?? false
        tierNumbers = (try? c.decode(Bool.self, forKey: .tierNumbers)) ?? false
        // serverURL is not a player setting: it always comes from this build, so a later
        // version can move the server without saved settings pinning players to the old one.
    }

    var sound: Bool = true
    var haptics: Bool = true
    var music: Bool = true
    /// Gentle mode: no heartbeat / danger pressure effects.
    var gentle: Bool = false
    /// Colour-blind friendly: print the tier number on every ring.
    var tierNumbers: Bool = false
    var serverURL: String = "https://merge-party.cuven-team.workers.dev"
}

/// Daily challenge: everyone gets the same drop sequence and set each day.
enum Daily {
    static func dayKey(_ date: Date = .now) -> String {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "Asia/Shanghai")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }

    static func seed(_ day: String = dayKey()) -> UInt64 {
        var h: UInt64 = 1469598103934665603
        for b in day.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        return h
    }

    /// The day's character set rotates A → B → C (by day number, in China time like dayKey).
    static func set(_ day: String = dayKey()) -> String {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "Asia/Shanghai")
        f.dateFormat = "yyyy-MM-dd"
        let days = Int(((f.date(from: day)?.timeIntervalSince1970 ?? 0) / 86_400).rounded(.down))
        return ["A", "B", "C"][((days % 3) + 3) % 3]
    }
}

/// 除草检定 rank ladder.
enum Rank {
    static let titles = ["除草见习", "除草检定 5 级", "除草检定 4 级", "除草检定 3 级", "除草检定 2 级", "除草检定 1 级",
                         "讨伐新人", "讨伐能手", "讨伐达人", "讨伐名人", "讨伐传说"]
    static let thresholds = [0, 60, 160, 320, 560, 900, 1350, 1950, 2700, 3700, 5000]

    static func level(xp: Int) -> Int { (thresholds.lastIndex { xp >= $0 }) ?? 0 }
    static func title(xp: Int) -> String { titles[level(xp: xp)] }

    /// Progress 0...1 towards the next rank.
    static func progress(xp: Int) -> Double {
        let l = level(xp: xp)
        guard l + 1 < thresholds.count else { return 1 }
        return Double(xp - thresholds[l]) / Double(thresholds[l + 1] - thresholds[l])
    }

    static func toNext(xp: Int) -> Int? {
        let l = level(xp: xp)
        return l + 1 < thresholds.count ? thresholds[l + 1] - xp : nil
    }
}

enum Route: Hashable {
    case setPicker(GameMode)
    case solo(set: String, daily: Bool = false)
    case versusAI(set: String, level: AILevel)
    case onlineLobby
    case online(code: String, set: String)
    case album
    case settings
    case tutorial
}

enum GameMode: String, Hashable {
    case solo, versusAI, online
}

/// Result summary shown after a game and used to update the profile.
struct GameReport {
    var xpGained: Int = 0
    var rankUp: Bool = false
    var newCharacters: [CharacterInfo] = []
}

@Observable
final class AppModel {
    var path: [Route] = []
    var showTutorial = false
    /// The online room client while the player is in a lobby or online match.
    var room: RoomClient?
    private(set) var profile: Profile
    private(set) var settings: Settings

    private static let profileKey = "profile.v1"
    private static let settingsKey = "settings.v1"

    init() {
        let d = UserDefaults.standard
        profile = d.data(forKey: Self.profileKey).flatMap { try? JSONDecoder().decode(Profile.self, from: $0) } ?? Profile()
        settings = d.data(forKey: Self.settingsKey).flatMap { try? JSONDecoder().decode(Settings.self, from: $0) } ?? Settings()
        if profile.nickname.isEmpty {
            let names = ["小可爱", "除草新人", "讨伐预备", "睡衣队员", "点心学徒", "罐子大师"]
            profile.nickname = names[Int.random(in: 0..<names.count)] + String(Int.random(in: 10...99))
            // Keep it: friends should see the same name next launch.
            saveProfile()
        }
        SoundEngine.shared.enabled = settings.sound
        SoundEngine.shared.musicEnabled = settings.music
        Haptics.shared.enabled = settings.haptics
        showTutorial = !profile.seenTutorial
    }

    var nickname: String { profile.nickname }

    func updateSettings(_ change: (inout Settings) -> Void) {
        change(&settings)
        SoundEngine.shared.enabled = settings.sound
        SoundEngine.shared.musicEnabled = settings.music
        Haptics.shared.enabled = settings.haptics
        if let data = try? JSONEncoder().encode(settings) { UserDefaults.standard.set(data, forKey: Self.settingsKey) }
    }

    func updateProfile(_ change: (inout Profile) -> Void) {
        change(&profile)
        saveProfile()
    }

    private func saveProfile() {
        if let data = try? JSONEncoder().encode(profile) { UserDefaults.standard.set(data, forKey: Self.profileKey) }
    }

    /// Records characters made/captured and XP. Returns what changed.
    func record(made: [CharacterInfo], captured: [CharacterInfo], xp: Int, mutate: (inout Profile) -> Void = { _ in }) -> GameReport {
        var report = GameReport()
        let before = Rank.level(xp: profile.xp)
        var fresh: [CharacterInfo] = []
        for c in made {
            if !profile.isUnlocked(c) && !fresh.contains(c) { fresh.append(c) }
            profile.made[String(c.id), default: 0] += 1
        }
        for c in captured {
            if !profile.isUnlocked(c) && !fresh.contains(c) { fresh.append(c) }
            profile.trophies[String(c.id), default: 0] += 1
        }
        profile.xp += xp
        mutate(&profile)
        saveProfile()
        report.xpGained = xp
        report.rankUp = Rank.level(xp: profile.xp) > before
        report.newCharacters = fresh
        return report
    }

    func open(_ route: Route) { path.append(route) }
    func popToRoot() { path.removeAll() }
}
