import MergeCore
import SwiftUI

/// The in-game motion vocabulary: the menus' own curves (Theme.Motion), plus `land` and `digits`
/// for the game. Springs with follow-through for things that pop, critically damped springs for
/// any scale change on a character (so it is never drawn above 100%), and short eases for things
/// that leave.
enum GameMotion {
    /// Small state changes: chips, highlights, a colour flip that also moves.
    static let snappy: Animation = Theme.Motion.snappy
    /// Things that pop: digits, tags, icons, text banners. Never on a character's scale.
    static let bouncy: Animation = Theme.Motion.bouncy
    /// Entrances and big surfaces (cards, panels).
    static let gentle: Animation = Theme.Motion.gentle
    /// Scale changes on characters and on cards that hold them: no overshoot at all.
    static let settle: Animation = Theme.Motion.settle
    /// A character arriving: its position follows through a little (offset only, never scale).
    static let land: Animation = .spring(response: 0.45, dampingFraction: 0.68)
    /// Digits rolling to a new value.
    static let digits: Animation = .spring(response: 0.32, dampingFraction: 0.9)
    /// Colour, wash and opacity changes.
    static let fade: Animation = Theme.Motion.fade
    /// Fading something in as it arrives.
    static let fadeIn: Animation = Theme.Motion.fadeIn
    /// Something leaving ahead of what replaces it.
    static let exit: Animation = Theme.Motion.exit
}

