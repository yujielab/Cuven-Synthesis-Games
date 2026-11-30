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
            PlayfulBackground(set: set)
            if let c = controller {
                GeometryReader { (geo: GeometryProxy) in
                    // A discovery card covers the top of the screen: skill banners move below it.
                    GameLayout(scene: c.scene, toast: c.toast, toastTop: c.discovery == nil ? 70 : 104) {
                        topBar(c)
                    } bottom: {
                        bottomBar(c)
                    } side: {
                        // Wide (landscape) layout: one column of equal-width cards beside the jar, under the
                        // crown as a 3D mascot when the screen is tall enough (Duo inner screen, not a phone).
                        VStack(spacing: 14) {
                            if geo.size.height >= 560 {
                                mascot(c, height: 150)
                            }
                            topBar(c, showNext: false)
                                .padding(.horizontal, 12).padding(.vertical, 8)
                                .glassEffect(.regular, in: .rect(cornerRadius: 22))
                            piecesPanel(c, large: true)
                            SoloBottomBar(controller: c, set: set, stretch: true, mascot: false)
                        }
                        .frame(maxWidth: 340)
                    }
                }
                if !app.profile.seenSoloCoach && c.drops == 0 && !c.isOver {
                    JarCoachMark(text: "按住屏幕左右拖动瞄准\n松手就投下去，一样的会合成!")
                }
                HeroShowcaseLayer(showcase: c.heroShowcase)
                DiscoveryLayer(discovery: c.discovery, toastVisible: c.toast != nil)
                resultLayer(c)
                if showPause {
                    pauseOverlay(c)
                        .transition(.opacity)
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

    // MARK: HUD

    private func topBar(_ c: SoloController, showNext: Bool = true) -> some View {
        let liveRecord = c.best > 0 && c.score > c.best
        return HStack(spacing: 10) {
            RoundIconButton(icon: "pause.fill", label: "暂停") {
                c.paused = true
                withAnimation(.easeOut(duration: 0.2)) { showPause = true }
            }
            VStack(alignment: .leading, spacing: 0) {
                Text("分数").font(.system(size: 11, weight: .bold, design: .rounded)).opacity(0.6)
                PoppingScore(value: c.score, size: 28)
            }
            .layoutPriority(1)
            .accessibilityElement(children: .combine)
            Spacer(minLength: 4)
            if let combo = c.combo {
                ComboChip(combo: combo, compact: true)
                    .transition(.scale(scale: 0.5).combined(with: .opacity))
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 0) {
                HStack(spacing: 3) {
                    if liveRecord {
                        Image(systemName: "crown.fill").font(.system(size: 10, weight: .bold))
                            .transition(.scale.combined(with: .opacity))
                    }
                    Text(liveRecord ? "新纪录!" : (daily ? "今日最高" : "最高"))
                        .font(.system(size: 11, weight: .heavy, design: .rounded))
                }
                .foregroundStyle(liveRecord ? Theme.gold : Theme.ink.opacity(0.6))
                Text("\(max(c.best, c.score))")
                    .font(.system(size: 18, weight: .heavy, design: .rounded))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .contentTransition(.numericText())
                    .animation(.snappy, value: max(c.best, c.score))
            }
            .animation(.spring(response: 0.35, dampingFraction: 0.6), value: liveRecord)
            if showNext {
                VStack(spacing: 2) {
                    Text("下一只").font(.system(size: 10, weight: .bold, design: .rounded)).opacity(0.6)
                    ZStack {
                        // Pops in after every drop, once the old one has faded out.
                        PieceView(tier: c.next, set: set, size: 40)
                            .id(c.drops)
                            .transition(.pieceSwap(scale: 0.4))
                    }
                    .frame(width: 40, height: 40)
                    .animation(.spring(response: 0.34, dampingFraction: 0.55), value: c.drops)
                }
                .padding(6)
                .glassEffect(.regular, in: .rect(cornerRadius: 14))
                .accessibilityElement(children: .combine)
            }
        }
        .foregroundStyle(Theme.ink)
        .padding(.top, 4)
        .animation(.spring(response: 0.3, dampingFraction: 0.62), value: c.combo)
    }

    private func bottomBar(_ c: SoloController) -> some View {
        SoloBottomBar(controller: c, set: set, mascot: c.heroShowcase == nil && !showPause && !c.isOver)
    }

    /// The set's crown as a 3D mascot (tap: it hops). Its space is kept while it is hidden, so the
    /// column never jumps; it is hidden during the hero entrance, the pause menu and the result,
    /// which show their own 3D figures, and while a discovery card covers the top of the column.
    private func mascot(_ c: SoloController, height: CGFloat) -> some View {
        let visible: Bool = c.heroShowcase == nil && c.discovery == nil && !showPause && !c.isOver
        return ZStack {
            if let crown = Catalog.shared.crown(of: set), visible {
                Character3DView(crown, interactive: true, autoSpin: true, lowPower: true)
                    .transition(.opacity)
            }
        }
        .frame(width: height * 1.2, height: height)
        .animation(.easeInOut(duration: 0.25), value: visible)
    }

    private func piecesPanel(_ c: SoloController, large: Bool = false) -> some View {
        let big: CGFloat = large ? 88 : 64
        let small: CGFloat = large ? 64 : 48
        return HStack(alignment: .bottom, spacing: large ? 36 : 22) {
            VStack(spacing: 8) {
                ZStack {
                    PieceView(tier: c.current, set: set, size: big)
                        .id(c.drops)
                        .transition(.pieceSwap(scale: 0.5))
                }
                .frame(width: big, height: big)
                Text("当前").font(.system(size: 13, weight: .bold, design: .rounded)).opacity(0.6)
            }
            Image(systemName: "chevron.left.2")
                .font(.system(size: 14, weight: .heavy))
                .opacity(0.3)
                .padding(.bottom, 34)
                .accessibilityHidden(true)
            VStack(spacing: 8) {
                ZStack {
                    PieceView(tier: c.next, set: set, size: small)
                        .id(c.drops)
                        .transition(.pieceSwap(scale: 0.4))
                }
                .frame(width: small, height: small)
                Text("下一只").font(.system(size: 13, weight: .bold, design: .rounded)).opacity(0.6)
            }
        }
        .animation(.spring(response: 0.36, dampingFraction: 0.58), value: c.drops)
        .padding(.top, 12)
        .foregroundStyle(Theme.ink)
        .padding(14)
        .frame(maxWidth: large ? .infinity : nil)
        .glassEffect(.regular, in: .rect(cornerRadius: 22))
    }

    // MARK: Overlays

    private func resultLayer(_ c: SoloController) -> some View {
        ZStack {
            if c.isOver {
                Color.black.opacity(0.28).ignoresSafeArea()
                    .transition(.opacity)
                ResultCard(headline: daily ? "今日挑战完成!" : (c.newRecord ? "新纪录!" : "罐子满啦"),
                           tint: Theme.setColor(set),
                           lines: [ResultLine(label: "分数", value: c.score, emphasis: true,
                                              badge: c.newRecord ? "新纪录" : nil),
                                   ResultLine(label: daily ? "今日最高" : "最高纪录", value: max(c.best, c.score)),
                                   ResultLine(label: "投放次数", value: c.drops, suffix: " 次"),
                                   ResultLine(label: "最长连锁", value: c.bestChain, suffix: " 连")],
                           report: c.report, hero: Catalog.shared.crown(of: set), celebrate: c.newRecord,
                           primary: ("再来一局", { c.restart() }), secondary: ("返回", { dismiss() }),
                           extra: daily ? "连续挑战 \(app.profile.dailyStreak) 天 · 明天再来!" : nil)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.3), value: c.isOver)
    }

    private func pauseOverlay(_ c: SoloController) -> some View {
        GamePauseOverlay(title: "暂停",
                         stats: "分数 \(c.score) · \(daily ? "今日最高" : "最高") \(max(c.best, c.score))",
                         crown: Catalog.shared.crown(of: set),
                         tint: Theme.setColor(set),
                         resume: {
                             withAnimation(.easeOut(duration: 0.2)) { showPause = false }
                             c.paused = false
                         },
                         restart: {
                             withAnimation(.easeOut(duration: 0.2)) { showPause = false }
                             c.restart()
                             c.paused = false
                         },
                         leaveTitle: "返回菜单",
                         leave: { dismiss() })
    }
}

/// Danger / shield hint + hero button; stacks vertically when placed beside the jar.
private struct SoloBottomBar: View {
    let controller: SoloController
    let set: String
    /// Full-width hero button with the hint above it (wide layout's side column).
    var stretch = false
    /// Beside the jar (narrow column): the crown as a 3D mascot just above the controls.
    var mascot = false
    @Environment(\.verticalControls) private var vertical

    var body: some View {
        let c = controller
        let full = c.heroMeter >= SoloGame.heroMax
        let crown = Catalog.shared.crown(of: set)
        let layout = vertical || stretch ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
        layout {
            if vertical && !stretch {
                // Low in the column, just above the controls (clear of the banners and cards at the
                // top of the screen); shrinks (to nothing) before the controls do when the column is short.
                Spacer(minLength: 0)
                ZStack {
                    if mascot, let crown {
                        Character3DView(crown, interactive: true, autoSpin: true, lowPower: true)
                            .transition(.opacity)
                    }
                }
                .frame(width: 108)
                .frame(minHeight: 0, maxHeight: 120)
                .animation(.easeInOut(duration: 0.25), value: mascot)
            }
            // Beside the jar the column is centred: keep the hint's space so the column never jumps.
            if c.danger > 0 || c.shieldSeconds > 0 || stretch {
                statusChip(c)
            }
            if !vertical && !stretch { Spacer() }
            Button { c.callHero() } label: {
                let inner = vertical ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 8))
                inner {
                    CharacterBadge(info: crown, size: vertical ? 44 : 36)
                        .modifier(PopOnChange(trigger: full, amount: 0.22, anchor: .bottom))
                    VStack(alignment: vertical ? .center : .leading, spacing: 3) {
                        Text(full ? "呼叫\(crown?.name ?? "主角")!" : "主角能量")
                            .font(.system(size: stretch ? 15 : 13, weight: .heavy, design: .rounded))
                            .lineLimit(1).minimumScaleFactor(0.7)
                        MeterBar(value: Double(c.heroMeter) / Double(SoloGame.heroMax), color: Theme.gold,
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
                // Outside the repeating animation, so the glow fades in and out once.
                .modifier(ReadyGlow(active: full, cornerRadius: 20))
                .animation(.easeInOut(duration: 0.25), value: full)
            }
            .buttonStyle(PressableStyle())
            .disabled(!full)
            .accessibilityLabel(full ? "呼叫主角" : "主角能量 \(c.heroMeter) / \(SoloGame.heroMax)")
        }
        .padding(.bottom, 4)
        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: c.danger > 0)
        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: c.shieldSeconds > 0)
    }

    /// Red "危险" chip with how close the run is to ending, or a teal shield countdown while a
    /// skill keeps the line safe; invisible (space kept) in the side column when neither applies.
    @ViewBuilder
    private func statusChip(_ c: SoloController) -> some View {
        let compact = vertical && !stretch
        if c.danger > 0 {
            let chip = compact ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 6))
            chip {
                Label("危险!", systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 14, weight: .heavy, design: .rounded))
                    .symbolEffect(.pulse, isActive: true)
                MeterBar(value: c.danger, color: .white, height: 5)
                    .frame(width: compact ? 70 : 54)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(Capsule().fill(Color(hex: 0xF0414F)))
            .shadow(color: Color(hex: 0xF0414F).opacity(0.45), radius: 6, y: 2)
            .modifier(Throb(amount: 0.05, period: 0.42))
            .transition(.scale(scale: 0.6).combined(with: .opacity))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("危险！快合成腾出空间")
        } else if c.shieldSeconds > 0 {
            Label("护盾 \(c.shieldSeconds) 秒", systemImage: "shield.fill")
                .font(.system(size: 13, weight: .heavy, design: .rounded))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .contentTransition(.numericText())
                .foregroundStyle(.white)
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(Capsule().fill(Color(hex: 0x2FB5A3)))
                .transition(.scale(scale: 0.6).combined(with: .opacity))
                .accessibilityLabel("护盾还有 \(c.shieldSeconds) 秒，顶线不会判负")
        } else {
            Label("危险!", systemImage: "exclamationmark.triangle.fill")
                .font(.system(size: 14, weight: .heavy, design: .rounded))
                .padding(.vertical, 7)
                .hidden()
                .accessibilityHidden(true)
        }
    }
}

