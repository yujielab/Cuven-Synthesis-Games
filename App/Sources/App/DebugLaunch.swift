import MergeCore
import Foundation

/// Launch arguments used by CI to capture screenshots, e.g.
/// `xcrun simctl launch <udid> com.cuven.mergeparty -uiScreen versus -uiAutoplay YES -uiTurns 4`.
/// Arguments of the form `-key value` land in UserDefaults' argument domain.
enum DebugLaunch {
    private static let d = UserDefaults.standard

    static var screen: String? { d.string(forKey: "uiScreen") }
    static var autoplay: Bool { d.bool(forKey: "uiAutoplay") }
    static var turns: Int? { let v = d.integer(forKey: "uiTurns"); return v > 0 ? v : nil }
    static var set: String { d.string(forKey: "uiSet") ?? "A" }

    static func apply(_ app: AppModel) {
        guard let s = screen else { return }
        app.showTutorial = s == "tutorial"
        if d.bool(forKey: "uiUnlockAll") {
            app.updateProfile { p in
                for c in Catalog.shared.characters { p.made[String(c.id)] = max(p.made[String(c.id)] ?? 0, 1) }
                p.xp = max(p.xp, 700)
            }
        }
        switch s {
        case "picker": app.path = [.setPicker(.versusAI)]
        case "solo": app.path = [.solo(set: set)]
        case "versus", "result": app.path = [.versusAI(set: set, level: .normal)]
        case "album": app.path = [.album]
        case "lobby": app.path = [.onlineLobby]
        case "settings": app.path = [.settings]
        default: break
        }
    }
}
