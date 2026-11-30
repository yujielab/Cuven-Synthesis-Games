import MergeCore
import SwiftUI

/// One stat row on the result card; its numbers count up when the row appears.
struct ResultLine {
    var label: String
    var value: Int
    /// Shown as "value : other" (a versus score).
    var other: Int? = nil
    var suffix: String = ""
    /// The headline stat: larger, in the card's colour.
    var emphasis = false
    /// A small gold tag after the label ("新纪录").
    var badge: String? = nil
    var valueColor: Color? = nil
    var otherColor: Color? = nil
}

/// End-of-game card: the crown as a 3D figure (light rays and confetti on a win or a record),
/// headline, counting stats, XP / rank and the newly collected characters as 3D figures.
///
/// It plays as one sequence, each beat landing before the next starts: the card rises, the hero
/// lands, the headline pops (confetti bursts with it on a win), the stat rows slide in one by one
/// and each counts up as it arrives, the XP bar fills (on a rank-up it fills to the top, the
/// "段位提升！" tag pops and the bar starts again for the new rank), the new characters arrive and
/// hop, and the buttons come last, about a second in. Tapping the card skips to the end. The
/// card's layout is fixed from the first frame, so nothing moves as the beats fill it in.
struct ResultCard: View {
    let headline: String
    let tint: Color
    var lines: [ResultLine]
    var report: GameReport?
    var hero: CharacterInfo?
    /// A win or a new record: confetti, light rays behind the hero, and the hero hops.
    var celebrate = false
    var primary: (String, () -> Void)
    var secondary: (String, () -> Void)
    var extra: String? = nil
    /// Colour of the primary button; defaults to the headline tint.
    var buttonTint: Color? = nil
    var primaryEnabled = true
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // The beats revealed so far.
    @State private var cardIn = false
    @State private var heroIn = false
    @State private var headlineIn = false
    @State private var confetti = false
    @State private var rowsShown = 0
    @State private var reportShown = false
    @State private var freshShown = false
    @State private var buttonsShown = false
    @State private var rankUpShown = false
    /// The XP bar's glow, for a moment after a rank-up (not for as long as the card is up).
    @State private var rankGlow = false
    /// XP bar fill once it has run (nil: still showing the value before this game).
    @State private var xpFill: Double? = nil
    /// Bumped when the bar starts over for a new rank: a fresh bar that starts empty.
    @State private var xpLap = 0
    @State private var skipped = false

