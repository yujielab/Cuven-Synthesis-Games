import MergeCore
import SwiftUI

/// Which collected characters the player has already seen in the album (a list of ids in
/// UserDefaults), so characters collected since the album was last opened carry a "新" tag.
enum AlbumSeen {
    private static let key = "album.seen.v1"

    private static func stored() -> Set<Int>? {
        guard let list = UserDefaults.standard.array(forKey: key) as? [Int] else { return nil }
        return Set(list)
    }

    private static func save(_ ids: Set<Int>) {
        UserDefaults.standard.set(ids.sorted(), forKey: key)
    }

    private static func collected(_ profile: Profile) -> Set<Int> {
        let ids: [Int] = Catalog.shared.characters
            .filter { (c: CharacterInfo) -> Bool in profile.isUnlocked(c) }
            .map { (c: CharacterInfo) -> Int in c.id }
        return Set(ids)
    }

    /// The first launch with this feature: what is already collected counts as seen.
    static func baselineIfNeeded(_ profile: Profile) {
        if stored() == nil { save(collected(profile)) }
    }

    /// Collected but not yet seen in the album.
    static func unseen(_ profile: Profile) -> Set<Int> {
        let all = collected(profile)
        return all.subtracting(stored() ?? all)
    }

    /// Opening the album: returns the new arrivals and marks everything collected as seen.
    static func takeUnseen(_ profile: Profile) -> Set<Int> {
        let all = collected(profile)
        let seen = stored() ?? all
        save(seen.union(all))
        return all.subtracting(seen)
    }
}

/// Character album: everything you have made or captured, with skills.
struct AlbumView: View {
    @Environment(AppModel.self) private var app
    @State private var set = "A"
    @State private var detail: CharacterInfo?
    @State private var debugOpened = false
    /// Characters collected since the album was last opened (taken once, when it opens).
    @State private var fresh: Set<Int> = []
    @State private var tookFresh = false
    /// New arrivals get a small confetti burst once the album has zoomed open.
    @State private var celebrate = false
    /// After the first tab switch the grid cascades in straight away (no wait for the header).
    @State private var switchedSet = false
    @Namespace private var tabSpace

    var body: some View {
        ZStack {
            PlayfulBackground()
            // A soft wash in the chosen set's colour (a plain gradient, no shapes).
            LinearGradient(colors: [Theme.setColor(set).opacity(0.24), Theme.setColor(set).opacity(0)],
                           startPoint: .top, endPoint: .center)
                .ignoresSafeArea()
                .allowsHitTesting(false)
                .animation(Theme.Motion.fade, value: set)
            GeometryReader { geo in
                if geo.size.width > geo.size.height * 1.15 {
                    // Wide screens: overview on the left, the grid on the right, the fold between.
                    HStack(alignment: .top, spacing: 40) {
                        ScrollView(.vertical, showsIndicators: false) {
                            VStack(spacing: 14) {
                                header.appearStagger(index: 0)
                                setTabs.appearStagger(index: 1)
                                statsCard.appearStagger(index: 2)
                            }
                            .padding(.vertical, 16)
                        }
                        .frame(maxWidth: 400)
                        ScrollView(.vertical, showsIndicators: false) {
                            grid(columns: 3, firstIndex: 1)
                                .padding(.vertical, 16)
                        }
                        .frame(maxWidth: 400)
                    }
                    .padding(.horizontal, 24)
                    .frame(width: geo.size.width, height: geo.size.height)
                } else {
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(spacing: 14) {
                            header.appearStagger(index: 0)
                            setTabs.appearStagger(index: 1)
                            grid(columns: geo.size.width >= 560 ? 4 : 3, firstIndex: 2)
                            statsCard.appearStagger(index: 7)
                        }
                        .padding(20)
                        .frame(maxWidth: 640)
                        .frame(maxWidth: .infinity)
                    }
                }
            }
            if celebrate {
                ConfettiView(colors: [Theme.setColor("A"), Theme.setColor("B"), Theme.setColor("C"),
                                      Theme.tierSwiftUI(4), Theme.tierSwiftUI(5), Theme.tierSwiftUI(11)],
                             count: 54, duration: 2.4)
                    .ignoresSafeArea()
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $detail) { (c: CharacterInfo) in
            AlbumDetail(info: c)
                .presentationDetents([.fraction(0.85), .large])
                .presentationDragIndicator(.visible)
        }
        .onAppear { takeFresh() }
        .task { await openDebugDetail() }
    }

