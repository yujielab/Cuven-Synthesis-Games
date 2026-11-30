import MergeCore
import SwiftUI

struct HomeView: View {
    /// Shared with RootView: the mode buttons and the album / settings tiles zoom into their screens.
    let zoom: Namespace.ID
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Collected characters the album has not shown yet (refreshed whenever home appears).
    @State private var unseen = 0
    /// The 3D lineup rises once, the first time home appears.
    @State private var crownsIn = false
    /// The rank meter fills from empty once the rank card has landed.
    @State private var meterIn = false
    /// Bumped once the entrance has settled: today's unplayed challenge gives one small nudge.
    @State private var dailyNudge = 0

    /// The entrance, in order: title, subtitle, 3D lineup, rank card, daily card, the three mode
    /// buttons, then the tiles, one `Theme.Motion.stagger` apart (about half a second in all).
    /// Then the meter fills, the mode buttons shine top to bottom and the daily icon nudges.
    private enum Beat {
        static let title = 0
        static let subtitle = 1
        static let crowns = 2
        static let rank = 3
        static let daily = 4
        static let modes = 5
        static let tiles = 8
        /// The rank meter starts filling (ms after home appears).
        static let meterMs = 700
        /// The daily icon's nudge, after the meter (ms after the meter starts).
        static let nudgeMs = 650
        /// The mode buttons shine one after another, once all of them have landed.
        static func shine(_ i: Int) -> Double { 0.85 + Double(i) * 0.14 }
    }

