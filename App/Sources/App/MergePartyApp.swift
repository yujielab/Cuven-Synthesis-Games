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

struct RootView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var app = app
        NavigationStack(path: $app.path) {
            HomeView()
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

    @ViewBuilder
    private func destination(_ route: Route) -> some View {
        switch route {
        case .setPicker(let mode):
            SetPickerView(mode: mode)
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
        case .settings:
            SettingsView()
        case .tutorial:
            TutorialView { app.path.removeLast() }
        }
    }
}