    /// Runs once per visit: remembers what is new, opens on the set with the newest arrival.
    private func takeFresh() {
        guard !tookFresh else { return }
        tookFresh = true
        let arrivals = AlbumSeen.takeUnseen(app.profile)
        let newest: CharacterInfo? = Catalog.shared.characters
            .filter { (c: CharacterInfo) -> Bool in arrivals.contains(c.id) }
            .max { (a: CharacterInfo, b: CharacterInfo) -> Bool in a.tier < b.tier }
        // Without animating: the tab highlight and wash would otherwise slide over from the
        // default set while the screen zooms in.
        var restore = Transaction()
        restore.disablesAnimations = true
        withTransaction(restore) {
            fresh = arrivals
            set = newest?.set ?? app.profile.lastSet
        }
        guard newest != nil else { return }
        // The confetti and the haptic wait for the zoom to finish, so they land on a still screen.
        Task {
            try? await Task.sleep(for: .milliseconds(450))
            celebrate = true
            Haptics.shared.success()
        }
    }

    /// CI screenshots (`-uiScreen album3d -uiCharacter N`): show that character's set and open its detail.
    private func openDebugDetail() async {
        guard !debugOpened, DebugLaunch.screen == "album3d", let id = DebugLaunch.character,
              let c = Catalog.shared.characters.first(where: { (x: CharacterInfo) -> Bool in x.id == id }) else { return }
        debugOpened = true
        self.set = c.set
        // Let the navigation push finish before presenting the sheet.
        try? await Task.sleep(for: .milliseconds(700))
        detail = c
    }

    // MARK: Header and set tabs

