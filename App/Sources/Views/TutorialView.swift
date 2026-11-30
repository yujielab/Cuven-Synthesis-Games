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
        .animation(Theme.Motion.snappy, value: isLast)
    }

    private func pager(wide: Bool) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 0) {
                ForEach(0..<Self.pageCount, id: \.self) { (index: Int) in
                    TutorialPage(index: index, wide: wide)
                        .containerRelativeFrame([.horizontal, .vertical])
                        .scrollTransition(.interactive, axis: .horizontal) { content, phase in
                            content
                                .opacity(phase.isIdentity ? 1.0 : 0.3)
                                .scaleEffect(phase.isIdentity ? 1.0 : 0.9)
                        }
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: $page)
    }

    /// Pills: the current page's is long and orange; tap one to jump to it. Each pill sits in its
    /// own hit area (at least 28 × 44 pt), and the areas do not overlap.
    private var indicator: some View {
        HStack(spacing: 0) {
            ForEach(0..<Self.pageCount, id: \.self) { (index: Int) in
                Capsule()
                    .fill(index == current ? Theme.accent : Theme.ink.opacity(0.18))
                    .frame(width: index == current ? 26 : 9, height: 9)
                    .padding(.horizontal, 4)
                    .frame(minWidth: 28, minHeight: 44)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        guard index != current else { return }
                        SoundEngine.shared.tap()
                        Haptics.shared.select()
                        withAnimation(Theme.Motion.gentle) { page = index }
                    }
            }
        }
        .animation(Theme.Motion.snappy, value: current)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("第 \(current + 1) 页，共 \(Self.pageCount) 页")
    }

    private var nextButton: some View {
        Button {
            SoundEngine.shared.tap()
            if isLast {
                onDone()
            } else {
                withAnimation(Theme.Motion.gentle) { page = current + 1 }
            }
        } label: {
            Text(isLast ? "开始玩！" : "下一步")
                .font(.system(size: 19, weight: .heavy, design: .rounded))
                .contentTransition(.opacity)
                .frame(maxWidth: 320)
                .padding(.vertical, 14)
        }
        .buttonStyle(.glassProminent)
        .tint(Theme.accent)
        .padding(.bottom, 24)
        // The label cross-fades whether the page changed by a swipe or a tap.
        .animation(Theme.Motion.snappy, value: isLast)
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

/// Easing for the looping demos (they run on a clock, not on SwiftUI animations).
private enum DemoEase {
    static func clamp(_ x: Double) -> Double { min(max(x, 0), 1) }
    /// Progress of `t` through the window [from, to], clamped to 0...1.
    static func window(_ t: Double, _ from: Double, _ to: Double) -> Double { clamp((t - from) / (to - from)) }
    static func easeIn(_ x: Double) -> Double { x * x }
    static func easeOut(_ x: Double) -> Double { 1 - (1 - x) * (1 - x) }
    /// Pop for text and labels: overshoots to about 1.1 and settles at 1 (never for characters).
    static func pop(_ x: Double) -> Double {
        let c = 1.7
        let y = clamp(x) - 1
        return max(0.01, 1 + (c + 1) * y * y * y + c * y * y)
    }
    /// Fades a loop in at its start and out at its end, so it never jumps back to the beginning.
    static func loopFade(_ t: Double, fadeIn: Double = 0.08, fadeOut: Double = 0.1) -> Double {
        min(window(t, 0, fadeIn), 1 - window(t, 1 - fadeOut, 1))
    }

    /// Reduce Motion: the demos step between "before" and "after" instead of moving. The old
    /// state is gone before the new one fades in, so two sets of characters never overlap.
    static var stepSwap: AnyTransition {
        AnyTransition.asymmetric(insertion: AnyTransition.opacity.animation(Theme.Motion.fadeIn.delay(0.12)),
                                 removal: AnyTransition.opacity.animation(Theme.Motion.vanish))
    }

    /// Reduce Motion: which half of the step cycle `date` falls in (flips every `period` seconds).
    static func secondStep(_ date: Date, since start: Date, period: Double) -> Bool {
        Int((date.timeIntervalSince(start) / period).rounded()) % 2 == 1
    }
}

/// Two tier-1 characters roll together (speeding up), touch and become a tier-2 one with a
/// sparkle burst well clear of it; the whole scene fades out and starts again.
private struct MergeDemo: View {
    private static let period = 2.8
    @State private var start = Date()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if reduceMotion {
            steps
        } else {
            moving
        }
    }

    /// Reduce Motion: the two side by side (touching), then the merged one, nothing sliding.
    private var steps: some View {
        TimelineView(.periodic(from: start, by: 1.6)) { tl in
            let merged = DemoEase.secondStep(tl.date, since: start, period: 1.6)
            ZStack {
                if merged {
                    VStack(spacing: 10) {
                        Text("1 级 + 1 级 = 2 级！")
                            .font(.system(size: 20, weight: .black, design: .rounded))
                            .foregroundStyle(Theme.tierSwiftUI(2))
                        CharacterBadge(info: Catalog.shared.character(set: "A", tier: 2), size: 96)
                    }
                    .transition(DemoEase.stepSwap)
                } else {
                    HStack(spacing: 0) {
                        CharacterBadge(info: Catalog.shared.character(set: "A", tier: 1), size: 70)
                        CharacterBadge(info: Catalog.shared.character(set: "A", tier: 1), size: 70)
                    }
                    .transition(DemoEase.stepSwap)
                }
            }
            .animation(Theme.Motion.fade, value: merged)
        }
    }

    private var moving: some View {
        TimelineView(.animation) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: Self.period) / Self.period
            let alpha = DemoEase.loopFade(t)
            ZStack {
                if t < 0.46 {
                    // They meet edge to edge (centres 70 pt apart): touching, never overlapping.
                    let approach = DemoEase.easeIn(DemoEase.window(t, 0.06, 0.46))
                    let x = 35 + 44 * (1 - approach)
                    CharacterBadge(info: Catalog.shared.character(set: "A", tier: 1), size: 70).offset(x: -x)
                    CharacterBadge(info: Catalog.shared.character(set: "A", tier: 1), size: 70).offset(x: x)
                } else {
                    // Grows in to full size (never past it), then settles with a small squash.
                    let q = DemoEase.window(t, 0.46, 1)
                    let grow: Double = 0.6 + 0.4 * DemoEase.easeOut(DemoEase.window(q, 0, 0.14))
                    let squash: Double = 1 - 0.06 * sin(DemoEase.window(q, 0.12, 0.34) * Double.pi)
                    CharacterBadge(info: Catalog.shared.character(set: "A", tier: 2), size: 96)
                        .scaleEffect(x: CGFloat(grow), y: CGFloat(grow * squash), anchor: .bottom)
                    Canvas { ctx, size in
                        let centre = CGPoint(x: size.width / 2, y: size.height / 2)
                        let burst = DemoEase.easeOut(DemoEase.window(q, 0, 0.6))
                        let fade = 1 - DemoEase.window(q, 0.15, 0.6)
                        guard fade > 0 else { return }
                        for k in 0..<8 {
                            // Scattered angles and distances: a burst, never a ring around the character.
                            let angle: Double = Double(k) * Double.pi / 4 + 0.3 + Double((k * 53) % 7 - 3) * 0.08
                            let distance: Double = 60 + 50 * burst + Double((k * 37) % 5) * 6
                            let point = CGPoint(x: centre.x + CGFloat(cos(angle) * distance),
                                                y: centre.y + CGFloat(sin(angle) * distance))
                            let color = Theme.tierSwiftUI(k % 2 == 0 ? 2 : 4)
                            ctx.fill(DemoSparkle.path(center: point, radius: CGFloat(7 * fade + 2)),
                                     with: .color(color.opacity(fade)))
                        }
                    }
                    .frame(width: 260, height: 220)
                    .allowsHitTesting(false)
                    let label = DemoEase.window(q, 0.06, 0.3)
                    Text("1 级 + 1 级 = 2 级！")
                        .font(.system(size: 20, weight: .black, design: .rounded))
                        .foregroundStyle(Theme.tierSwiftUI(2))
                        .scaleEffect(CGFloat(DemoEase.pop(label)))
                        .opacity(DemoEase.clamp(label * 3))
                        .offset(y: -92)
                }
            }
            .opacity(alpha)
        }
    }
}