    /// Centred when it fits; scrolls when it does not (iPhone landscape is only ~360 pt tall),
    /// so the buttons are always reachable.
    var body: some View {
        GeometryReader { (geo: GeometryProxy) in
            ScrollView(.vertical, showsIndicators: false) {
                card.frame(maxWidth: .infinity, minHeight: geo.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .overlay {
            if celebrate && confetti {
                ConfettiView(colors: Theme.celebrationColors() + [tint], count: 90, duration: 3)
                    .ignoresSafeArea()
            }
        }
        .task { await reveal() }
    }

    private var card: some View {
        let shape = RoundedRectangle(cornerRadius: 28, style: .continuous)
        let heroSide: CGFloat = 124
        let calm: Bool = reduceMotion
        return VStack(spacing: 14) {
            if let hero {
                Character3DView(hero, interactive: true, autoSpin: !celebrate, celebrate: celebrate, celebrateDelay: 0.25)
                    .frame(width: heroSide * 1.2, height: heroSide)
                    // Grows to full size without overshooting; its position follows through.
                    .scaleEffect(heroIn || calm ? 1 : 0.6, anchor: .bottom)
                    .animation(GameMotion.settle, value: heroIn)
                    .offset(y: heroIn || calm ? 0 : 18)
                    .animation(GameMotion.land, value: heroIn)
                    .opacity(heroIn ? 1 : 0)
                    .animation(GameMotion.fadeIn, value: heroIn)
                    .padding(.bottom, -4)
            }
            Text(headline)
                .font(.system(size: 34, weight: .black, design: .rounded))
                .foregroundStyle(tint)
                .shadow(color: tint.opacity(0.3), radius: 0, x: 0, y: 2)
                .scaleEffect(headlineIn || calm ? 1 : 0.4)
                .animation(GameMotion.bouncy, value: headlineIn)
                .opacity(headlineIn ? 1 : 0)
                .animation(GameMotion.fadeIn, value: headlineIn)
                .accessibilityAddTraits(.isHeader)
            VStack(spacing: 7) {
                ForEach(lines.indices, id: \.self) { (index: Int) in
                    row(lines[index], shown: rowsShown > index)
                }
            }
            .padding(.horizontal, 6)
            if let report {
                reportSection(report)
            }
            if let extra {
                Text(extra)
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.ink.opacity(0.7))
                    .multilineTextAlignment(.center)
                    .modifier(ResultBeat(shown: buttonsShown))
            }
            buttons
                .modifier(ResultBeat(shown: buttonsShown))
                .allowsHitTesting(buttonsShown)
        }
        .padding(22)
        .frame(maxWidth: 380)
        .background {
            ZStack(alignment: .top) {
                // The shadow sits on a plain shape, so the animated rays are not re-shadowed every frame.
                shape.fill(Theme.cream)
                    .shadow(color: .black.opacity(0.2), radius: 20, y: 8)
                ZStack(alignment: .top) {
                    if celebrate && hero != nil {
                        // Light rays centred on the hero, fading out down the card; they open with the headline.
                        RaysView(color: tint, rays: 18)
                            .frame(height: (22 + heroSide / 2) * 2)
                            .mask {
                                LinearGradient(colors: [Color.black, Color.black.opacity(0)], startPoint: .center, endPoint: .bottom)
                            }
                            .opacity(headlineIn ? 0.55 : 0)
                            .animation(.easeOut(duration: 0.6), value: headlineIn)
                    }
                    LinearGradient(colors: [tint.opacity(0.14), tint.opacity(0)], startPoint: .top, endPoint: .center)
                }
                .clipShape(shape)
            }
        }
        .overlay(shape.strokeBorder(tint.opacity(0.5), lineWidth: 3))
        .contentShape(shape)
        .onTapGesture { skipAhead() }
        .padding(24)
        .scaleEffect(cardIn || calm ? 1 : 0.94)
        .animation(GameMotion.settle, value: cardIn)
        .offset(y: cardIn || calm ? 0 : 36)
        .animation(GameMotion.gentle, value: cardIn)
        .opacity(cardIn ? 1 : 0)
        .animation(GameMotion.fadeIn, value: cardIn)
    }

    private func row(_ line: ResultLine, shown: Bool) -> some View {
        let size: CGFloat = line.emphasis ? 26 : 16
        let font = Font.system(size: size, weight: line.emphasis ? .black : .heavy, design: .rounded)
        let duration: Double = line.emphasis ? 1.0 : 0.6
        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(line.label)
                .font(.system(size: line.emphasis ? 16 : 15, weight: line.emphasis ? .bold : .regular, design: .rounded))
                .foregroundStyle(Theme.ink.opacity(0.7))
            if let badge = line.badge {
                Label(badge, systemImage: "crown.fill")
                    .font(.system(size: 11, weight: .heavy, design: .rounded))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .background(Capsule().fill(Theme.gold))
                    // Pops in once its row has landed, pulses twice, then rests.
                    .scaleEffect(shown || reduceMotion ? 1 : 0.5)
                    .opacity(shown ? 1 : 0)
                    .animation(GameMotion.bouncy.delay(0.25), value: shown)
                    .modifier(Throb(amount: 0.06, period: 0.45, times: 2, delay: 1.0))
            }
            Spacer(minLength: 8)
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                ResultCount(value: shown ? line.value : 0, widest: line.value, font: font,
                            color: line.valueColor ?? (line.emphasis ? tint : Theme.ink), duration: duration)
                if let other = line.other {
                    Text(" : ").font(font).foregroundStyle(Theme.ink.opacity(0.5))
                    ResultCount(value: shown ? other : 0, widest: other, font: font,
                                color: line.otherColor ?? Theme.ink, duration: duration)
                }
                if !line.suffix.isEmpty {
                    Text(line.suffix)
                        .font(.system(size: max(12, size * 0.8), weight: .bold, design: .rounded))
                        .foregroundStyle(Theme.ink.opacity(0.75))
                }
            }
        }
        .modifier(ResultBeat(shown: shown))
        .accessibilityElement(children: .combine)
    }