struct SoloGameView: View {
    let set: String
    var daily = false
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var controller: SoloController?
    @State private var showPause = false
    /// The result card comes up a beat after the run ends, so the last moment in the jar lands first.
    @State private var showResult = false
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
                    // The banner steps down below a discovery card, and back up, smoothly.
                    .animation(GameMotion.gentle, value: c.discovery == nil)
                }
                GameCoach(text: "按住屏幕左右拖动瞄准\n松手就投下去，一样的会合成!",
                          visible: !app.profile.seenSoloCoach && c.drops == 0 && !c.isOver && !showPause)
                HeroShowcaseLayer(showcase: c.heroShowcase)
                // Narrow layouts keep the next-piece box (top right) clear of the card.
                DiscoveryLayer(discovery: c.discovery, toastVisible: c.toast != nil, trailingRoom: 58)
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
            // The crown's figure appears for the hero entrance, the pause card and the result:
            // load it now, so it is ready the moment it is needed.
            if let crown = Catalog.shared.crown(of: set) { Character3DView.preload([crown]) }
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
        .task(id: controller?.isOver ?? false) {
            guard controller?.isOver == true else {
                showResult = false
                return
            }
            do { try await Task.sleep(for: .milliseconds(reduceMotion ? 150 : 600)) } catch { return }
            showResult = true
        }
    }

    private func openPause(_ c: SoloController) {
        c.paused = true
        withAnimation(GameMotion.fade) { showPause = true }
    }

    private func closePause() {
        withAnimation(GameMotion.fade) { showPause = false }
    }

    // MARK: HUD

    private func topBar(_ c: SoloController, showNext: Bool = true) -> some View {
        let record = max(c.best, c.score)
        let liveRecord = c.best > 0 && c.score > c.best
        return HStack(spacing: 10) {
            RoundIconButton(icon: "pause.fill", label: "暂停") { openPause(c) }
            VStack(alignment: .leading, spacing: 0) {
                HUDCaption(text: "分数")
                PoppingScore(value: c.score, size: 28)
            }
            .layoutPriority(1)
            .accessibilityElement(children: .combine)
            Spacer(minLength: 4)
            // Between two spacers: the chain chip comes and goes without moving anything else.
            if let combo = c.combo {
                ComboChip(combo: combo, compact: true)
                    .transition(.hudChip)
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 0) {
                HStack(spacing: 3) {
                    if liveRecord {
                        Image(systemName: "crown.fill").font(.system(size: 10, weight: .bold))
                            .transition(.scale(scale: 0.3).combined(with: .opacity))
                    }
                    Text(liveRecord ? "新纪录!" : (daily ? "今日最高" : "最高"))
                        .font(.system(size: 11, weight: .heavy, design: .rounded))
                }
                .foregroundStyle(liveRecord ? Theme.gold : Theme.ink.opacity(0.6))
                // The moment the run passes the old best, the label pops once.
                .modifier(PopOnChange(trigger: liveRecord, amount: 0.2, anchor: .trailing))
                Text("\(record)")
                    .font(.system(size: 18, weight: .heavy, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(liveRecord ? Theme.gold.mix(with: Theme.ink, by: 0.25) : Theme.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .contentTransition(.numericText(value: Double(record)))
                    .animation(GameMotion.digits, value: record)
            }
            .animation(GameMotion.bouncy, value: liveRecord)
            .accessibilityElement(children: .combine)
            if showNext {
                VStack(spacing: 2) {
                    HUDCaption(text: "下一只", size: 10)
                    ZStack {
                        // A new one arrives after every drop, once the old one has faded out.
                        PieceView(tier: c.next, set: set, size: 40)
                            .id("\(c.drops)-\(c.next)")
                            .transition(.pieceSwap(scale: 0.5))
                    }
                    .frame(width: 40, height: 40)
                    .animation(GameMotion.settle, value: "\(c.drops)-\(c.next)")
                }
                .padding(6)
                .glassEffect(.regular, in: .rect(cornerRadius: 14))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("下一只：\(Catalog.shared.character(set: set, tier: c.next)?.name ?? "彩虹泡泡")")
            }
        }
        .foregroundStyle(Theme.ink)
        .padding(.top, 4)
        .animation(GameMotion.bouncy, value: c.combo == nil)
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
                    .transition(.mascot)
            }
        }
        .frame(width: height * 1.2, height: height)
        .animation(GameMotion.fade, value: visible)
    }

    /// Current and next piece side by side. After a drop the current one falls away, the next one
    /// slides over into its place and grows to full size, and a new next one pops in: the pieces
    /// read as moving along, and two characters are never drawn over each other.
    private func piecesPanel(_ c: SoloController, large: Bool = false) -> some View {
        let big: CGFloat = large ? 88 : 64
        let small: CGFloat = large ? 64 : 48
        let gap: CGFloat = large ? 30 : 20
        // Centre of the next slot, seen from the current one (the chevron is about 16 pt wide).
        let slotDistance: CGFloat = big / 2 + gap * 2 + 16 + small / 2
        return HStack(alignment: .bottom, spacing: gap) {
            VStack(spacing: 8) {
                ZStack {
                    // Reduce Motion: swapped in place (gone before the new one fades in), no slide.
                    PieceView(tier: c.current, set: set, size: big)
                        .id("\(c.drops)-\(c.current)")
                        .transition(reduceMotion ? AnyTransition.pieceSwap(scale: 1)
                                                 : AnyTransition.pieceAdvance(fromX: slotDistance, scale: small / big))
                }
                .frame(width: big, height: big)
                Text("当前").font(.system(size: 13, weight: .bold, design: .rounded)).opacity(0.6)
            }
            Image(systemName: "chevron.left.2")
                .font(.system(size: 14, weight: .heavy))
                .opacity(0.3)
                .frame(width: 16)
                .padding(.bottom, 34)
                .accessibilityHidden(true)
            VStack(spacing: 8) {
                ZStack {
                    // Arrives once the advancing piece has slid clear of this slot.
                    PieceView(tier: c.next, set: set, size: small)
                        .id("\(c.drops)-\(c.next)")
                        .transition(.pieceSwap(scale: 0.5, delay: reduceMotion ? 0.09 : 0.2))
                }
                .frame(width: small, height: small)
                Text("下一只").font(.system(size: 13, weight: .bold, design: .rounded)).opacity(0.6)
            }
        }
        .animation(GameMotion.settle, value: "\(c.drops)-\(c.current)-\(c.next)")
        .foregroundStyle(Theme.ink)
        .padding(.horizontal, 14)
        .padding(.top, 20)
        .padding(.bottom, 14)
        .frame(maxWidth: large ? .infinity : nil)
        .glassEffect(.regular, in: .rect(cornerRadius: 22))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("当前：\(Catalog.shared.character(set: set, tier: c.current)?.name ?? "彩虹泡泡")，下一只：\(Catalog.shared.character(set: set, tier: c.next)?.name ?? "彩虹泡泡")")
    }

    // MARK: Overlays

    private func resultLayer(_ c: SoloController) -> some View {
        let visible: Bool = showResult && c.isOver
        return ZStack {
            if visible {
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
        .animation(GameMotion.fade, value: visible)
    }

    private func pauseOverlay(_ c: SoloController) -> some View {
        GamePauseOverlay(title: "暂停",
                         stats: "分数 \(c.score) · \(daily ? "今日最高" : "最高") \(max(c.best, c.score))",
                         crown: Catalog.shared.crown(of: set),
                         tint: Theme.setColor(set),
                         resume: {
                             closePause()
                             c.paused = false
                         },
                         restart: {
                             closePause()
                             c.restart()
                             c.paused = false
                         },
                         leaveTitle: "返回菜单",
                         leave: { dismiss() })
    }
}

/// Small caption above a HUD number ("分数", "下一只").
private struct HUDCaption: View {
    let text: String
    var size: CGFloat = 11

    var body: some View {
        Text(text)
            .font(.system(size: size, weight: .bold, design: .rounded))
            .foregroundStyle(Theme.ink.opacity(0.6))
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
                            .transition(.mascot)
                    }
                }
                .frame(width: 108)
                .frame(minHeight: 0, maxHeight: 120)
                .animation(GameMotion.fade, value: mascot)
            }
            // Beside the jar the column is centred: keep the hint's space so the column never jumps.
            if c.danger > 0 || c.shieldSeconds > 0 || stretch {
                statusChip(c)
            }
            if !vertical && !stretch { Spacer() }
            heroButton(c, full: full, crown: crown)
        }
        .padding(.bottom, 4)
        .animation(GameMotion.snappy, value: c.danger > 0)
        .animation(GameMotion.snappy, value: c.shieldSeconds > 0)
    }

    /// Fills with the hero meter; when full it lights up gold, the label turns into the call, a
    /// soft glow breathes around the button and the crown hops now and then (never scaled up).
    private func heroButton(_ c: SoloController, full: Bool, crown: CharacterInfo?) -> some View {
        Button { c.callHero() } label: {
            let inner = vertical ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 8))
            inner {
                CharacterBadge(info: crown, size: vertical ? 44 : 36)
                    .modifier(ReadyHop(active: full))
                VStack(alignment: vertical ? .center : .leading, spacing: 3) {
                    ZStack {
                        Text(full ? "呼叫\(crown?.name ?? "主角")!" : "主角能量")
                            .font(.system(size: stretch ? 15 : 13, weight: .heavy, design: .rounded))
                            .lineLimit(1).minimumScaleFactor(0.7)
                            .id(full)
                            .transition(.labelFlip)
                    }
                    // No shimmer of its own when full: the button's breathing glow says it, and
                    // one calm loop reads better than several at once.
                    MeterBar(value: Double(c.heroMeter) / Double(SoloGame.heroMax), color: Theme.gold,
                             height: stretch ? 8 : 6)
                        .frame(width: stretch ? nil : (vertical ? 76 : 90))
                }
            }
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, 12).padding(.vertical, stretch ? 12 : 8)
            .frame(maxWidth: stretch ? .infinity : nil)
            .glassEffect(full ? .regular.tint(Color(hex: 0xFFD23F).opacity(0.5)).interactive() : .regular,
                         in: .rect(cornerRadius: 20))
            .modifier(ReadyGlow(active: full, cornerRadius: 20))
            .animation(GameMotion.snappy, value: full)
        }
        .buttonStyle(PressableStyle())
        .disabled(!full)
        .accessibilityLabel(full ? "呼叫主角" : "主角能量 \(c.heroMeter) / \(SoloGame.heroMax)")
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
                MeterBar(value: c.danger, color: .white, height: 5)
                    .frame(width: compact ? 70 : 54)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(Capsule().fill(Color(hex: 0xF0414F)))
            .shadow(color: Color(hex: 0xF0414F).opacity(0.45), radius: 6, y: 2)
            // One steady pulse (the haptic heartbeat beats along with the danger).
            .modifier(Throb(amount: 0.05, period: 0.5))
            .transition(.scale(scale: 0.6).combined(with: .opacity))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("危险！快合成腾出空间")
        } else if c.shieldSeconds > 0 {
            Label("护盾 \(c.shieldSeconds) 秒", systemImage: "shield.fill")
                .font(.system(size: 13, weight: .heavy, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .contentTransition(.numericText(countsDown: true))
                .animation(GameMotion.digits, value: c.shieldSeconds)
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
    /// new one arrives (after `delay`), so two characters are never drawn over each other. The new
    /// one drops in a few points and grows from `scale` on a critically damped spring (never above
    /// 100%).
    static func pieceSwap(scale from: CGFloat, delay: Double = 0.09) -> AnyTransition {
        let insertion: AnyTransition = AnyTransition.scale(scale: from, anchor: .bottom)
            .combined(with: AnyTransition.offset(y: -6))
            .combined(with: AnyTransition.opacity)
            .animation(Animation.spring(response: 0.34, dampingFraction: 1).delay(max(delay, 0.09)))
        let removal: AnyTransition = AnyTransition.opacity.animation(Animation.easeOut(duration: 0.08))
        return AnyTransition.asymmetric(insertion: insertion, removal: removal)
    }

    /// The current-piece slot after a drop: the old piece falls away (down, quickly) and the piece
    /// that was next slides over from its slot, `fromX` to the right, growing from `from` to full
    /// size (critically damped) just after the old one has gone.
    static func pieceAdvance(fromX dx: CGFloat, scale from: CGFloat) -> AnyTransition {
        let insertion: AnyTransition = AnyTransition.offset(x: dx)
            .combined(with: AnyTransition.scale(scale: from, anchor: .bottom))
            .combined(with: AnyTransition.opacity)
            .animation(Animation.spring(response: 0.38, dampingFraction: 1).delay(0.06))
        let removal: AnyTransition = AnyTransition.offset(y: 12)
            .combined(with: AnyTransition.scale(scale: 0.8, anchor: .bottom))
            .combined(with: AnyTransition.opacity)
            .animation(Animation.easeIn(duration: 0.12))
        return AnyTransition.asymmetric(insertion: insertion, removal: removal)
    }

    /// A HUD chip (chain count): pops in with a little overshoot, leaves quickly.
    static var hudChip: AnyTransition {
        AnyTransition.asymmetric(
            insertion: AnyTransition.scale(scale: 0.5).combined(with: AnyTransition.opacity).animation(GameMotion.bouncy),
            removal: AnyTransition.scale(scale: 0.85).combined(with: AnyTransition.opacity).animation(GameMotion.exit))
    }

    /// A short label changing in place: the old text lifts away quickly, then the new one rises
    /// into place, so the two are never readable on top of each other.
    static var labelFlip: AnyTransition {
        AnyTransition.asymmetric(
            insertion: AnyTransition.offset(y: 7).combined(with: AnyTransition.opacity)
                .animation(GameMotion.snappy.delay(0.12)),
            removal: AnyTransition.offset(y: -7).combined(with: AnyTransition.opacity).animation(GameMotion.exit))
    }

    /// The in-game 3D mascot coming back after it gave way: fades in while growing from 92%
    /// (never above 100%); leaves with a plain fade.
    static var mascot: AnyTransition {
        AnyTransition.asymmetric(insertion: AnyTransition.scale(scale: 0.92, anchor: .bottom).combined(with: AnyTransition.opacity),
                                 removal: AnyTransition.opacity)
    }

    /// The "新角色收录！" card: drops in from above with a little follow-through in its position
    /// (the card holds a character, so it never scales); leaves by lifting away and fading.
    static var discoveryCard: AnyTransition {
        AnyTransition.asymmetric(
            insertion: AnyTransition.offset(y: -110).combined(with: AnyTransition.opacity).animation(GameMotion.land),
            removal: AnyTransition.offset(y: -18).combined(with: AnyTransition.opacity).animation(Animation.easeIn(duration: 0.22)))
    }
}

/// A HUD score: the digits roll to the new value and the number pops when it grows (bigger gains
/// pop more; a gain during a pop only makes it bigger, so a chain reads as one swell). Big gains
/// warm the number toward `flash` for a moment.
struct PoppingScore: View {
    let value: Int
    var size: CGFloat
    var color: Color = Theme.ink
    var anchor: UnitPoint = .leading
    /// Colour a big gain (128+) flashes toward; nil: no flash.
    var flash: Color? = Theme.gold
    @State private var pops = 0
    @State private var up = false
    @State private var strength: CGFloat = 0.08
    @State private var warm = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shown: Color = warm ? color.mix(with: flash ?? color, by: 0.55) : color
        Text("\(value)")
            .font(.system(size: size, weight: .black, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(shown)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .contentTransition(.numericText(value: Double(value)))
            .animation(GameMotion.digits, value: value)
            .scaleEffect(up ? 1 + strength : 1, anchor: anchor)
            .onChange(of: value) { old, new in
                guard new > old, !reduceMotion else { return }
                let gain = CGFloat(new - old)
                let target: CGFloat = min(0.06 + gain.squareRoot() / 110, 0.24)
                withAnimation(.spring(response: 0.13, dampingFraction: 0.7)) {
                    strength = up ? max(strength, target) : target
                    up = true
                }
                if flash != nil && gain >= 128 {
                    withAnimation(.easeOut(duration: 0.12)) { warm = true }
                }
                pops += 1
            }
            .task(id: pops) {
                guard pops > 0 else { return }
                // A newer pop cancels this one; only a full wait lets the number settle.
                do { try await Task.sleep(for: .milliseconds(130)) } catch { return }
                withAnimation(.spring(response: 0.42, dampingFraction: 0.55)) { up = false }
                if warm {
                    withAnimation(.easeInOut(duration: 0.5)) { warm = false }
                }
            }
    }
}

/// Pops the view (springs up, then settles) each time `trigger` changes. For text, chips and
/// icons only: never on a character (use `ReadyHop` there).
struct PopOnChange<Trigger: Equatable>: ViewModifier {
    let trigger: Trigger
    var amount: CGFloat = 0.18
    var anchor: UnitPoint = .center
    @State private var up = false
    @State private var pops = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .scaleEffect(up ? 1 + amount : 1, anchor: anchor)
            .onChange(of: trigger) { _, _ in
                guard !reduceMotion else { return }
                withAnimation(.spring(response: 0.14, dampingFraction: 0.6)) { up = true }
                pops += 1
            }
            .task(id: pops) {
                guard pops > 0 else { return }
                do { try await Task.sleep(for: .milliseconds(140)) } catch { return }
                withAnimation(.spring(response: 0.36, dampingFraction: 0.55)) { up = false }
            }
    }
}

/// Gently pulses the view's scale: `times` pulses after `delay`, or for as long as the view is on
/// screen when `times` is nil (a live alarm such as the danger chip). Each pulse is its own
/// animation, so nothing else on the view picks up a repeating curve. Reduce Motion: still.
struct Throb: ViewModifier {
    var amount: CGFloat = 0.05
    var period: Double = 0.5
    var times: Int? = nil
    var delay: Double = 0
    @State private var on = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .scaleEffect(on ? 1 + amount : 1)
            .task {
                guard !reduceMotion else { return }
                if delay > 0 {
                    do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                }
                var left: Int = times ?? Int.max
                while left > 0 {
                    withAnimation(.easeInOut(duration: period)) { on = true }
                    do { try await Task.sleep(for: .seconds(period)) } catch { break }
                    withAnimation(.easeInOut(duration: period)) { on = false }
                    do { try await Task.sleep(for: .seconds(period)) } catch { break }
                    left -= 1
                }
            }
    }
}

/// While `active`, the view hops a few points on a calm cadence: a small dip (anticipation), a
/// quick rise, an eased fall and a little rebound, then a rest (about two seconds, then longer
/// after the first three hops). The first hop comes the moment it turns active. Offset only, so a
/// character is never drawn above its size. Reduce Motion: still.
struct ReadyHop: ViewModifier {
    let active: Bool
    var height: CGFloat = 7
    /// Seconds from one hop to the next.
    var period: Double = 2.8
    @State private var lift: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .offset(y: lift)
            .task(id: active && !reduceMotion) {
                if active && !reduceMotion {
                    // After the first few hops the rests get longer: still alive, never nagging.
                    var hops = 0
                    while await hopOnce() {
                        hops += 1
                        let rest: Double = hops < 3 ? period - 0.6 : period * 1.8 - 0.6
                        guard await Self.pause(rest) else { break }
                    }
                }
                if lift != 0 {
                    withAnimation(GameMotion.settle) { lift = 0 }
                }
            }
    }

    /// One hop (0.6 s). False if it was cut short.
    private func hopOnce() async -> Bool {
        withAnimation(.easeOut(duration: 0.09)) { lift = height * 0.2 }
        guard await Self.pause(0.09) else { return false }
        withAnimation(.easeOut(duration: 0.17)) { lift = -height }
        guard await Self.pause(0.17) else { return false }
        withAnimation(.easeIn(duration: 0.14)) { lift = 0 }
        guard await Self.pause(0.14) else { return false }
        withAnimation(.easeOut(duration: 0.1)) { lift = -height * 0.22 }
        guard await Self.pause(0.1) else { return false }
        withAnimation(.easeIn(duration: 0.1)) { lift = 0 }
        guard await Self.pause(0.1) else { return false }
        return true
    }

    private static func pause(_ seconds: Double) async -> Bool {
        do {
            try await Task.sleep(for: .seconds(max(seconds, 0)))
            return true
        } catch {
            return false
        }
    }
}