// MARK: - In-game overlays shared with versus

extension AnyTransition {
    /// A HUD piece preview changing to another character: the old one is gone (0.08 s) before the
    /// new one pops in from `scale`, so two characters are never drawn over each other.
    static func pieceSwap(scale from: CGFloat) -> AnyTransition {
        let insertion: AnyTransition = AnyTransition.scale(scale: from).combined(with: AnyTransition.opacity)
            .animation(Animation.spring(response: 0.34, dampingFraction: 0.55).delay(0.09))
        let removal: AnyTransition = AnyTransition.opacity.animation(Animation.easeOut(duration: 0.08))
        return AnyTransition.asymmetric(insertion: insertion, removal: removal)
    }
}

/// A HUD score: the digits roll to the new value and the number pops when it grows (bigger
/// gains pop more).
struct PoppingScore: View {
    let value: Int
    var size: CGFloat
    var color: Color = Theme.ink
    var anchor: UnitPoint = .leading
    @State private var pops = 0
    @State private var up = false
    @State private var strength: CGFloat = 0.1

    var body: some View {
        Text("\(value)")
            .font(.system(size: size, weight: .black, design: .rounded))
            .foregroundStyle(color)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .contentTransition(.numericText())
            .animation(.snappy, value: value)
            .scaleEffect(up ? 1 + strength : 1, anchor: anchor)
            .onChange(of: value) { old, new in
                guard new > old else { return }
                strength = min(0.08 + CGFloat(new - old) / 800, 0.32)
                withAnimation(.spring(response: 0.14, dampingFraction: 0.55)) { up = true }
                pops += 1
            }
            .task(id: pops) {
                guard pops > 0 else { return }
                // A newer pop cancels this one; only a full wait lets the number settle.
                do { try await Task.sleep(for: .milliseconds(140)) } catch { return }
                withAnimation(.spring(response: 0.34, dampingFraction: 0.5)) { up = false }
            }
    }
}