    private var header: some View {
        let all = Catalog.shared.characters
        let have = all.filter { (c: CharacterInfo) -> Bool in app.profile.isUnlocked(c) }.count
        return VStack(spacing: 6) {
            // On one baseline: the smaller "/ 36" sits on the line, not floating in the middle.
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("图鉴")
                    .font(.system(size: 28, weight: .black, design: .rounded))
                CountUpText(value: have, font: .system(size: 28, weight: .black, design: .rounded), color: Theme.ink)
                Text("/ \(all.count)")
                    .font(.system(size: 20, weight: .heavy, design: .rounded))
                    .opacity(0.45)
            }
            .foregroundStyle(Theme.ink)
            Text("合成出来、或在对战中从对手那里抢到，就会收录")
                .font(.system(size: 13, weight: .medium, design: .rounded))
                .foregroundStyle(Theme.ink.opacity(0.7))
                .multilineTextAlignment(.center)
            if !fresh.isEmpty {
                Label("新收录 \(fresh.count) 只，点开看看！", systemImage: "sparkles")
                    .font(.system(size: 13, weight: .heavy, design: .rounded))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(LinearGradient(colors: [Color(hex: 0xFF6F91), Color(hex: 0xFF8A3D)],
                                                              startPoint: .leading, endPoint: .trailing)))
                    .shadow(color: Color(hex: 0xFF6F91).opacity(0.35), radius: 6, x: 0, y: 3)
                    .popIn(delay: 0.45)
                    .transition(AnyTransition.scale(scale: 0.6).combined(with: AnyTransition.opacity))
            }
        }
    }

    private var setTabs: some View {
        HStack(spacing: 8) {
            ForEach(Catalog.shared.sets) { (s: SetInfo) in
                setTab(s)
            }
        }
        // Only the tabs animate a set change: the grid swaps at once and its cells cascade in,
        // so two grids never cross-fade over each other.
        .animation(Theme.Motion.snappy, value: set)
    }

    /// One set: name, collection progress bar and count; the chosen tab is a raised white card.
    private func setTab(_ s: SetInfo) -> some View {
        let on = set == s.id
        let tint = Theme.setColor(s.id)
        let members = Catalog.shared.characters.filter { (c: CharacterInfo) -> Bool in c.set == s.id }
        let have = members.filter { (c: CharacterInfo) -> Bool in app.profile.isUnlocked(c) }.count
        let hasNew = members.contains { (c: CharacterInfo) -> Bool in fresh.contains(c.id) }
        return Button {
            guard set != s.id else { return }
            SoundEngine.shared.tap()
            Haptics.shared.select()
            switchedSet = true
            set = s.id
        } label: {
            VStack(spacing: 5) {
                Text("\(Theme.setEmoji(s.id)) \(Theme.setShortName(s.id))")
                    .font(.system(size: 14, weight: .heavy, design: .rounded))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                MeterBar(value: Double(have) / Double(max(members.count, 1)), color: tint, height: 6)
                Text(have == members.count ? "已集齐" : "\(have)/\(members.count)")
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .opacity(0.7)
            }
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity)
            .background {
                if on {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(Color.white.opacity(0.92))
                        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(tint, lineWidth: 2.5))
                        .shadow(color: tint.opacity(0.4), radius: 8, x: 0, y: 3)
                        .matchedGeometryEffect(id: "tab", in: tabSpace)
                } else {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(Color.white.opacity(0.45))
                }
            }
            .overlay(alignment: .topTrailing) {
                if hasNew {
                    NewTag(delay: 0.4)
                        .offset(x: 4, y: -7)
                        .transition(AnyTransition.scale(scale: 0.4).combined(with: AnyTransition.opacity))
                }
            }
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel("\(s.name)，已收录 \(have)/\(members.count)")
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    // MARK: Grid

    /// The cells cascade in as a diagonal wave from the top-left corner (row + column), so a
    /// whole row never pops at once. The first time they wait for the header (`firstIndex`); after
    /// a tab switch they start straight away.
    private func grid(columns: Int, firstIndex: Int) -> some View {
        let base = switchedSet ? 0 : firstIndex
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: columns), spacing: 10) {
            ForEach(1...12, id: \.self) { (tier: Int) in
                if let c = Catalog.shared.character(set: set, tier: tier) {
                    let wave = (tier - 1) / columns + (tier - 1) % columns
                    cell(c, tagDelay: Theme.Motion.cascade(base + wave, step: 0.05) + 0.3)
                        .appearStagger(index: base + wave, step: 0.05)
                }
            }
        }
        // A new set builds a new grid, so its cells cascade in again.
        .id(set)
    }

    /// `tagDelay`: when the "新" tag pops, just after the cell itself has landed.
    private func cell(_ c: CharacterInfo, tagDelay: Double) -> some View {
        let unlocked = app.profile.isUnlocked(c)
        let isNew = fresh.contains(c.id)
        let tierColor = Theme.tierSwiftUI(c.tier)
        return Button {
            SoundEngine.shared.tap()
            Haptics.shared.select()
            if isNew {
                withAnimation(Theme.Motion.snappy) { _ = fresh.remove(c.id) }
            }
            detail = c
        } label: {
            VStack(spacing: 5) {
                CharacterBadge(info: c, size: 72, locked: !unlocked)
                    .opacity(unlocked ? 1 : 0.55)
                Text(unlocked ? c.name : "？？？")
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                HStack(spacing: 3) {
                    Text("\(c.tier) 级")
                        .font(.system(size: 10.5, weight: .heavy, design: .rounded))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(Capsule().fill(tierColor.opacity(0.3)))
                        .overlay(Capsule().strokeBorder(tierColor, lineWidth: 1))
                    if c.skill != nil {
                        Image(systemName: "sparkles")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(Color(hex: 0xF5B700))
                    }
                    // In the label row, well clear of the picture.
                    if isNew {
                        NewTag(delay: tagDelay)
                            .transition(AnyTransition.scale(scale: 0.4).combined(with: AnyTransition.opacity))
                    }
                }
            }
            .foregroundStyle(Theme.ink)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity)
            .background {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color.white.opacity(unlocked ? 0.8 : 0.4))
                    .shadow(color: Theme.ink.opacity(unlocked ? 0.08 : 0), radius: 6, x: 0, y: 3)
            }
            .overlay {
                if isNew {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(Color(hex: 0xFF6F91).opacity(0.7), lineWidth: 2)
                }
            }
            .overlay(alignment: .topTrailing) {
                if !unlocked {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Theme.ink.opacity(0.35))
                        .padding(8)
                }
            }
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel(unlocked ? "\(c.name)，\(c.tier) 级\(isNew ? "，新收录" : "")" : "未收录，\(c.tier) 级")
    }

    // MARK: Stats

    private var statsCard: some View {
        let p = app.profile
        return GlassCard(cornerRadius: 20) {
            VStack(alignment: .leading, spacing: 10) {
                Text("我的战绩")
                    .font(.system(size: 15, weight: .heavy, design: .rounded))
                statRow(icon: "leaf.fill", tint: Theme.leaf, label: "段位") {
                    Text(Rank.title(xp: p.xp))
                }
                statRow(icon: "star.fill", tint: Color(hex: 0x4CB6E8),
                        label: "单人最高 \(Theme.setEmoji("A")) \(Theme.setEmoji("B")) \(Theme.setEmoji("C"))") {
                    Text("\(p.soloBest["A"] ?? 0) / \(p.soloBest["B"] ?? 0) / \(p.soloBest["C"] ?? 0)")
                }
                statRow(icon: "cpu.fill", tint: Color(hex: 0x8F7BEA), label: "人机对战") {
                    Text("\(p.versusWins) 胜 \(p.versusLosses) 负")
                }
                statRow(icon: "person.2.fill", tint: Color(hex: 0xFF7A59), label: "联机对战") {
                    Text("\(p.onlineWins) 胜 \(p.onlineLosses) 负")
                }
                statRow(icon: "link", tint: Color(hex: 0xFF9F43), label: "最长连锁") {
                    HStack(spacing: 2) {
                        CountUpText(value: p.bestChain, font: .system(size: 14, weight: .heavy, design: .rounded), color: Theme.ink)
                        Text("连")
                    }
                }
                statRow(icon: "crown.fill", tint: Theme.gold, label: "主角登场") {
                    HStack(spacing: 2) {
                        CountUpText(value: p.heroesCalled, font: .system(size: 14, weight: .heavy, design: .rounded), color: Theme.ink)
                        Text("次")
                    }
                }
            }
            .foregroundStyle(Theme.ink)
        }
    }

    private func statRow<Value: View>(icon: String, tint: Color, label: String,
                                      @ViewBuilder value: () -> Value) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 26, height: 26)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(tint.gradient))
                .accessibilityHidden(true)
            Text(label).opacity(0.7)
            Spacer(minLength: 6)
            value().fontWeight(.heavy)
        }
        .font(.system(size: 14, design: .rounded))
    }
}

