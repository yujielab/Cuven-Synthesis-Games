import MergeCore
import SwiftUI

@main
struct MergePartyApp: App {
    @State private var app = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(app)
                .modifier(DebugCanvas())
                .onAppear {
                    SoundEngine.shared.start()
                    Haptics.shared.prepare()
                    // Before any debug unlocks, so CI screenshots of the album show its "新" tags.
                    AlbumSeen.baselineIfNeeded(app.profile)
                    DebugLaunch.apply(app)
                }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active {
                        SoundEngine.shared.start()
                        app.room?.resume()
                    }
                }
        }
    }
}

/// Ids of the home buttons that the menu screens zoom out of (and back into).
enum ZoomID {
    static func mode(_ mode: GameMode) -> String { "mode-\(mode.rawValue)" }
    static let album = "album"
    static let settings = "settings"
}

struct RootView: View {
    @Environment(AppModel.self) private var app
    /// Shared by the home buttons (sources) and the screens they open (zoom destinations).
    @Namespace private var zoom

    var body: some View {
        @Bindable var app = app
        NavigationStack(path: $app.path) {
            HomeView(zoom: zoom)
                .navigationDestination(for: Route.self) { route in
                    destination(route)
                }
        }
        .tint(Theme.accent)
        .sheet(isPresented: $app.showTutorial) {
            TutorialView {
                app.showTutorial = false
                app.updateProfile { $0.seenTutorial = true }
            }
            .presentationDetents([.large])
        }
    }

    /// Menu screens opened from home zoom out of their button. Game screens keep the standard
    /// push: a zoom transition adds a swipe-down-to-close gesture that would fight aiming drags.
    @ViewBuilder
    private func destination(_ route: Route) -> some View {
        switch route {
        case .setPicker(let mode):
            SetPickerView(mode: mode)
                .modifier(ZoomFromHome(id: ZoomID.mode(mode), zoom: zoom))
        case .solo(let set, let daily):
            SoloGameView(set: set, daily: daily)
        case .versusAI(let set, let level):
            VersusGameView(mySet: set, level: level)
        case .onlineLobby:
            OnlineLobbyView()
        case .online:
            OnlineGameView()
        case .album:
            AlbumView()
                .modifier(ZoomFromHome(id: ZoomID.album, zoom: zoom))
        case .settings:
            SettingsView()
                .modifier(ZoomFromHome(id: ZoomID.settings, zoom: zoom))
        case .tutorial:
            TutorialView { app.path.removeLast() }
        }
    }
}

/// The zoom out of a home button, except with Reduce Motion (a big, fast scale: the standard
/// push is calmer) and for CI screenshot launches (the screen is opened before home has drawn
/// its buttons, so there is nothing to zoom out of).
private struct ZoomFromHome: ViewModifier {
    let id: String
    let zoom: Namespace.ID
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @ViewBuilder
    func body(content: Content) -> some View {
        if reduceMotion || DebugLaunch.screen != nil {
            content
        } else {
            content.navigationTransition(.zoom(sourceID: id, in: zoom))
        }
    }
}