/// Pops the view (springs up, then settles) each time `trigger` changes.
struct PopOnChange<Trigger: Equatable>: ViewModifier {
    let trigger: Trigger
    var amount: CGFloat = 0.18
    var anchor: UnitPoint = .center
    @State private var up = false
    @State private var pops = 0

    func body(content: Content) -> some View {
        content
            .scaleEffect(up ? 1 + amount : 1, anchor: anchor)
            .onChange(of: trigger) { _, _ in
                withAnimation(.spring(response: 0.14, dampingFraction: 0.5)) { up = true }
                pops += 1
            }
            .task(id: pops) {
                guard pops > 0 else { return }
                do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
                withAnimation(.spring(response: 0.34, dampingFraction: 0.5)) { up = false }
            }
    }
}

/// Gently pulses the view's scale for as long as it is on screen.
struct Throb: ViewModifier {
    var amount: CGFloat = 0.05
    var period: Double = 0.5
    @State private var on = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .scaleEffect(on && !reduceMotion ? 1 + amount : 1)
            .onAppear {
                withAnimation(.easeInOut(duration: period).repeatForever(autoreverses: true)) { on = true }
            }
    }
}

/// "3 连锁" chip in the HUD; pops each time the chain grows.
struct ComboChip: View {
    let combo: ComboFlash
    /// Versus: whose chain it is ("我" / "对手").
    var who: String? = nil
    /// Smaller, for the crowded solo score row.
    var compact = false

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: "flame.fill").font(.system(size: compact ? 11 : 12, weight: .black))
            Text(who.map { (w: String) -> String in "\(w) \(combo.chain) 连锁" } ?? "\(combo.chain) 连锁")
                .font(.system(size: compact ? 13 : 14, weight: .black, design: .rounded))
                .contentTransition(.numericText())
                .lineLimit(1)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, compact ? 8 : 10).padding(.vertical, compact ? 4 : 5)
        .background(Capsule().fill(combo.color))
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.45), lineWidth: 1))
        .shadow(color: combo.color.opacity(0.5), radius: 6, y: 2)
        .fixedSize()
        .modifier(PopOnChange(trigger: combo.chain, amount: 0.22))
        .animation(.snappy, value: combo.chain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(combo.chain) 连锁")
    }
}

