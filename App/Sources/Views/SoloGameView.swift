import MergeCore
import SwiftUI

struct SoloGameView: View {
    let set: String
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var controller: SoloController?
    @State private var showPause = false

    var body: some View {
        ZStack {
            PlayfulBackground()
            if let c = controller {
                GameLayout(scene: c.scene) {
                    topBar(c)
                } bottom: {
                    bottomBar(c)
                } side: {
                    topBar(c)
                    piecesPanel(c)
                    heroButton(c)
                }
                if let t = c.toast {
                    VStack { ToastView(toast: t).padding(.top, 70); Spacer() }
                        .animation(.spring(duration: 0.3), value: t)
                        .allowsHitTesting(false)
                }
                if c.isOver {
                    Color.black.opacity(0.25).ignoresSafeArea()
                    ResultCard(headline: c.score >= c.best && c.score > 0 ? "新纪录!" : "罐子满啦",
                               tint: Theme.setColor(set),
                               lines: [("分数", "\(c.score)"), ("最高纪录", "\(max(c.best, c.score))"),
                                       ("投放次数", "\(c.drops)"), ("最长连锁", "\(c.bestChain) 连")],
                               report: c.report, hero: Catalog.shared.crown(of: set),
                               primary: ("再来一局", { c.restart() }), secondary: ("返回", { dismiss() }))
                }
                if showPause {
                    pauseOverlay(c)
                }
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .statusBarHidden()
        .onAppear {
            if controller == nil { controller = SoloController(set: set, app: app) }
        }
        .onDisappear { controller?.paused = true }
    }

    private func topBar(_ c: SoloController) -> some View {
        HStack(spacing: 10) {
            RoundIconButton(icon: "pause.fill") {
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
                Text("最高").font(.system(size: 11, weight: .bold, design: .rounded)).opacity(0.6)
                Text("\(max(c.best, c.score))").font(.system(size: 18, weight: .heavy, design: .rounded))
            }
            VStack(spacing: 2) {
                Text("下一只").font(.system(size: 10, weight: .bold, design: .rounded)).opacity(0.6)
                PieceView(tier: c.next, set: set, size: 40)
            }
            .padding(6)
            .glassEffect(.regular, in: .rect(cornerRadius: 14))
        }
        .foregroundStyle(Theme.ink)
        .padding(.top, 4)
    }

    private func bottomBar(_ c: SoloController) -> some View {
        HStack(spacing: 10) {
            if c.danger > 0 {
                Label("危险!", systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 14, weight: .heavy, design: .rounded))
                    .foregroundStyle(.red)
            }
            Spacer()
            heroButton(c)
        }
        .padding(.bottom, 4)
    }

    private func piecesPanel(_ c: SoloController) -> some View {
        HStack(spacing: 16) {
            VStack(spacing: 4) {
                Text("当前").font(.system(size: 12, weight: .bold, design: .rounded)).opacity(0.6)
                PieceView(tier: c.current, set: set, size: 64)
            }
            VStack(spacing: 4) {
                Text("下一只").font(.system(size: 12, weight: .bold, design: .rounded)).opacity(0.6)
                PieceView(tier: c.next, set: set, size: 48)
            }
        }
        .foregroundStyle(Theme.ink)
        .padding(14)
        .glassEffect(.regular, in: .rect(cornerRadius: 20))
    }

    private func heroButton(_ c: SoloController) -> some View {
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
