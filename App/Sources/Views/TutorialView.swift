import MergeCore
import SwiftUI

/// Four short pages: the whole game in one sentence each. Pages swipe with a soft scale-and-fade,
/// a pill indicator shows where you are, and the last page ends with a little confetti.
struct TutorialView: View {
    var onDone: () -> Void
    @State private var page: Int? = 0
    @State private var celebrated = false

    private static let pageCount = 4

    private var current: Int { page ?? 0 }
    private var isLast: Bool { current >= Self.pageCount - 1 }

    var body: some View {
        ZStack {
            PlayfulBackground()
            GeometryReader { geo in
                let wide = geo.size.width > geo.size.height * 1.15
                VStack(spacing: 10) {
                    topBar
                    pager(wide: wide)
                    indicator
                    nextButton
                }
            }
            if celebrated {
                ConfettiView(colors: [Theme.setColor("A"), Theme.setColor("B"), Theme.setColor("C"),
                                      Theme.tierSwiftUI(4), Theme.tierSwiftUI(11), Theme.accent],
                             count: 50, duration: 2.4)
                    .ignoresSafeArea()
            }
        }
        .onChange(of: page) { _, newPage in
            if newPage == Self.pageCount - 1 && !celebrated {
                celebrated = true
                Haptics.shared.success()
            }
        }
    }

    /// "跳过" until the last page; the bar keeps its height, so the pages never jump.
    private var topBar: some View {
        HStack {
            Spacer()
            if !isLast {
                Button {
                    SoundEngine.shared.tap()
                    onDone()
                } label: {
                    Text("跳过")
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                        .foregroundStyle(Theme.ink.opacity(0.6))
                        .padding(.horizontal, 6)
                }
                .buttonStyle(.glass)
                .transition(.opacity.combined(with: .scale(scale: 0.8)))
            }
        }
        .frame(height: 44)
        .padding(.horizontal, 20)
        .padding(.top, 14)
        .animation(.easeInOut(duration: 0.2), value: isLast)
    }

    private func pager(wide: Bool) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 0) {
                ForEach(0..<Self.pageCount, id: \.self) { (index: Int) in
                    TutorialPage(index: index, wide: wide)
                        .containerRelativeFrame([.horizontal, .vertical])
                        .scrollTransition(.interactive, axis: .horizontal) { content, phase in
                            content
                                .opacity(phase.isIdentity ? 1.0 : 0.35)
                                .scaleEffect(phase.isIdentity ? 1.0 : 0.86)
                        }
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: $page)
    }

    /// Pills: the current page's is long and orange; tap one to jump to it.
    private var indicator: some View {
        HStack(spacing: 7) {
            ForEach(0..<Self.pageCount, id: \.self) { (index: Int) in
                Capsule()
                    .fill(index == current ? Theme.accent : Theme.ink.opacity(0.18))
                    .frame(width: index == current ? 26 : 9, height: 9)
                    .contentShape(Rectangle().inset(by: -6))
                    .onTapGesture {
                        SoundEngine.shared.tap()
                        withAnimation(.spring(response: 0.45, dampingFraction: 0.85)) { page = index }
                    }
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.7), value: current)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("第 \(current + 1) 页，共 \(Self.pageCount) 页")
    }

    private var nextButton: some View {
        Button {
            SoundEngine.shared.tap()
            if isLast {
                onDone()
            } else {
                withAnimation(.spring(response: 0.45, dampingFraction: 0.85)) { page = current + 1 }
            }
        } label: {
            Text(isLast ? "开始玩!" : "下一步")
                .font(.system(size: 19, weight: .heavy, design: .rounded))
                .contentTransition(.opacity)
                .frame(maxWidth: 320)
                .padding(.vertical, 14)
        }
        .buttonStyle(.glassProminent)
        .tint(Theme.accent)
        .padding(.bottom, 24)
    }
}