/// A soft gold glow that breathes behind a ready hero button (a rounded rectangle around the whole
/// button, never a circle behind the character).
struct ReadyGlow: ViewModifier {
    let active: Bool
    var cornerRadius: CGFloat = 20

    func body(content: Content) -> some View {
        content.background {
            if active {
                BreathingGlow(cornerRadius: cornerRadius)
                    .transition(.opacity)
                    .allowsHitTesting(false)
            }
        }
    }
}

private struct BreathingGlow: View {
    let cornerRadius: CGFloat
    @State private var bright = false

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(Theme.gold)
            .blur(radius: 10)
            .opacity(bright ? 0.85 : 0.3)
            .onAppear {
                withAnimation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true)) { bright = true }
            }
    }
}

/// The SwiftUI half of a hero entrance, laid over the jar for HeroShowcase.duration: the crown as
/// a 3D figure that springs in and hops, and the skill's name above it. Tap-through. The SpriteKit
/// cut-in below keeps its shade, rays, ribbon ("… 登场!") and skill line.
struct HeroShowcaseLayer: View {
    let showcase: HeroShowcase?

    var body: some View {
        ZStack {
            if let showcase {
                GeometryReader { (geo: GeometryProxy) in
                    let jar: CGRect = Self.jarRect(showcase, in: geo)
                    HeroCutInStage(showcase: showcase, size: jar.size)
                        .frame(width: jar.width, height: jar.height)
                        .position(x: jar.midX, y: jar.midY)
                }
                .id(showcase.id)
                .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.3), value: showcase?.id)
        .allowsHitTesting(false)
    }