/// "3 连锁" chip in the HUD; pops (and its flame bounces) each time the chain grows.
struct ComboChip: View {
    let combo: ComboFlash
    /// Versus: whose chain it is ("我" / "对手").
    var who: String? = nil
    /// Smaller, for the crowded solo score row.
    var compact = false

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: "flame.fill")
                .font(.system(size: compact ? 11 : 12, weight: .black))
                .symbolEffect(.bounce, value: combo.chain)
            Text(who.map { (w: String) -> String in "\(w) \(combo.chain) 连锁" } ?? "\(combo.chain) 连锁")
                .font(.system(size: compact ? 13 : 14, weight: .black, design: .rounded))
                .monospacedDigit()
                .contentTransition(.numericText(value: Double(combo.chain)))
                .lineLimit(1)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, compact ? 8 : 10).padding(.vertical, compact ? 4 : 5)
        .background(Capsule().fill(combo.color))
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.45), lineWidth: 1))
        .shadow(color: combo.color.opacity(0.5), radius: 6, y: 2)
        .fixedSize()
        .modifier(PopOnChange(trigger: combo.chain, amount: 0.2))
        .animation(GameMotion.snappy, value: combo.chain)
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

/// Slow breathing (1.4 s in, 1.4 s out), so a button that stays ready for a while is not tiring.
private struct BreathingGlow: View {
    let cornerRadius: CGFloat
    @State private var bright = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(Theme.gold)
            .blur(radius: 10)
            .opacity(reduceMotion ? 0.55 : (bright ? 0.8 : 0.35))
            .task {
                guard !reduceMotion else { return }
                while true {
                    withAnimation(.easeInOut(duration: 1.4)) { bright.toggle() }
                    do { try await Task.sleep(for: .seconds(1.4)) } catch { return }
                }
            }
    }
}