private struct TutorialPage: View {
    let index: Int
    let wide: Bool
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    private static let titles = ["一样的就能合成", "对战：轮流投放", "你回合的合成都归你", "技能和主角登场"]
    private static let texts = [
        "拖动瞄准，松手投放。两只一样的角色碰到一起，就合成下一级。彩虹泡泡碰到谁，谁就升一级（对战里还会归你）。连续合成会越来越响！",
        "两人往同一个罐子里轮流投。你的当前和下一只都看得见，点一下就能交换，二选一投下去。",
        "合掉对手的角色，就是把他的分抢过来；被挤出顶线的角色，分数归对方。每人 30 回合，最后罐子里你的角色加上抢到的分，谁多谁赢！",
        "有些角色合成出来会放技能。被抢得越多，主角能量涨得越快——满了就呼叫主角大逆转！",
    ]

    var body: some View {
        // iPhone landscape: the sheet is only ~360 pt tall, so shrink the demo to keep the text visible.
        let short = verticalSizeClass == .compact
        if wide {
            // Demo on the left, words on the right: nothing sits on the fold of a wide screen.
            HStack(spacing: 40) {
                demo
                    .scaleEffect(short ? 0.7 : 1)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                words
                    .frame(maxWidth: .infinity)
            }
            .padding(.horizontal, 24)
        } else {
            VStack(spacing: short ? 10 : 18) {
                Spacer(minLength: 0)
                demo.scaleEffect(short ? 0.6 : 1).frame(height: short ? 132 : 220)
                words
                Spacer(minLength: 0)
            }
        }
    }

    private var words: some View {
        VStack(spacing: 10) {
            Text("第 \(index + 1) 步")
                .font(.system(size: 13, weight: .heavy, design: .rounded))
                .foregroundStyle(Theme.accent)
                .padding(.horizontal, 10)
                .padding(.vertical, 3)
                .background(Capsule().fill(Theme.accent.opacity(0.14)))
            Text(Self.titles[index])
                .font(.system(size: 28, weight: .black, design: .rounded))
                .foregroundStyle(Theme.ink)
                .multilineTextAlignment(.center)
            Text(Self.texts[index])
                .font(.system(size: 16, weight: .medium, design: .rounded))
                .foregroundStyle(Theme.ink.opacity(0.8))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 30)
                .frame(maxWidth: 520)
        }
    }

    @ViewBuilder
    private var demo: some View {
        switch index {
        case 0: MergeDemo()
        case 1: TurnDemo()
        case 2: CaptureDemo()
        default: HeroDemo()
        }
    }
}

/// Four-point sparkles drawn into a Canvas (never circles).
private enum DemoSparkle {
    static func path(center c: CGPoint, radius r: CGFloat) -> Path {
        var p = Path()
        let pinch: CGFloat = r * 0.2
        p.move(to: CGPoint(x: c.x, y: c.y - r))
        p.addQuadCurve(to: CGPoint(x: c.x + r, y: c.y), control: CGPoint(x: c.x + pinch, y: c.y - pinch))
        p.addQuadCurve(to: CGPoint(x: c.x, y: c.y + r), control: CGPoint(x: c.x + pinch, y: c.y + pinch))
        p.addQuadCurve(to: CGPoint(x: c.x - r, y: c.y), control: CGPoint(x: c.x - pinch, y: c.y + pinch))
        p.addQuadCurve(to: CGPoint(x: c.x, y: c.y - r), control: CGPoint(x: c.x - pinch, y: c.y - pinch))
        p.closeSubpath()
        return p
    }
}