    /// The jar in this view's coordinates: from the SpriteKit view's window frame when known,
    /// else the jar's half of the screen (as JarCoachMark estimates it).
    private static func jarRect(_ showcase: HeroShowcase, in geo: GeometryProxy) -> CGRect {
        let mine: CGRect = geo.frame(in: .global)
        let bounds = CGRect(origin: .zero, size: geo.size)
        if let f = showcase.jarFrame, geo.size.width > 1 {
            // Global frames include any scaling of the whole screen (the debug canvas): undo it.
            let k: CGFloat = max(mine.width / geo.size.width, 0.01)
            let r = CGRect(x: (f.minX - mine.minX) / k, y: (f.minY - mine.minY) / k, width: f.width / k, height: f.height / k)
            if r.width > 40, r.height > 40, bounds.insetBy(dx: -8, dy: -8).contains(r) { return r }
        }
        let wide = geo.size.width > geo.size.height * 1.15
        return CGRect(x: 0, y: 0, width: wide ? geo.size.width / 2 - 18 : geo.size.width, height: geo.size.height)
    }
}

private struct HeroCutInStage: View {
    let showcase: HeroShowcase
    let size: CGSize
    @State private var shown = false
    @State private var titleShown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let w: CGFloat = size.width
        let h: CGFloat = size.height
        // The SpriteKit rays are centred 45% down the jar and its ribbon sits at 80%: the figure
        // goes on the rays' centre, the skill name above it.
        let side: CGFloat = max(60, min(w * 0.58, h * 0.4))
        let centreY: CGFloat = h * 0.45
        let titleSize: CGFloat = max(24, min(46, w * 0.12))
        // The title block (tag + name, about 1.7 × titleSize tall) ends just above the figure's frame.
        let titleY: CGFloat = max(titleSize * 0.9, centreY - side / 2 - titleSize * 0.95)
        let corner: CGFloat = min(w, h) * 0.07
        let deep: Color = showcase.color.mix(with: Theme.ink, by: 0.4)
        ZStack {
            // No rays here: the SpriteKit cut-in below draws them, under its ribbon and skill line.
            Color.black.opacity(shown ? 0.16 : 0)
            Character3DView(showcase.character, interactive: false, autoSpin: false, celebrate: true)
                .frame(width: side, height: side)
                .scaleEffect(shown || reduceMotion ? 1 : 0.35)
                .offset(y: shown || reduceMotion ? 0 : -h * 0.1)
                .opacity(shown ? 1 : 0)
                .position(x: w / 2, y: centreY)
            VStack(spacing: 2) {
                Text(showcase.caller ?? "主角技能")
                    .font(.system(size: max(11, titleSize * 0.32), weight: .heavy, design: .rounded))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10).padding(.vertical, 3)
                    .background(Capsule().fill(showcase.callerColor ?? deep))
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.7), lineWidth: 1.5))
                HStack(spacing: 6) {
                    Image(systemName: "sparkle").font(.system(size: titleSize * 0.42, weight: .black))
                    Text(showcase.skillTitle)
                        .font(.system(size: titleSize, weight: .black, design: .rounded))
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    Image(systemName: "sparkle").font(.system(size: titleSize * 0.42, weight: .black))
                }
                .foregroundStyle(.white)
                .modifier(ShapeOutline(color: deep, width: max(1.5, titleSize * 0.05)))
                .shadow(color: .black.opacity(0.3), radius: 5, x: 0, y: 3)
            }
            .frame(maxWidth: w - 24)
            .scaleEffect(titleShown || reduceMotion ? 1 : 0.4)
            .opacity(titleShown ? 1 : 0)
            .position(x: w / 2, y: titleY)
        }
        .frame(width: w, height: h)
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("\(showcase.character.name) 登场，技能\(showcase.skillTitle)"))
        .onAppear {
            withAnimation(.spring(response: 0.42, dampingFraction: 0.62)) { shown = true }
            withAnimation(.spring(response: 0.38, dampingFraction: 0.5).delay(0.16)) { titleShown = true }
        }
    }
}

