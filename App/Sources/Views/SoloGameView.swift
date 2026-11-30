import MergeCore
import SwiftUI

struct SoloGameView: View {
    let set: String
    var daily = false
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var controller: SoloController?
    @State private var showPause = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack {
            PlayfulBackground()
            if let c = controller {
                GameLayout(scene: c.scene, toast: c.toast) {
                    topBar(c)
                } bottom: {
                    bottomBar(c)
                } side: {
                    // Wide (landscape) layout: one column of equal-width cards beside the jar.
                    VStack(spacing: 14) {
                        topBar(c, showNext: false)
                            .padding(.horizontal, 12).padding(.vertical, 8)
                            .glassEffect(.regular, in: .rect(cornerRadius: 22))
                        piecesPanel(c, large: true)
                        SoloBottomBar(controller: c, set: set, stretch: true)
                    }
                    .frame(maxWidth: 340)
                }
                if !app.profile.seenSoloCoach && c.drops == 0 && !c.isOver {
                    CoachMark(text: "按住屏幕左右拖动瞄准\n松手就投下去，同色会合成!")
                }
                if c.isOver {
                    Color.black.opacity(0.25).ignoresSafeArea()
                    ResultCard(headline: daily ? "今日挑战完成!" : (c.score >= c.best && c.score > 0 ? "新纪录!" : "罐子满啦"),
                               tint: Theme.setColor(set),
                               lines: [("分数", "\(c.score)"), ("最高纪录", "\(max(c.best, c.score))"),
                                       ("投放次数", "\(c.drops)"), ("最长连锁", "\(c.bestChain) 连")],
                               report: c.report, hero: Catalog.shared.crown(of: set),
                               primary: ("再来一局", { c.restart() }), secondary: ("返回", { dismiss() }),
                               extra: daily ? "今日最高 \(app.profile.dailyBest[Daily.dayKey()] ?? 0) · 连续挑战 \(app.profile.dailyStreak) 天" : nil)
                }
                if showPause {
                    pauseOverlay(c)
                }
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .statusBarHidden()
        .onAppear {
            if controller == nil { controller = SoloController(set: set, daily: daily, app: app) }
            SoundEngine.shared.playMusic(set: set)
        }
        .onDisappear {
            controller?.save()
            controller?.paused = true
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active, let c = controller {
                c.save()
                if !c.isOver { c.paused = true; showPause = true }
            }
        }
        .onChange(of: controller?.drops ?? 0) { _, n in
            if n > 0 && !app.profile.seenSoloCoach { app.updateProfile { $0.seenSoloCoach = true } }
        }
    }

    private func topBar(_ c: SoloController, showNext: Bool = true) -> some View {
        HStack(spacing: 10) {
            RoundIconButton(icon: "pause.fill", label: "暂停") {
                c.paused = true
                showPause = true
            }
            VStack(alignment: .leading, spacing: 0) {
                Text("分数").font(.system(size: 11, weight: .bold, design: .rounded)).opacity(0.6)
                Text("\(c.score)").font(.system(size: 28, weight: .black, design: .rounded))
                    .contentTransition(.numericText()).animation(.snappy, value: c.score)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 0) {
                Text(daily ? "今日最高" : "最高").font(.system(size: 11, weight: .bold, design: .rounded)).opacity(0.6)
                Text("\(max(c.best, c.score))").font(.system(size: 18, weight: .heavy, design: .rounded))
            }
            if showNext {
                VStack(spacing: 2) {
                    Text("下一只").font(.system(size: 10, weight: .bold, design: .rounded)).opacity(0.6)
                    PieceView(tier: c.next, set: set, size: 40)
                }
                .padding(6)
                .glassEffect(.regular, in: .rect(cornerRadius: 14))
            }
        }
        .foregroundStyle(Theme.ink)
        .padding(.top, 4)
    }

    private func bottomBar(_ c: SoloController) -> some View {
        SoloBottomBar(controller: c, set: set)
    }

    private func piecesPanel(_ c: SoloController, large: Bool = false) -> some View {
        HStack(alignment: .bottom, spacing: large ? 36 : 22) {
            VStack(spacing: 8) {
                PieceView(tier: c.current, set: set, size: large ? 88 : 64)
                Text("当前").font(.system(size: 13, weight: .bold, design: .rounded)).opacity(0.6)
            }
            VStack(spacing: 8) {
                PieceView(tier: c.next, set: set, size: large ? 64 : 48)
                Text("下一只").font(.system(size: 13, weight: .bold, design: .rounded)).opacity(0.6)
            }
        }
        .padding(.top, 12)
        .foregroundStyle(Theme.ink)
        .padding(14)
        .frame(maxWidth: large ? .infinity : nil)
        .glassEffect(.regular, in: .rect(cornerRadius: 22))
    }

    func heroButton(_ c: SoloController) -> some View {
        let full = c.heroMeter >= SoloGame.heroMax
        let crown = Catalog.shared.crown(of: set)
        return Button {
            c.callHero()
        } label: {
            HStack(spacing: 8) {
                CharacterBadge(info: crown, size: 36, showDisc: false)
                VStack(alignment: .leading, spacing: 3) {
                    Text(full ? "呼叫\(crown?.name ?? "主角")!" : "主角能量")
                        .font(.system(size: 13, weight: .heavy, design: .rounded))
                    MeterBar(value: Double(c.heroMeter) / Double(SoloGame.heroMax), color: Color(hex: 0xF5B700),
                             height: 6, glowing: full)
                        .frame(width: 90)
                }
            }
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, 12).padding(.vertical, 8)
            .glassEffect(full ? .regular.tint(Color(hex: 0xFFD23F).opacity(0.5)).interactive() : .regular, in: .capsule)
            .scaleEffect(full ? 1.04 : 1)
            .animation(full ? .easeInOut(duration: 0.6).repeatForever() : .default, value: full)
        }
        .buttonStyle(PressableStyle())
        .disabled(!full)
    }