    private func reportSection(_ report: GameReport) -> some View {
        let xp = app.profile.xp
        let before = xp - report.xpGained
        // The bar starts where it stood before this game (in the old rank after a rank-up).
        let start = Rank.progress(xp: before)
        // On a rank-up the old rank's title stays until "段位提升！" pops, then changes with it.
        let shownXP: Int = rankUpShown || !report.rankUp ? xp : before
        let fresh = report.newCharacters
        let calm: Bool = reduceMotion
        return VStack(spacing: 10) {
            VStack(spacing: 6) {
                HStack(spacing: 4) {
                    Text("经验 +").font(.system(size: 14, weight: .bold, design: .rounded))
                    // Right after the "+": left-aligned in its reserved width.
                    ResultCount(value: reportShown ? report.xpGained : 0, widest: report.xpGained,
                                font: .system(size: 14, weight: .heavy, design: .rounded), color: Theme.ink,
                                duration: 0.6, alignment: .leading)
                    Spacer()
                    Text(Rank.title(xp: shownXP)).font(.system(size: 14, weight: .heavy, design: .rounded))
                        .foregroundStyle(Color(hex: 0x3E9B4F))
                        .contentTransition(.opacity)
                        .animation(GameMotion.fade, value: rankUpShown)
                }
                MeterBar(value: xpFill ?? start, color: Theme.leaf, height: 9, glowing: rankGlow)
                    .id(xpLap)
                if report.rankUp {
                    // Its space is kept from the start, so the card does not grow when it appears.
                    Label("段位提升！", systemImage: "star.fill")
                        .font(.system(size: 15, weight: .heavy, design: .rounded))
                        .foregroundStyle(Theme.gold)
                        .symbolEffect(.bounce, value: rankUpShown)
                        .scaleEffect(rankUpShown || calm ? 1 : 0.5)
                        .opacity(rankUpShown ? 1 : 0)
                        .animation(GameMotion.bouncy, value: rankUpShown)
                }
            }
            .foregroundStyle(Theme.ink)
            .modifier(ResultBeat(shown: reportShown))
            if !fresh.isEmpty {
                VStack(spacing: 4) {
                    Label("图鉴新收录 \(fresh.count) 只", systemImage: "sparkles")
                        .font(.system(size: 13, weight: .heavy, design: .rounded))
                        .foregroundStyle(Theme.ink.opacity(0.75))
                    // Up to three as 3D figures side by side (one view, spaced so they never touch).
                    // The figures are only made when the block arrives, so their hop is seen.
                    ZStack {
                        if freshShown {
                            Character3DView(Array(fresh.prefix(3)), interactive: true, autoSpin: true, celebrate: true,
                                            celebrateDelay: 0.2)
                                .transition(.opacity)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: fresh.count == 1 ? 96 : 104)
                    if fresh.count > 3 {
                        HStack(spacing: 6) {
                            ForEach(Array(fresh.dropFirst(3).prefix(7))) { (c: CharacterInfo) in
                                CharacterBadge(info: c, size: 32)
                            }
                            if fresh.count > 10 {
                                Text("+\(fresh.count - 10)")
                                    .font(.system(size: 12, weight: .heavy, design: .rounded))
                                    .foregroundStyle(Theme.ink.opacity(0.6))
                            }
                        }
                    }
                }
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.white.opacity(0.55)))
                .modifier(ResultBeat(shown: freshShown))
            }
        }
    }

    private var buttons: some View {
        HStack(spacing: 10) {
            Button {
                SoundEngine.shared.tap()
                secondary.1()
            } label: {
                Text(secondary.0).font(.system(size: 17, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity).padding(.vertical, 7)
            }
            .buttonStyle(.glass)
            .controlSize(.large)
            Button {
                SoundEngine.shared.tap()
                primary.1()
            } label: {
                Text(primary.0).font(.system(size: 17, weight: .heavy, design: .rounded))
                    .foregroundStyle(.white)
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .contentTransition(.opacity)
                    .frame(maxWidth: .infinity).padding(.vertical, 13)
            }
            .buttonStyle(ChunkyButtonStyle(tint: buttonTint ?? tint, cornerRadius: 20, depth: 4))
            // Disabled look (dimmed, desaturated) comes from the style itself.
            .disabled(!primaryEnabled)
            .animation(GameMotion.fade, value: primary.0)
        }
    }

    // MARK: Sequence

    /// Plays the beats in order. Each flag drives its own curves (see the modifiers), so nothing
    /// here is wrapped in an animation.
    private func reveal() async {
        cardIn = true
        guard await beat(0.08) else { return }
        heroIn = true
        guard await beat(0.12) else { return }
        headlineIn = true
        guard await beat(0.12) else { return }
        if celebrate { confetti = true }
        for index in lines.indices {
            rowsShown = index + 1
            guard await beat(0.09) else { return }
        }
        if let report {
            reportShown = true
            guard await beat(0.14) else { return }
            let now: Double = Rank.progress(xp: app.profile.xp)
            // A rank-up fills the old rank's bar to the top first (finished below).
            xpFill = report.rankUp && !reduceMotion ? 1 : now
            if report.rankUp && reduceMotion { rankUpShown = true }
            if !report.newCharacters.isEmpty {
                guard await beat(0.12) else { return }
                freshShown = true
            }
        }
        guard await beat(0.1) else { return }
        buttonsShown = true
        if let report, report.rankUp, !reduceMotion {
            guard await beat(0.35) else { return }
            rankUpShown = true
            rankGlow = true
            Haptics.shared.select()
            // A fresh, empty bar for the new rank, then it fills to where the player now stands.
            xpLap += 1
            xpFill = 0
            guard await beat(0.08) else { return }
            xpFill = Rank.progress(xp: app.profile.xp)
            guard await beat(1.6) else { return }
            rankGlow = false
        }
    }

    /// Waits between two beats; false once the sequence was skipped or the card went away.
    private func beat(_ seconds: Double) async -> Bool {
        guard !skipped else { return false }
        let wait: Double = reduceMotion ? min(seconds, 0.04) : seconds
        do { try await Task.sleep(for: .seconds(wait)) } catch { return false }
        return !skipped
    }

    /// A tap on the card: everything still to come appears at once.
    private func skipAhead() {
        guard !skipped, !(buttonsShown && (rankUpShown || report?.rankUp != true)) else { return }
        skipped = true
        cardIn = true
        heroIn = true
        headlineIn = true
        if celebrate { confetti = true }
        rowsShown = lines.count
        if let report {
            reportShown = true
            freshShown = true
            if report.rankUp && !rankUpShown { xpLap += 1 }
            xpFill = Rank.progress(xp: app.profile.xp)
            rankUpShown = report.rankUp
            rankGlow = false
        }
        buttonsShown = true
    }
}

/// A count-up number that holds its final width from the first frame, so nothing beside it moves
/// when it starts counting or while it counts.
private struct ResultCount: View {
    let value: Int
    /// The number the count ends on (its width is reserved).
    let widest: Int
    let font: Font
    let color: Color
    let duration: Double
    var alignment: Alignment = .trailing

    var body: some View {
        ZStack(alignment: alignment) {
            Text(verbatim: String(widest))
                .font(font)
                .monospacedDigit()
                .hidden()
            CountUpText(value: value, font: font, color: color, duration: duration)
        }
    }
}

/// A beat of the result card arriving: slides up a little and fades in (no scale: rows and blocks
/// hold characters and numbers that must stay crisp). Reduce Motion: a plain fade.
private struct ResultBeat: ViewModifier {
    let shown: Bool
    var lift: CGFloat = 12
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .offset(y: shown || reduceMotion ? 0 : lift)
            .animation(GameMotion.gentle, value: shown)
            .opacity(shown ? 1 : 0)
            .animation(GameMotion.fadeIn, value: shown)
    }
}