/// A first-time coach mark over the jar: fades in a beat after the game appears (not during the
/// screen's entrance) and fades out as soon as it is no longer needed.
struct GameCoach: View {
    let text: String
    let visible: Bool
    @State private var settled = false

    var body: some View {
        let shown: Bool = visible && settled
        ZStack {
            if shown {
                JarCoachMark(text: text)
            }
        }
        .animation(GameMotion.fade, value: shown)
        .allowsHitTesting(false)
        .task {
            do { try await Task.sleep(for: .milliseconds(700)) } catch { return }
            settled = true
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
        // Fades with the SpriteKit shade (0.3 s), so the figure never floats over the live jar.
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

/// The entrance in beats: the figure rises in from below (it grows to full size without
/// overshooting, while its position follows through), the skill name pops in above it, the
/// figure hops with a full turn, and just before the layer fades the title lifts away first and
/// the figure steps back a touch, so the exit reads as one gesture with the SpriteKit shade.
private struct HeroCutInStage: View {
    let showcase: HeroShowcase
    let size: CGSize
    @State private var shown = false
    @State private var titleShown = false
    @State private var leaving = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let w: CGFloat = size.width
        let h: CGFloat = size.height
        let calm: Bool = reduceMotion
        // The SpriteKit rays are centred 45% down the jar and its ribbon sits at 80%: the figure
        // goes on the rays' centre, the skill name above it.
        let side: CGFloat = max(60, min(w * 0.58, h * 0.4))
        let centreY: CGFloat = h * 0.45
        let titleSize: CGFloat = max(24, min(46, w * 0.12))
        // The title block (tag + name, about 1.7 × titleSize tall) ends just above the figure's frame.
        let titleY: CGFloat = max(titleSize * 0.9, centreY - side / 2 - titleSize * 0.95)
        let corner: CGFloat = min(w, h) * 0.07
        let deep: Color = showcase.color.mix(with: Theme.ink, by: 0.4)
        let figureScale: CGFloat = calm ? 1 : (leaving ? 0.94 : (shown ? 1 : 0.55))
        ZStack {
            // No rays here: the SpriteKit cut-in below draws them, under its ribbon and skill line.
            Color.black.opacity(shown ? 0.16 : 0)
                .animation(.easeOut(duration: 0.2), value: shown)
            // Hops as soon as the picture has given way to the figure, so it lands before the exit.
            Character3DView(showcase.character, interactive: false, autoSpin: false, celebrate: true,
                            celebrateDelay: 0.25)
                .frame(width: side, height: side)
                .scaleEffect(figureScale, anchor: .bottom)
                .animation(leaving ? GameMotion.exit : GameMotion.settle, value: figureScale)
                .offset(y: shown || calm ? 0 : h * 0.12)
                .animation(GameMotion.land, value: shown)
                .opacity(shown ? 1 : 0)
                .animation(.easeOut(duration: 0.18), value: shown)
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
            .scaleEffect(titleShown || calm ? 1 : 0.4)
            .animation(GameMotion.bouncy, value: titleShown)
            .offset(y: leaving && !calm ? -12 : 0)
            .opacity(titleShown && !leaving ? 1 : 0)
            .animation(leaving ? GameMotion.exit : GameMotion.fadeIn, value: titleShown && !leaving)
            .animation(GameMotion.exit, value: leaving)
            .position(x: w / 2, y: titleY)
        }
        .frame(width: w, height: h)
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("\(showcase.character.name) 登场，技能\(showcase.skillTitle)"))
        .task {
            // Each property has its own curve (see the modifiers above), so no withAnimation here.
            shown = true
            do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
            titleShown = true
            // The layer starts to fade at HeroShowcase.duration: leave 0.2 s before that.
            let hold: Double = max(0.2, HeroShowcase.duration - 0.15 - 0.2)
            do { try await Task.sleep(for: .seconds(hold)) } catch { return }
            leaving = true
        }
    }
}

/// Slot for "新角色收录！" cards. They drop in at the top of the screen over the HUD (never over
/// the jar); in the wide layout over the top of the side column, below a skill banner if one is up.
struct DiscoveryLayer: View {
    let discovery: Discovery?
    var toastVisible = false
    /// Room kept free at the trailing edge in the narrow layouts (solo: the next-piece box).
    var trailingRoom: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { (geo: GeometryProxy) in
            let wide = geo.size.width > geo.size.height * 1.15
            VStack(spacing: 0) {
                if let d = discovery {
                    DiscoveryCard(discovery: d)
                        .id(d.id)
                        .transition(reduceMotion ? AnyTransition.opacity : AnyTransition.discoveryCard)
                }
                Spacer(minLength: 0)
            }
            .padding(.top, wide ? (toastVisible ? 86 : 16) : 4)
            .padding(.trailing, wide ? 0 : trailingRoom)
            .frame(width: wide ? geo.size.width / 2 - 18 : geo.size.width, height: geo.size.height, alignment: .top)
            .offset(x: wide ? geo.size.width / 2 + 18 : 0)
            .animation(GameMotion.gentle, value: discovery?.id)
            .animation(GameMotion.fade, value: toastVisible)
        }
        .allowsHitTesting(false)
    }
}

