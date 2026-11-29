import MergeCore
import SwiftUI

/// Four short pages: the whole game in one sentence each.
struct TutorialView: View {
    var onDone: () -> Void
    @State private var page = 0

    var body: some View {
        ZStack {
            PlayfulBackground()
            VStack(spacing: 10) {
                TabView(selection: $page) {
                    TutorialPage(title: "同色就能合成",
                                 text: "拖动瞄准，松手投放。脚下圆环颜色一样的两只碰到一起，就合成下一级。连续合成会越来越响！",
                                 demo: AnyView(MergeDemo())).tag(0)
                    TutorialPage(title: "对战：轮流投放",
                                 text: "两人往同一个罐子里轮流投。你的当前和下一只都看得见，点一下就能交换，二选一投下去。",
                                 demo: AnyView(TurnDemo())).tag(1)
                    TutorialPage(title: "你回合的合成都归你",
                                 text: "合掉对手的角色，就是把他的分抢过来。被挤出顶线的角色，分数归对方。",
                                 demo: AnyView(CaptureDemo())).tag(2)
                    TutorialPage(title: "技能和主角登场",
                                 text: "有些角色合成出来会放技能。被抢得越多，主角能量涨得越快——满了就呼叫主角大逆转！",
                                 demo: AnyView(HeroDemo())).tag(3)
                }
                .tabViewStyle(.page(indexDisplayMode: .always))
                Button {
                    SoundEngine.shared.tap()
                    if page < 3 { withAnimation { page += 1 } } else { onDone() }
                } label: {
                    Text(page < 3 ? "下一步" : "开始玩!").font(.system(size: 19, weight: .heavy, design: .rounded))
                        .frame(maxWidth: 320).padding(.vertical, 14)
                }
                .buttonStyle(.glassProminent)
                .tint(Theme.accent)
                .padding(.bottom, 24)
            }
        }
    }
}

private struct TutorialPage: View {
    let title: String
    let text: String
    let demo: AnyView

    var body: some View {
        VStack(spacing: 18) {
            Spacer()
            demo.frame(height: 220)
            Text(title).font(.system(size: 28, weight: .black, design: .rounded)).foregroundStyle(Theme.ink)
            Text(text).font(.system(size: 16, weight: .medium, design: .rounded)).foregroundStyle(Theme.ink.opacity(0.8))
                .multilineTextAlignment(.center).padding(.horizontal, 30)
            Spacer()
        }
    }
}

/// Two grey rings meet and become a green one.
private struct MergeDemo: View {
    @State private var t = false
    var body: some View {
        TimelineView(.animation) { tl in
            let phase = tl.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 2.4) / 2.4
            ZStack {
                if phase < 0.5 {
                    let x = 70 * (1 - phase * 2)
                    ring(1, 60).offset(x: -x)
                    ring(1, 60).offset(x: x)
                } else {
                    let s = phase < 0.6 ? 0.7 + (phase - 0.5) * 5 : 1.0
                    ring(2, 76).scaleEffect(s)
                    Text("合成!").font(.system(size: 20, weight: .black, design: .rounded))
                        .foregroundStyle(Theme.tierSwiftUI(2)).offset(y: -70)
                }
            }
        }
    }
    private func ring(_ tier: Int, _ size: CGFloat) -> some View {
        Circle().fill(.white.opacity(0.7)).overlay(Circle().strokeBorder(Theme.tierSwiftUI(tier), lineWidth: 6))
            .frame(width: size, height: size)
    }
}

/// Blue and red take turns.
private struct TurnDemo: View {
    var body: some View {
        TimelineView(.animation) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            let blueTurn = Int(t / 1.2) % 2 == 0
            HStack(spacing: 40) {
                VStack {
                    Circle().fill(Theme.seatSwiftUI(0).opacity(0.35)).overlay(Circle().strokeBorder(Theme.tierSwiftUI(3), lineWidth: 6))
                        .frame(width: 70, height: 70).scaleEffect(blueTurn ? 1.15 : 0.9)
                    Text("你").font(.headline)
                }
                Image(systemName: "arrow.left.arrow.right").font(.title)
                VStack {
                    Circle().fill(Theme.seatSwiftUI(1).opacity(0.35)).overlay(Circle().strokeBorder(Theme.tierSwiftUI(3), lineWidth: 6))
                        .frame(width: 70, height: 70).scaleEffect(blueTurn ? 0.9 : 1.15)
                    Text("对手").font(.headline)
                }
            }
            .foregroundStyle(Theme.ink)
            .animation(.spring(duration: 0.3), value: blueTurn)
        }
    }
}

/// A red ring turns blue when merged on your turn.
private struct CaptureDemo: View {
    var body: some View {
        TimelineView(.animation) { tl in
            let phase = tl.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 2.4) / 2.4
            ZStack {
                if phase < 0.5 {
                    disc(seat: 1, tier: 4, size: 70).offset(y: 40)
                    disc(seat: 0, tier: 4, size: 70).offset(y: -100 + 140 * phase * 2 * 0.72)
                } else {
                    disc(seat: 0, tier: 5, size: 86).offset(y: 30).scaleEffect(phase < 0.6 ? 0.8 + (phase - 0.5) * 2 : 1)
                    Text("抢到了!").font(.system(size: 22, weight: .black, design: .rounded))
                        .foregroundStyle(Theme.seatSwiftUI(0)).offset(y: -50)
                }
            }
        }
    }
    private func disc(seat: Int, tier: Int, size: CGFloat) -> some View {
        Circle().fill(Theme.seatSwiftUI(seat).opacity(0.35)).overlay(Circle().strokeBorder(Theme.tierSwiftUI(tier), lineWidth: 6))
            .frame(width: size, height: size)
    }
}

/// The three main characters.
private struct HeroDemo: View {
    @State private var bob = false
    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 6) {
                ForEach(["A", "B", "C"], id: \.self) { s in
                    CharacterBadge(info: Catalog.shared.crown(of: s), size: 80, showDisc: false)
                        .offset(y: bob ? -5 : 5)
                        .animation(.easeInOut(duration: 0.8).repeatForever(), value: bob)
                }
            }
            MeterBar(value: bob ? 1 : 0.3, color: Color(hex: 0xF5B700), height: 10, glowing: bob)
                .frame(width: 200)
                .animation(.easeInOut(duration: 1.6).repeatForever(), value: bob)
        }
        .onAppear { bob = true }
    }
}