/// Slot for "新角色收录！" cards. They drop in at the top of the screen over the HUD (never over
/// the jar); in the wide layout over the top of the side column, below a skill banner if one is up.
struct DiscoveryLayer: View {
    let discovery: Discovery?
    var toastVisible = false

    var body: some View {
        GeometryReader { (geo: GeometryProxy) in
            let wide = geo.size.width > geo.size.height * 1.15
            VStack(spacing: 0) {
                if let d = discovery {
                    DiscoveryCard(discovery: d)
                        .id(d.id)
                        .transition(.asymmetric(insertion: .move(edge: .top).combined(with: .opacity),
                                                removal: .scale(scale: 0.9).combined(with: .opacity)))
                }
                Spacer(minLength: 0)
            }
            .padding(.top, wide ? (toastVisible ? 86 : 16) : 4)
            .frame(width: wide ? geo.size.width / 2 - 18 : geo.size.width, height: geo.size.height, alignment: .top)
            .offset(x: wide ? geo.size.width / 2 + 18 : 0)
            .animation(.spring(response: 0.45, dampingFraction: 0.72), value: discovery?.id)
            .animation(.easeInOut(duration: 0.25), value: toastVisible)
        }
        .allowsHitTesting(false)
    }
}

/// "新角色收录！" + the character's name and its 3D figure, which hops as it arrives.
private struct DiscoveryCard: View {
    let discovery: Discovery

    var body: some View {
        let info = discovery.character
        let tint = Theme.setColor(info.set)
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        HStack(spacing: 8) {
            Character3DView(info, interactive: false, autoSpin: true, celebrate: true)
                .frame(width: 88, height: 88)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 3) {
                    Image(systemName: "sparkles").font(.system(size: 11, weight: .black))
                    Text("新角色收录！").font(.system(size: 12, weight: .heavy, design: .rounded))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(Capsule().fill(tint.mix(with: Theme.ink, by: 0.2)))
                Text(info.name)
                    .font(.system(size: 22, weight: .black, design: .rounded))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Text(discovery.captured ? "从对手那里抢来的 · \(info.tier) 级"
                                        : "\(Theme.setShortName(info.set)) · \(info.tier) 级 · 已加入图鉴")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.ink.opacity(0.65))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, 4).padding(.trailing, 14).padding(.vertical, 2)
        .background {
            ConfettiView(colors: Theme.celebrationColors(info.set), count: 28, duration: 1.8)
                .clipShape(shape)
        }
        .glassEffect(.regular.tint(tint.opacity(0.22)), in: .rect(cornerRadius: 24))
        .shineOnce(shape, delay: 0.35)
        .background {
            // Coloured glow behind the glass (a blurred sibling, not a shadow on the glass).
            shape.fill(tint.opacity(0.35)).blur(radius: 12).offset(y: 6)
        }
        .frame(maxWidth: 380)
        .padding(.horizontal, 12)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("新角色收录：\(info.name)")
    }
}