/// Two tier-1 characters meet and become a tier-2 one, with sparkles flying out well clear of it.
private struct MergeDemo: View {
    var body: some View {
        TimelineView(.animation) { tl in
            let phase = tl.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 2.4) / 2.4
            ZStack {
                if phase < 0.5 {
                    // They meet edge to edge (centres 70 pt apart): touching, never overlapping.
                    let x = 35 + 40 * (1 - phase * 2)
                    CharacterBadge(info: Catalog.shared.character(set: "A", tier: 1), size: 70).offset(x: -x)
                    CharacterBadge(info: Catalog.shared.character(set: "A", tier: 1), size: 70).offset(x: x)
                } else {
                    // Grows in to full size (never past it), then settles with a small squash.
                    let q = (phase - 0.5) / 0.5
                    let grow: Double = min(1, 0.6 + q * 4)
                    let squash: Double = q < 0.1 ? 1 : 1 - 0.05 * sin(min(1, (q - 0.1) / 0.25) * Double.pi)
                    CharacterBadge(info: Catalog.shared.character(set: "A", tier: 2), size: 96)
                        .scaleEffect(x: CGFloat(grow), y: CGFloat(grow * squash), anchor: .bottom)
                    Canvas { ctx, size in
                        let centre = CGPoint(x: size.width / 2, y: size.height / 2)
                        let fade = max(0, 1 - q * 1.6)
                        guard fade > 0 else { return }
                        for k in 0..<8 {
                            // Scattered angles and distances: a burst, never a ring around the character.
                            let angle: Double = Double(k) * Double.pi / 4 + 0.3 + Double((k * 53) % 7 - 3) * 0.08
                            let distance: Double = 60 + 46 * q + Double((k * 37) % 5) * 6
                            let point = CGPoint(x: centre.x + CGFloat(cos(angle) * distance),
                                                y: centre.y + CGFloat(sin(angle) * distance))
                            let color = Theme.tierSwiftUI(k % 2 == 0 ? 2 : 4)
                            ctx.fill(DemoSparkle.path(center: point, radius: CGFloat(7 * fade + 2)),
                                     with: .color(color.opacity(fade)))
                        }
                    }
                    .frame(width: 260, height: 220)
                    .allowsHitTesting(false)
                    Text("1 级 + 1 级 = 2 级!").font(.system(size: 20, weight: .black, design: .rounded))
                        .foregroundStyle(Theme.tierSwiftUI(2)).offset(y: -92)
                }
            }
        }
    }
}

/// Blue and red take turns: the side whose turn it is stands tall in full colour.
private struct TurnDemo: View {
    var body: some View {
        TimelineView(.animation) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            let blueTurn = Int(t / 1.2) % 2 == 0
            HStack(spacing: 30) {
                side(set: "A", seat: 0, name: "你", active: blueTurn)
                Image(systemName: "arrow.left.arrow.right")
                    .font(.title)
                    .foregroundStyle(Theme.ink.opacity(0.6))
                    .rotationEffect(.degrees(blueTurn ? 0 : 180))
                side(set: "C", seat: 1, name: "对手", active: !blueTurn)
            }
            .foregroundStyle(Theme.ink)
            .animation(.spring(response: 0.35, dampingFraction: 0.6), value: blueTurn)
        }
    }

    private func side(set: String, seat: Int, name: String, active: Bool) -> some View {
        VStack(spacing: 8) {
            CharacterBadge(info: Catalog.shared.crown(of: set), size: 88, seat: seat)
                .scaleEffect(active ? 1 : 0.8, anchor: .bottom)
                .opacity(active ? 1 : 0.5)
            Text(name)
                .font(.system(size: 16, weight: .heavy, design: .rounded))
                .foregroundStyle(active ? Color.white : Theme.ink.opacity(0.6))
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
                .background(Capsule().fill(active ? Theme.seatSwiftUI(seat) : Color.white.opacity(0.6)))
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
                    // Lands edge to edge on top of the other (centres 74 pt apart).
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

/// The three crowns as one 3D lineup (drag to turn, tap to hop) over a filling hero meter.
private struct HeroDemo: View {
    @State private var charged = false

    var body: some View {
        let lineup: [CharacterInfo] = ["B", "A", "C"].compactMap { (s: String) -> CharacterInfo? in
            Catalog.shared.crown(of: s)
        }
        VStack(spacing: 12) {
            Character3DView(lineup, interactive: true, autoSpin: true)
                .frame(width: 300, height: 160)
            HStack(spacing: 8) {
                Image(systemName: "bolt.fill")
                    .font(.system(size: 15, weight: .black))
                    .foregroundStyle(Color(hex: 0xF5B700))
                MeterBar(value: charged ? 1 : 0.3, color: Color(hex: 0xF5B700), height: 10, glowing: charged)
                    .frame(width: 200)
                    .animation(.easeInOut(duration: 1.6).repeatForever(), value: charged)
            }
        }
        .onAppear { charged = true }
    }
}
