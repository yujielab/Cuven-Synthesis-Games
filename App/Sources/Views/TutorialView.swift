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
                    TutorialPage(title: "一样的就能合成",
                                 text: "拖动瞄准，松手投放。两只一样的角色碰到一起，就合成下一级。彩虹泡泡碰到谁，谁就升一级（对战里还会归你）。连续合成会越来越响！",
                                 demo: AnyView(MergeDemo())).tag(0)
                    TutorialPage(title: "对战：轮流投放",
                                 text: "两人往同一个罐子里轮流投。你的当前和下一只都看得见，点一下就能交换，二选一投下去。",
                                 demo: AnyView(TurnDemo())).tag(1)
                    TutorialPage(title: "你回合的合成都归你",
                                 text: "合掉对手的角色，就是把他的分抢过来；被挤出顶线的角色，分数归对方。每人 30 回合，最后罐子里你的角色加上抢到的分，谁多谁赢！",
                                 demo: AnyView(CaptureDemo())).tag(2)
                    TutorialPage(title: "技能和主角登场",
                                 text: "有些角色合成出来会放技能。被抢得越多，主角能量涨得越快——满了就呼叫主角大逆转！",
                                 demo: AnyView(HeroDemo())).tag(3)
                }
                .tabViewStyle(.page(indexDisplayMode: .always))
                // The default white dots vanish on the cream background: put them on a dark pill.
                .indexViewStyle(.page(backgroundDisplayMode: .always))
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
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    var body: some View {
        // iPhone landscape: the sheet is only ~360 pt tall, so shrink the demo to keep the text visible.
        let short = verticalSizeClass == .compact
        VStack(spacing: short ? 10 : 18) {
            Spacer()
            demo.scaleEffect(short ? 0.6 : 1).frame(height: short ? 132 : 220)
            Text(title).font(.system(size: 28, weight: .black, design: .rounded)).foregroundStyle(Theme.ink)
            Text(text).font(.system(size: 16, weight: .medium, design: .rounded)).foregroundStyle(Theme.ink.opacity(0.8))
                .multilineTextAlignment(.center).padding(.horizontal, 30)
            Spacer()
        }
    }
}

/// Two tier-1 characters meet and become a tier-2 one.
private struct MergeDemo: View {
    var body: some View {
        TimelineView(.animation) { tl in
            let phase = tl.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 2.4) / 2.4
            ZStack {
                if phase < 0.5 {
                    let x = 35 + 40 * (1 - phase * 2)
                    CharacterBadge(info: Catalog.shared.character(set: "A", tier: 1), size: 70).offset(x: -x)
                    CharacterBadge(info: Catalog.shared.character(set: "A", tier: 1), size: 70).offset(x: x)
                } else {
                    // Pops to 1.2, then eases back to 1 (no one-frame snap).
                    let s = phase < 0.6 ? 0.7 + (phase - 0.5) * 5 : max(1.0, 1.2 - (phase - 0.6) * 4)
                    CharacterBadge(info: Catalog.shared.character(set: "A", tier: 2), size: 92).scaleEffect(s)
                    Text("1 级 + 1 级 = 2 级!").font(.system(size: 20, weight: .black, design: .rounded))
                        .foregroundStyle(Theme.tierSwiftUI(2)).offset(y: -80)
                }
            }
        }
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
                    Circle().fill(Theme.seatSwiftUI(0).opacity(0.55))
                        .frame(width: 70, height: 70).scaleEffect(blueTurn ? 1.15 : 0.9)
                    Text("你").font(.system(size: 17, weight: .heavy, design: .rounded))
                }
                Image(systemName: "arrow.left.arrow.right").font(.title)
                VStack {
                    Circle().fill(Theme.seatSwiftUI(1).opacity(0.55))
                        .frame(width: 70, height: 70).scaleEffect(blueTurn ? 0.9 : 1.15)
                    Text("对手").font(.system(size: 17, weight: .heavy, design: .rounded))
                }
            }
            .foregroundStyle(Theme.ink)
            .animation(.spring(duration: 0.3), value: blueTurn)
        }
    }
}

/// Your piece lands on the opponent's same-tier piece: the result is yours.
private struct CaptureDemo: View {
    var body: some View {
        TimelineView(.animation) { tl in
            let phase = tl.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 2.6) / 2.6
            ZStack {
                if phase < 0.5 {
                    CharacterBadge(info: Catalog.shared.character(set: "B", tier: 4), size: 74, seat: 1).offset(y: 40)
                    CharacterBadge(info: Catalog.shared.character(set: "C", tier: 4), size: 74, seat: 0)
                        .offset(y: -100 + 66 * phase * 2)
                } else {
                    CharacterBadge(info: Catalog.shared.character(set: "C", tier: 5), size: 92, seat: 0)
                        .offset(y: 30).scaleEffect(phase < 0.6 ? 0.8 + (phase - 0.5) * 2 : 1)
                    Text("抢到了!").font(.system(size: 22, weight: .black, design: .rounded))
                        .foregroundStyle(Theme.seatSwiftUI(0)).offset(y: -55)
                }
            }
        }
    }
}

/// The three main characters.
private struct HeroDemo: View {
    @State private var bob = false
    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 6) {
                ForEach(["A", "B", "C"], id: \.self) { s in
                    CharacterBadge(info: Catalog.shared.crown(of: s), size: 80)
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