/// Pause / menu card: the player's crown as a 3D figure (drag to spin, tap to hop) on a glass
/// card with big buttons. Scrolls when the screen is too short to show it all.
struct GamePauseOverlay: View {
    var title: String = "暂停"
    var note: String? = nil
    var stats: String? = nil
    let crown: CharacterInfo?
    let tint: Color
    let resume: () -> Void
    var restart: (() -> Void)? = nil
    let leaveTitle: String
    let leave: () -> Void
    @State private var appeared = false

    var body: some View {
        ZStack {
            Color.black.opacity(0.32).ignoresSafeArea()
            GeometryReader { (geo: GeometryProxy) in
                // Room for the figure on short screens comes off the figure first.
                let figure: CGFloat = min(150, max(0, geo.size.height - 330))
                ScrollView(.vertical, showsIndicators: false) {
                    card(figure: figure)
                        .frame(maxWidth: .infinity, minHeight: geo.size.height)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        }
    }

    private func card(figure: CGFloat) -> some View {
        VStack(spacing: 12) {
            if let crown, figure >= 70 {
                Character3DView(crown, interactive: true, autoSpin: true)
                    .frame(width: figure * 1.15, height: figure)
                    .scaleEffect(appeared ? 1 : 0.5)
                    .padding(.bottom, -6)
            }
            Text(title)
                .font(.system(size: 32, weight: .black, design: .rounded))
                .foregroundStyle(Theme.ink)
            if let stats {
                Text(stats)
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.ink.opacity(0.7))
                    .monospacedDigit()
            }
            if let note {
                Text(note)
                    .font(.system(size: 13, weight: .medium, design: .rounded))
                    .foregroundStyle(Theme.ink.opacity(0.7))
            }
            VStack(spacing: 10) {
                Button {
                    SoundEngine.shared.tap()
                    resume()
                } label: {
                    Label("继续", systemImage: "play.fill")
                        .font(.system(size: 19, weight: .heavy, design: .rounded))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                }
                .buttonStyle(ChunkyButtonStyle(tint: tint.mix(with: Theme.accent, by: 0.25), cornerRadius: 20, depth: 4))
                .appearStagger(index: 1)
                if let restart {
                    Button {
                        SoundEngine.shared.tap()
                        restart()
                    } label: {
                        Label("重新开始", systemImage: "arrow.counterclockwise")
                            .font(.system(size: 17, weight: .bold, design: .rounded))
                            .foregroundStyle(Theme.ink)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.glass)
                    .controlSize(.large)
                    .appearStagger(index: 2)
                }
                Button {
                    SoundEngine.shared.tap()
                    leave()
                } label: {
                    Label(leaveTitle, systemImage: "house.fill")
                        .font(.system(size: 17, weight: .bold, design: .rounded))
                        .foregroundStyle(Theme.ink)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.glass)
                .controlSize(.large)
                .appearStagger(index: restart == nil ? 2 : 3)
            }
            .padding(.top, 4)
        }
        .padding(24)
        .frame(maxWidth: 320)
        .glassEffect(.regular.tint(Theme.cream.opacity(0.82)), in: .rect(cornerRadius: 30))
        .background {
            RoundedRectangle(cornerRadius: 30, style: .continuous)
                .fill(tint.opacity(0.3))
                .blur(radius: 18)
                .offset(y: 8)
        }
        .padding(24)
        .scaleEffect(appeared ? 1 : 0.86)
        .opacity(appeared ? 1 : 0)
        .onAppear { withAnimation(.spring(response: 0.4, dampingFraction: 0.68)) { appeared = true } }
    }
}