/// Small "新" tag for characters collected since the album was last opened. Pops in (tilted, with
/// a little overshoot) `delay` seconds after it appears, then stays still.
private struct NewTag: View {
    var delay: Double = 0

    var body: some View {
        Text("新")
            .font(.system(size: 11, weight: .black, design: .rounded))
            .foregroundStyle(.white)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Capsule().fill(LinearGradient(colors: [Color(hex: 0xFF6F91), Color(hex: 0xFF8A3D)],
                                                      startPoint: .leading, endPoint: .trailing)))
            .shadow(color: Color(hex: 0xFF6F91).opacity(0.4), radius: 3, x: 0, y: 2)
            .rotationEffect(.degrees(-8))
            .popIn(delay: delay)
            .accessibilityHidden(true)
    }
}

/// One character up close: its 3D figure (2D silhouette while locked), skill and counts. The
/// arrows step through the rest of the set without closing the sheet. The blocks cascade in as
/// the sheet rises.
struct AlbumDetail: View {
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var current: CharacterInfo
    /// -1...1: how far the figure is slid out to the side (and faded). A step slides the old
    /// figure out, swaps while nothing is shown, then slides the new one in: only one figure at a
    /// time, so two characters never overlap. The name and skill fade out and back with it.
    @State private var slide: CGFloat = 0
    @State private var stepping = false

    init(info: CharacterInfo) {
        _current = State(initialValue: info)
    }

