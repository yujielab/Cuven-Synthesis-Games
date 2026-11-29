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
    var lastSet: String = "A"
    var lastAILevel: Int = 1

    func madeCount(_ c: CharacterInfo) -> Int { made[String(c.id)] ?? 0 }
    func trophyCount(_ c: CharacterInfo) -> Int { trophies[String(c.id)] ?? 0 }
    func isUnlocked(_ c: CharacterInfo) -> Bool { madeCount(c) > 0 || trophyCount(c) > 0 }
}

struct Settings: Codable {
    var sound: Bool = true
    var haptics: Bool = true
    /// Gentle mode: no heartbeat / danger pressure effects.
    var gentle: Bool = false
    var serverURL: String = "https://merge-party.cuven-team.workers.dev"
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
    case solo(set: String)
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
        }
        SoundEngine.shared.enabled = settings.sound
        Haptics.shared.enabled = settings.haptics
        showTutorial = !profile.seenTutorial
    }

    var nickname: String { profile.nickname }

    func updateSettings(_ change: (inout Settings) -> Void) {
        change(&settings)
        SoundEngine.shared.enabled = settings.sound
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