    var body: some View {
        ZStack {
            PlayfulBackground()
            GeometryReader { geo in
                if geo.size.width > geo.size.height * 1.15 {
                    // Wide screens (iPhone Duo inner display, landscape): two columns,
                    // with a gap down the middle for the fold. Both columns enter together.
                    HStack(alignment: .center, spacing: 40) {
                        VStack(spacing: 12) {
                            header
                            // The left column does not scroll: let the figures shrink on short screens.
                            crowns(height: min(210, max(90, geo.size.height - 330)))
                            rankCard.appearStagger(index: Beat.rank)
                            dailyCard.appearStagger(index: Beat.daily)
                        }
                        .frame(maxWidth: 400)
                        VStack(spacing: 12) {
                            modeButtons(firstIndex: Beat.crowns)
                            smallButtons(firstIndex: Beat.modes)
                        }
                        .frame(maxWidth: 400)
                    }
                    .padding(.horizontal, 24)
                    .frame(width: geo.size.width, height: geo.size.height)
                } else {
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(spacing: 16) {
                            header
                            // Taller screens (iPhone Duo inner, portrait) get bigger figures.
                            crowns(height: max(140, min(230, geo.size.height - 628)))
                            rankCard.appearStagger(index: Beat.rank)
                            dailyCard.appearStagger(index: Beat.daily)
                            modeButtons(firstIndex: Beat.modes)
                            smallButtons(firstIndex: Beat.tiles)
                        }
                        .padding(.horizontal, 20)
                        .padding(.vertical, 16)
                        .frame(maxWidth: 560)
                        .frame(maxWidth: .infinity)
                    }
                }
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .onAppear {
            SoundEngine.shared.playMusic(set: app.profile.lastSet)
            let count = AlbumSeen.unseen(app.profile).count
            if count != unseen {
                // Back from the album: the "新" tag shrinks away (or a new one pops in).
                withAnimation(Theme.Motion.bouncy) { unseen = count }
            }
        }
        .task {
            // Runs each time home shows: the meter only fills the first time; the nudge repeats
            // on each return while today's challenge is still to play.
            do {
                try await Task.sleep(for: .milliseconds(Beat.meterMs))
                meterIn = true
                try await Task.sleep(for: .milliseconds(Beat.nudgeMs))
                if !reduceMotion { dailyNudge += 1 }
            } catch {}
        }
    }

    // MARK: Header and figures

    private var header: some View {
        VStack(spacing: 4) {
            Text("吉伊卡哇大合成")
                .font(.system(size: 38, weight: .black, design: .rounded))
                .foregroundStyle(Theme.titleGradient)
                .shadow(color: .white, radius: 0, x: 0, y: 3)
                .shadow(color: Color(hex: 0xFF7A59).opacity(0.22), radius: 10, x: 0, y: 6)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .appearStagger(index: Beat.title)
            Text("一样的就能合成 · 你回合的合成都归你")
                .font(.system(size: 14, weight: .semibold, design: .rounded))
                .foregroundStyle(Theme.ink.opacity(0.7))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .appearStagger(index: Beat.subtitle)
        }
        .padding(.top, 8)
    }

    /// The three crowns as one 3D lineup (B, A, C with A in the middle), side by side, never
    /// overlapping. Rises from below the first time home appears: the rise follows through a
    /// little, the growth (88% to 100%) never passes full size.
    private func crowns(height: CGFloat) -> some View {
        let lineup: [CharacterInfo] = ["B", "A", "C"].compactMap { (s: String) -> CharacterInfo? in
            Catalog.shared.crown(of: s)
        }
        let delay: Double = Theme.Motion.cascade(Beat.crowns)
        let still = crownsIn || reduceMotion
        return Character3DView(lineup, interactive: true, autoSpin: true)
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .scaleEffect(still ? 1 : 0.88, anchor: .bottom)
            .animation(Theme.Motion.settle.delay(delay), value: crownsIn)
            .offset(y: still ? 0 : 22)
            .animation(Theme.Motion.bouncy.delay(delay), value: crownsIn)
            .opacity(crownsIn ? 1 : 0)
            .animation((reduceMotion ? Theme.Motion.reduced : Theme.Motion.fadeIn).delay(delay), value: crownsIn)
            .onAppear {
                if !crownsIn { crownsIn = true }
            }
    }

    // MARK: Cards

    /// Both cards share one inner layout (14 pt padding, a 48 pt lead, 14 pt gap), so their
    /// icons and text columns line up.
    private var rankCard: some View {
        let xp = app.profile.xp
        return GlassCard(cornerRadius: 22) {
            HStack(spacing: 14) {
                Image(systemName: "leaf.fill")
                    .font(.system(size: 21, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 48, height: 48)
                    .background {
                        RoundedRectangle(cornerRadius: 15, style: .continuous)
                            .fill(LinearGradient(colors: [Color(hex: 0x86DB86), Color(hex: 0x45AE57)],
                                                 startPoint: .top, endPoint: .bottom))
                    }
                    .shadow(color: Theme.leaf.opacity(0.35), radius: 5, x: 0, y: 3)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Text(app.nickname)
                            .font(.system(size: 16, weight: .heavy, design: .rounded))
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Text(Rank.title(xp: xp))
                            .font(.system(size: 13, weight: .heavy, design: .rounded))
                            .foregroundStyle(Theme.success)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(Theme.leaf.opacity(0.16)))
                            .lineLimit(1)
                    }
                    MeterBar(value: meterIn ? Rank.progress(xp: xp) : 0, color: Theme.leaf, height: 9)
                    HStack(spacing: 4) {
                        Text("经验")
                        CountUpText(value: xp, font: .system(size: 12, weight: .heavy, design: .rounded),
                                    color: Theme.ink.opacity(0.8), duration: 0.9)
                        Text(Rank.toNext(xp: xp).map { "· 再获得 \($0) 经验升级" } ?? "· 已达到最高段位")
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(Theme.ink.opacity(0.6))
                }
            }
            .foregroundStyle(Theme.ink)
        }
    }