/// Blue and red take turns: the side whose turn it is stands tall in full colour, and the arrows
/// point at it.
private struct TurnDemo: View {
    @State private var start = Date()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // Only needs to change once per turn, not every frame.
        TimelineView(.periodic(from: start, by: 1.2)) { tl in
            let turn = Int((tl.date.timeIntervalSince(start) / 1.2).rounded())
            let blueTurn = turn % 2 == 0
            HStack(spacing: 30) {
                side(set: "A", seat: 0, name: "你", active: blueTurn)
                // Reduce Motion: the arrow swaps direction (a cross-fade) instead of spinning round.
                Image(systemName: reduceMotion && !blueTurn ? "chevron.right.2" : "chevron.left.2")
                    .font(.system(size: 26, weight: .heavy))
                    .foregroundStyle(Theme.seatSwiftUI(blueTurn ? 0 : 1).opacity(0.8))
                    .rotationEffect(.degrees(reduceMotion || blueTurn ? 0 : 180))
                    .contentTransition(.opacity)
                    .animation(reduceMotion ? Theme.Motion.fade : Theme.Motion.bouncy, value: blueTurn)
                side(set: "C", seat: 1, name: "对手", active: !blueTurn)
            }
            .foregroundStyle(Theme.ink)
        }
    }

    private func side(set: String, seat: Int, name: String, active: Bool) -> some View {
        VStack(spacing: 8) {
            // Scale is critically damped (a character never grows past full size); the lift
            // follows through a little. Reduce Motion: only the dimming and the name pill change.
            CharacterBadge(info: Catalog.shared.crown(of: set), size: 88, seat: seat)
                .scaleEffect(active || reduceMotion ? 1 : 0.8, anchor: .bottom)
                .animation(Theme.Motion.settle, value: active)
                .offset(y: active && !reduceMotion ? -4 : 0)
                .animation(Theme.Motion.bouncy, value: active)
                .opacity(active ? 1 : 0.5)
                .animation(Theme.Motion.fade, value: active)
            Text(name)
                .font(.system(size: 16, weight: .heavy, design: .rounded))
                .foregroundStyle(active ? Color.white : Theme.ink.opacity(0.6))
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
                .background(Capsule().fill(active ? Theme.seatSwiftUI(seat) : Color.white.opacity(0.6)))
                .animation(Theme.Motion.snappy, value: active)
        }
    }
}