    private func pauseOverlay(_ c: SoloController) -> some View {
        ZStack {
            Color.black.opacity(0.3).ignoresSafeArea()
            VStack(spacing: 14) {
                Text("暂停").font(.system(size: 30, weight: .black, design: .rounded))
                Button("继续") { showPause = false; c.paused = false }
                    .buttonStyle(.glassProminent).controlSize(.large)
                Button("重新开始") { showPause = false; c.restart(); c.paused = false }
                    .buttonStyle(.glass).controlSize(.large)
                Button("返回菜单") { dismiss() }
                    .buttonStyle(.glass).controlSize(.large)
            }
            .foregroundStyle(Theme.ink)
            .padding(30)
            .background(RoundedRectangle(cornerRadius: 28).fill(Theme.cream))
        }
    }
}

/// Danger hint + hero button; stacks vertically when placed beside the jar.
private struct SoloBottomBar: View {
    let controller: SoloController
    let set: String
    /// Full-width hero button with the danger hint above it (wide layout's side column).
    var stretch = false
    @Environment(\.verticalControls) private var vertical

    var body: some View {
        let c = controller
        let full = c.heroMeter >= SoloGame.heroMax
        let crown = Catalog.shared.crown(of: set)
        let layout = vertical || stretch ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
        layout {
            if c.danger > 0 {
                Label("危险!", systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 14, weight: .heavy, design: .rounded))
                    .foregroundStyle(.red)
            }
            if !vertical && !stretch { Spacer() }
            Button { c.callHero() } label: {
                let inner = vertical ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 8))
                inner {
                    CharacterBadge(info: crown, size: vertical ? 44 : 36, showDisc: false)
                    VStack(alignment: vertical ? .center : .leading, spacing: 3) {
                        Text(full ? "呼叫\(crown?.name ?? "主角")!" : "主角能量")
                            .font(.system(size: stretch ? 15 : 13, weight: .heavy, design: .rounded))
                            .lineLimit(1).minimumScaleFactor(0.7)
                        MeterBar(value: Double(c.heroMeter) / Double(SoloGame.heroMax), color: Color(hex: 0xF5B700),
                                 height: stretch ? 8 : 6, glowing: full)
                            .frame(width: stretch ? nil : (vertical ? 76 : 90))
                    }
                }
                .foregroundStyle(Theme.ink)
                .padding(.horizontal, 12).padding(.vertical, stretch ? 12 : 8)
                .frame(maxWidth: stretch ? .infinity : nil)
                .glassEffect(full ? .regular.tint(Color(hex: 0xFFD23F).opacity(0.5)).interactive() : .regular,
                             in: .rect(cornerRadius: 20))
                .scaleEffect(full ? 1.04 : 1)
                .animation(full ? .easeInOut(duration: 0.6).repeatForever() : .default, value: full)
            }
            .buttonStyle(PressableStyle())
            .disabled(!full)
            .accessibilityLabel(full ? "呼叫主角" : "主角能量 \(c.heroMeter) / \(SoloGame.heroMax)")
        }
        .padding(.bottom, 4)
    }
}