/// "新角色收录！" + the character's name and its 3D figure. In beats: the card drops in, the tag
/// pops, the name and line slide in, then (once the card has landed) a burst of confetti, the
/// figure's hop and a shine across the glass.
private struct DiscoveryCard: View {
    let discovery: Discovery
    @State private var tagIn = false
    @State private var textIn = false
    @State private var burst = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let info = discovery.character
        let tint = Theme.setColor(info.set)
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        let calm: Bool = reduceMotion
        HStack(spacing: 8) {
            Character3DView(info, interactive: false, autoSpin: true, celebrate: true, celebrateDelay: 0.3)
                .frame(width: 88, height: 88)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 3) {
                    Image(systemName: "sparkles").font(.system(size: 11, weight: .black))
                    Text("新角色收录！").font(.system(size: 12, weight: .heavy, design: .rounded))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(Capsule().fill(tint.mix(with: Theme.ink, by: 0.2)))
                .scaleEffect(tagIn || calm ? 1 : 0.6, anchor: .leading)
                .animation(GameMotion.bouncy, value: tagIn)
                .opacity(tagIn ? 1 : 0)
                .animation(GameMotion.fadeIn, value: tagIn)
                VStack(alignment: .leading, spacing: 3) {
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
                .offset(x: textIn || calm ? 0 : 14)
                .animation(GameMotion.gentle, value: textIn)
                .opacity(textIn ? 1 : 0)
                .animation(GameMotion.fadeIn, value: textIn)
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, 4).padding(.trailing, 14).padding(.vertical, 2)
        .background {
            if burst {
                ConfettiView(colors: Theme.celebrationColors(info.set), count: 28, duration: 1.8)
                    .clipShape(shape)
            }
        }
        .glassEffect(.regular.tint(tint.opacity(0.22)), in: .rect(cornerRadius: 24))
        .shineOnce(shape, delay: 0.55)
        .background {
            // Coloured glow behind the glass (a blurred sibling, not a shadow on the glass).
            shape.fill(tint.opacity(0.35)).blur(radius: 12).offset(y: 6)
        }
        .frame(maxWidth: 380)
        .padding(.horizontal, 12)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("新角色收录：\(info.name)")
        .task {
            do { try await Task.sleep(for: .milliseconds(160)) } catch { return }
            tagIn = true
            do { try await Task.sleep(for: .milliseconds(80)) } catch { return }
            textIn = true
            do { try await Task.sleep(for: .milliseconds(140)) } catch { return }
            burst = true
        }
    }
}

