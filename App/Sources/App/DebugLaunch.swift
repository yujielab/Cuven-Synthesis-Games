import MergeCore
import Foundation
import SwiftUI

/// Launch arguments used by CI to capture screenshots, e.g.
/// `xcrun simctl launch <udid> com.cuven.mergeparty -uiScreen versus -uiAutoplay YES -uiTurns 4`.
/// Arguments of the form `-key value` land in UserDefaults' argument domain.
enum DebugLaunch {
    private static let d = UserDefaults.standard

    static var screen: String? { d.string(forKey: "uiScreen") }
    static var autoplay: Bool { d.bool(forKey: "uiAutoplay") }
    static var turns: Int? { let v = d.integer(forKey: "uiTurns"); return v > 0 ? v : nil }
    static var set: String { d.string(forKey: "uiSet") ?? "A" }
    /// Character id for the "album3d" screen: the album opens that character's 3D detail.
    static var character: Int? { let v = d.integer(forKey: "uiCharacter"); return v > 0 ? v : nil }
    /// Lay the whole app out at this logical size (e.g. "951x669") and scale it to fit,
    /// to check layouts for screens the simulator cannot show (iPhone Duo inner display).
    static var canvas: CGSize? {
        guard let v = d.string(forKey: "uiCanvas") else { return nil }
        let parts = v.lowercased().split(separator: "x").compactMap { Double($0) }
        guard parts.count == 2, parts[0] > 0, parts[1] > 0 else { return nil }
        return CGSize(width: parts[0], height: parts[1])
    }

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
        case "album", "album3d": app.path = [.album]
        case "lobby": app.path = [.onlineLobby]
        case "settings": app.path = [.settings]
        default: break
        }
    }
}

/// Renders content at `DebugLaunch.canvas` size, scaled to fit the real window.
struct DebugCanvas: ViewModifier {
    func body(content: Content) -> some View {
        if let size = DebugLaunch.canvas {
            GeometryReader { geo in
                let s = min(geo.size.width / size.width, geo.size.height / size.height)
                content
                    .frame(width: size.width, height: size.height)
                    .clipped()
                    .border(Color.black.opacity(0.4), width: 2)
                    .scaleEffect(s)
                    .frame(width: geo.size.width, height: geo.size.height)
            }
            .background(Color.gray.opacity(0.3))
            .ignoresSafeArea()
        } else {
            content
        }
    }
}