    private var dailyCard: some View {
        let day = Daily.dayKey()
        let set = Daily.set(day)
        let best = app.profile.dailyBest[day]
        let tint = Theme.setColor(set)
        let flame = Color(hex: 0xFF7A3D)
        return Button {
            SoundEngine.shared.tap()
            Haptics.shared.select()
            app.open(.solo(set: set, daily: true))
        } label: {
            HStack(spacing: 14) {
                CharacterBadge(info: Catalog.shared.crown(of: set), size: 48)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text("每日挑战").font(.system(size: 16, weight: .heavy, design: .rounded))
                        Text("\(Theme.setEmoji(set)) \(Theme.setShortName(set))")
                            .font(.system(size: 11, weight: .heavy, design: .rounded))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(tint.opacity(0.28)))
                            .lineLimit(1)
                    }
                    Text(best.map { "今日最高 \($0) 分" } ?? "今天还没挑战 · 全员同一副牌")
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .opacity(0.7)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                Spacer(minLength: 4)
                if best != nil && app.profile.dailyStreak > 0 {
                    HStack(spacing: 3) {
                        Image(systemName: "flame.fill")
                        Text("\(app.profile.dailyStreak) 天")
                    }
                    .font(.system(size: 12, weight: .heavy, design: .rounded))
                    .foregroundStyle(flame)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(flame.opacity(0.14)))
                }
                // Not played yet today: one bounce once home has settled (no endless pulsing).
                Image(systemName: best == nil ? "calendar.badge.exclamationmark" : "calendar.badge.checkmark")
                    .font(.system(size: 21, weight: .bold))
                    .foregroundStyle(best == nil ? Theme.accent : Theme.leaf)
                    .symbolEffect(.bounce, value: best == nil ? dailyNudge : 0)
                    .accessibilityHidden(true)
            }
            .foregroundStyle(Theme.ink)
            .padding(14)
            .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 22))
        }
        .buttonStyle(PressableStyle(scale: 0.97))
    }

    // MARK: Buttons

    private func modeButtons(firstIndex: Int) -> some View {
        VStack(spacing: 12) {
            BigButton(title: "联机对战", subtitle: "和好友轮流投放 · 抢对方的角色", icon: "person.2.fill",
                      tint: Color(hex: 0xFF7A59), shineDelay: Beat.shine(0)) { app.open(.setPicker(.online)) }
                .matchedTransitionSource(id: ZoomID.mode(.online), in: zoom)
                .appearStagger(index: firstIndex)
            BigButton(title: "人机对战", subtitle: "和电脑练习「合成占领」", icon: "cpu.fill",
                      tint: Color(hex: 0x8F7BEA), shineDelay: Beat.shine(1)) { app.open(.setPicker(.versusAI)) }
                .matchedTransitionSource(id: ZoomID.mode(.versusAI), in: zoom)
                .appearStagger(index: firstIndex + 1)
            BigButton(title: "单人经典", subtitle: "一直合成到罐子满为止", icon: "star.fill",
                      tint: Color(hex: 0x4CB6E8), shineDelay: Beat.shine(2)) { app.open(.setPicker(.solo)) }
                .matchedTransitionSource(id: ZoomID.mode(.solo), in: zoom)
                .appearStagger(index: firstIndex + 2)
        }
    }

    private func smallButtons(firstIndex: Int) -> some View {
        HStack(spacing: 12) {
            HomeTile(title: "图鉴", icon: "book.fill", tint: Color(hex: 0xF0679A),
                     badge: unseen > 0 ? "新 \(unseen)" : nil) { app.open(.album) }
                .matchedTransitionSource(id: ZoomID.album, in: zoom)
                .appearStagger(index: firstIndex)
            HomeTile(title: "玩法", icon: "questionmark.circle.fill", tint: Color(hex: 0x3FA9E0)) {
                app.showTutorial = true
            }
            .appearStagger(index: firstIndex + 1)
            HomeTile(title: "设置", icon: "gearshape.fill", tint: Theme.ink.opacity(0.85)) { app.open(.settings) }
                .matchedTransitionSource(id: ZoomID.settings, in: zoom)
                .appearStagger(index: firstIndex + 2)
        }
    }
}

/// Small glass tile on the home screen: a tinted symbol that bounces on tap, a title and an
/// optional corner tag (new album entries).
private struct HomeTile: View {
    let title: String
    let icon: String
    let tint: Color
    var badge: String? = nil
    let action: () -> Void
    @State private var taps = 0

    var body: some View {
        Button {
            SoundEngine.shared.tap()
            Haptics.shared.select()
            taps += 1
            action()
        } label: {
            VStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 21, weight: .bold))
                    .foregroundStyle(tint)
                    .symbolEffect(.bounce, value: taps)
                    .frame(height: 25)
                Text(title)
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.ink)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 18))
            .overlay(alignment: .topTrailing) {
                if let badge {
                    Text(badge)
                        .font(.system(size: 10, weight: .black, design: .rounded))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color(hex: 0xFF5F7E)))
                        .shadow(color: Color(hex: 0xFF5F7E).opacity(0.4), radius: 3, x: 0, y: 1)
                        .padding(6)
                        .transition(AnyTransition.scale(scale: 0.4, anchor: .topTrailing).combined(with: AnyTransition.opacity))
                }
            }
        }
        .buttonStyle(PressableStyle(scale: 0.94))
        .accessibilityLabel(badge.map { "\(title)，\($0)" } ?? title)
    }
}