/// Pause / menu card: the player's crown as a 3D figure (drag to spin, tap to hop) on a glass
/// card with big buttons. Scrolls when the screen is too short to show it all.
/// Opening: the card rises and settles (never above full size), the figure lands a beat later and
/// the buttons cascade in. Closing with 继续 or 重新开始: the card drops away first, then the
/// shade fades and the game resumes, so the jar is in view before it moves again.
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

    private enum Closing: Equatable {
        case resume
        case restart
    }

    @State private var appeared = false
    /// Set by 继续 / 重新开始: the card leaves, then the action runs.
    @State private var closing: Closing? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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
        .onAppear { appeared = true }
        .task(id: closing) {
            guard let pending: Closing = closing else { return }
            if !reduceMotion {
                do { try await Task.sleep(for: .milliseconds(130)) } catch { return }
            }
            switch pending {
            case .resume: resume()
            case .restart: restart?()
            }
        }
    }

    private func close(_ how: Closing) {
        guard closing == nil else { return }
        SoundEngine.shared.tap()
        appeared = false
        closing = how
    }

    private func card(figure: CGFloat) -> some View {
        let calm: Bool = reduceMotion
        return VStack(spacing: 12) {
            if let crown, figure >= 70 {
                Character3DView(crown, interactive: true, autoSpin: true)
                    .frame(width: figure * 1.15, height: figure)
                    .scaleEffect(appeared || calm ? 1 : 0.7, anchor: .bottom)
                    .animation(appeared ? GameMotion.settle.delay(0.06) : GameMotion.exit, value: appeared)
                    .offset(y: appeared || calm ? 0 : 14)
                    .animation(appeared ? GameMotion.land.delay(0.06) : GameMotion.exit, value: appeared)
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
                    close(.resume)
                } label: {
                    Label("继续", systemImage: "play.fill")
                        .font(.system(size: 19, weight: .heavy, design: .rounded))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                }
                .buttonStyle(ChunkyButtonStyle(tint: tint.mix(with: Theme.accent, by: 0.25), cornerRadius: 20, depth: 4))
                .appearStagger(index: 1)
                if restart != nil {
                    Button {
                        close(.restart)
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
        .scaleEffect(appeared || calm ? 1 : 0.92)
        .animation(appeared ? GameMotion.settle : GameMotion.exit, value: appeared)
        .offset(y: appeared || calm ? 0 : 18)
        .animation(appeared ? GameMotion.gentle : GameMotion.exit, value: appeared)
        .opacity(appeared ? 1 : 0)
        .animation(appeared ? GameMotion.fadeIn : GameMotion.exit, value: appeared)
        .allowsHitTesting(closing == nil)
    }
}