    var body: some View {
        let info = current
        let unlocked = app.profile.isUnlocked(info)
        let tint = Theme.setColor(info.set)
        let shown = 1 - Double(abs(slide))
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 14) {
                stage(info, unlocked: unlocked)
                    .padding(.top, 18)
                    .appearStagger(index: 1)
                nameBlock(info, unlocked: unlocked, tint: tint)
                    .opacity(shown)
                    .appearStagger(index: 2)
                if let skill = info.skillValue {
                    GlassCard(cornerRadius: 20) {
                        VStack(alignment: .leading, spacing: 8) {
                            Label(info.tier == 12 ? "主角大招「\(skill.title)」" : "技能「\(skill.title)」",
                                  systemImage: info.tier == 12 ? "crown.fill" : "sparkles")
                                .font(.system(size: 17, weight: .heavy, design: .rounded))
                                .foregroundStyle(Color(hex: 0xE09A00))
                            skillLine("对战", text: skill.versusText, tint: Color(hex: 0xFF7A59))
                            skillLine("单人", text: skill.soloText, tint: Color(hex: 0x4CB6E8))
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .opacity(shown)
                    .appearStagger(index: 3)
                }
                HStack(spacing: 12) {
                    countTile("合成次数", value: app.profile.madeCount(info), icon: "wand.and.stars", tint: Theme.leaf)
                    countTile("抢到次数", value: app.profile.trophyCount(info), icon: "hand.raised.fill", tint: Color(hex: 0xFF7A59))
                }
                .appearStagger(index: 4)
                if unlocked && ARQuickLook.canShow(info) {
                    Button {
                        SoundEngine.shared.tap()
                        ARQuickLook.present(info)
                    } label: {
                        Label("放到桌上看看", systemImage: "arkit")
                            .font(.system(size: 16, weight: .bold, design: .rounded))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 5)
                    }
                    .buttonStyle(.glass)
                    .padding(.top, 2)
                    .appearStagger(index: 5)
                }
            }
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, 24)
            .padding(.bottom, 28)
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
        }
        .background {
            ZStack {
                Theme.cream
                LinearGradient(colors: [tint.opacity(0.32), tint.opacity(0)], startPoint: .top, endPoint: .center)
                    .animation(Theme.Motion.fade, value: info.set)
            }
            .ignoresSafeArea()
        }
    }

    /// The figure between two step arrows; a new character slides in from the side it came from
    /// (with Reduce Motion it only fades).
    private func stage(_ info: CharacterInfo, unlocked: Bool) -> some View {
        let travel: CGFloat = reduceMotion ? 0 : 70
        return HStack(spacing: 6) {
            RoundIconButton(icon: "chevron.left", label: "上一个") { step(-1) }
            Group {
                if unlocked {
                    Character3DView(info)
                } else {
                    CharacterBadge(info: info, size: 150, locked: true)
                }
            }
            // The figure swaps at once while the stage is faded out (the step's own animation is
            // for the skill card and counts): never a cross-fade of two characters.
            .animation(nil, value: info.id)
            .frame(maxWidth: .infinity)
            .frame(height: 240)
            .offset(x: slide * travel)
            .scaleEffect(reduceMotion ? 1 : 1 - abs(slide) * 0.12)
            .opacity(1 - Double(abs(slide)))
            RoundIconButton(icon: "chevron.right", label: "下一个") { step(1) }
        }
    }

    private func nameBlock(_ info: CharacterInfo, unlocked: Bool, tint: Color) -> some View {
        VStack(spacing: 6) {
            Text(unlocked ? info.name : "？？？")
                .font(.system(size: 28, weight: .black, design: .rounded))
                .contentTransition(.opacity)
            HStack(spacing: 6) {
                Text("\(Theme.setEmoji(info.set)) \(Catalog.shared.set(info.set)?.name ?? "")")
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(tint.opacity(0.3)))
                Text("\(info.tier) 级")
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Theme.tierSwiftUI(info.tier).opacity(0.3)))
                    .overlay(Capsule().strokeBorder(Theme.tierSwiftUI(info.tier), lineWidth: 1))
            }
            .font(.system(size: 13, weight: .bold, design: .rounded))
            Text(unlocked ? "拖动转一转 · 轻点会跳" : "还没收录 · 合成出来或在对战中抢到就能解锁")
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .opacity(0.55)
                .multilineTextAlignment(.center)
        }
    }

    private func skillLine(_ tag: String, text: String, tint: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(tag)
                .font(.system(size: 11, weight: .heavy, design: .rounded))
                .foregroundStyle(.white)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(Capsule().fill(tint))
            Text(text)
                .font(.system(size: 14, weight: .medium, design: .rounded))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func countTile(_ title: String, value: Int, icon: String, tint: Color) -> some View {
        GlassCard(cornerRadius: 18) {
            VStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(tint)
                CountUpText(value: value, font: .system(size: 24, weight: .black, design: .rounded), color: Theme.ink)
                Text(title)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .opacity(0.65)
            }
            .frame(maxWidth: .infinity)
        }
    }

    /// Next / previous character of the same set, wrapping around: the old one leaves quickly,
    /// the swap happens while nothing is shown (the skill card comes or goes and the counts move
    /// smoothly), then the new one slides in and settles. The counts count to the new values.
    private func step(_ delta: Int) {
        guard !stepping else { return }
        let tier = (current.tier - 1 + delta + 12) % 12 + 1
        guard let next = Catalog.shared.character(set: current.set, tier: tier) else { return }
        stepping = true
        // "Next" leaves to the left and the new one comes in from the right; "previous" mirrors it.
        let out: CGFloat = delta > 0 ? -1 : 1
        withAnimation(Theme.Motion.exit) { slide = out }
        Task {
            try? await Task.sleep(for: .milliseconds(Int(Theme.Motion.quick * 1000) + 10))
            // Swapped while invisible, already on the side it enters from.
            withAnimation(Theme.Motion.gentle) { current = next }
            var jump = Transaction()
            jump.disablesAnimations = true
            withTransaction(jump) { slide = -out }
            // One frame later, so the slide-in starts from that side.
            try? await Task.sleep(for: .milliseconds(30))
            withAnimation(Theme.Motion.snappy) { slide = 0 }
            stepping = false
        }
    }
}