/// Your piece falls (speeding up) onto the opponent's same-tier piece: the result is yours.
private struct CaptureDemo: View {
    private static let period = 2.8
    @State private var start = Date()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if reduceMotion {
            steps
        } else {
            moving
        }
    }

    /// Reduce Motion: your piece resting on theirs (touching), then the result, now yours.
    private var steps: some View {
        TimelineView(.periodic(from: start, by: 1.6)) { tl in
            let captured = DemoEase.secondStep(tl.date, since: start, period: 1.6)
            ZStack {
                if captured {
                    VStack(spacing: 10) {
                        Text("抢到了！")
                            .font(.system(size: 22, weight: .black, design: .rounded))
                            .foregroundStyle(Theme.seatSwiftUI(0))
                        CharacterBadge(info: Catalog.shared.character(set: "C", tier: 5), size: 92, seat: 0)
                    }
                    .transition(DemoEase.stepSwap)
                } else {
                    VStack(spacing: 0) {
                        CharacterBadge(info: Catalog.shared.character(set: "C", tier: 4), size: 74, seat: 0)
                        CharacterBadge(info: Catalog.shared.character(set: "B", tier: 4), size: 74, seat: 1)
                    }
                    .transition(DemoEase.stepSwap)
                }
            }
            .animation(Theme.Motion.fade, value: captured)
        }
    }

    private var moving: some View {
        TimelineView(.animation) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: Self.period) / Self.period
            ZStack {
                if t < 0.46 {
                    // Lands edge to edge on top of the other (centres 74 pt apart).
                    let fall = DemoEase.easeIn(DemoEase.window(t, 0.08, 0.46))
                    CharacterBadge(info: Catalog.shared.character(set: "B", tier: 4), size: 74, seat: 1).offset(y: 40)
                    CharacterBadge(info: Catalog.shared.character(set: "C", tier: 4), size: 74, seat: 0)
                        .offset(y: -100 + 66 * fall)
                } else {
                    let q = DemoEase.window(t, 0.46, 1)
                    // Grows to full size, never past it.
                    let grow = 0.8 + 0.2 * DemoEase.easeOut(DemoEase.window(q, 0, 0.16))
                    CharacterBadge(info: Catalog.shared.character(set: "C", tier: 5), size: 92, seat: 0)
                        .scaleEffect(CGFloat(grow), anchor: .bottom)
                        .offset(y: 30)
                    let label = DemoEase.window(q, 0.06, 0.3)
                    Text("抢到了！")
                        .font(.system(size: 22, weight: .black, design: .rounded))
                        .foregroundStyle(Theme.seatSwiftUI(0))
                        .scaleEffect(CGFloat(DemoEase.pop(label)))
                        .opacity(DemoEase.clamp(label * 3))
                        .offset(y: -55)
                }
            }
            .opacity(DemoEase.loopFade(t))
        }
    }
}

/// The three crowns as one 3D lineup (drag to turn, tap to hop) over a hero meter that charges
/// in steps (as captures do in a match), glows when full, then drains and starts again.
private struct HeroDemo: View {
    @State private var level = 0.2
    @State private var full = false
    /// Bumped each time the meter fills: the bolt bounces once (not again as it drains).
    @State private var charges = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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
                    .foregroundStyle(Theme.gold)
                    .symbolEffect(.bounce, value: charges)
                MeterBar(value: level, color: Theme.gold, height: 10, glowing: full)
                    .frame(width: 200)
            }
        }
        .task {
            guard !reduceMotion else {
                level = 1
                full = true
                return
            }
            await charge()
        }
    }

    /// Runs while the page is on screen (the task is cancelled when it leaves).
    private func charge() async {
        while !Task.isCancelled {
            do {
                for step in [0.4, 0.6, 0.8, 1.0] {
                    try await Task.sleep(for: .milliseconds(650))
                    level = step
                }
                try await Task.sleep(for: .milliseconds(400))
                full = true
                charges += 1
                try await Task.sleep(for: .milliseconds(1500))
                full = false
                level = 0.2
                try await Task.sleep(for: .milliseconds(500))
            } catch {
                return
            }
        }
    }
}
