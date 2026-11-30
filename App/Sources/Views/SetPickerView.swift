import MergeCore
import SwiftUI

/// Choose a character set (and AI difficulty for versus).
struct SetPickerView: View {
    let mode: GameMode
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selected = "A"
    @State private var level: AILevel = .normal
    /// The set whose tier ladder is running its little wave (just selected).
    @State private var wave: String?
    @Namespace private var levelSpace

    var body: some View {
        ZStack {
            PlayfulBackground()
            // A soft wash in the chosen set's colour (a plain gradient, no shapes).
            LinearGradient(colors: [Theme.setColor(selected).opacity(0.26), Theme.setColor(selected).opacity(0)],
                           startPoint: .top, endPoint: .center)
                .ignoresSafeArea()
                .allowsHitTesting(false)
                .animation(.easeInOut(duration: 0.45), value: selected)
            GeometryReader { geo in
                if geo.size.width > geo.size.height * 1.15 {
                    wideLayout(geo.size)
                } else {
                    tallLayout
                }
            }
        }
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            selected = app.profile.lastSet
            level = AILevel(rawValue: app.profile.lastAILevel) ?? .normal
        }
    }

    // MARK: Layouts

    /// Portrait: the cards scroll; the chosen one opens up to show its skills. Difficulty and the
    /// start button stay pinned at the bottom, so starting never needs a scroll.
    private var tallLayout: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 14) {
                heading.appearStagger(index: 0)
                ForEach(Catalog.shared.sets.indices, id: \.self) { (index: Int) in
                    let set = Catalog.shared.sets[index]
                    setCard(set, showSkills: selected == set.id)
                        .appearStagger(index: index + 1, step: 0.08)
                }
                if mode == .solo {
                    dailyButton.appearStagger(index: 4, step: 0.08)
                }
            }
            .padding(20)
            .frame(maxWidth: 600)
            .frame(maxWidth: .infinity)
        }
        .safeAreaInset(edge: .bottom) { startBar }
    }

    /// Wide screens (iPhone Duo inner display, landscape): the chosen set's skills and the start
    /// controls on the left, the set cards on the right, with a gap down the middle for the fold.
    private func wideLayout(_ size: CGSize) -> some View {
        HStack(alignment: .top, spacing: 40) {
            VStack(spacing: 12) {
                heading
                ScrollView(.vertical, showsIndicators: false) {
                    skillsPanel(selected)
                }
                .scrollBounceBehavior(.basedOnSize)
                startControls
            }
            .padding(.vertical, 12)
            .frame(maxWidth: 400)
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 12) {
                    ForEach(Catalog.shared.sets.indices, id: \.self) { (index: Int) in
                        setCard(Catalog.shared.sets[index], showSkills: false)
                            .appearStagger(index: index, step: 0.08)
                    }
                    if mode == .solo {
                        dailyButton.appearStagger(index: 3, step: 0.08)
                    }
                }
                .padding(.vertical, 12)
            }
            .frame(maxWidth: 400)
        }
        .padding(.horizontal, 24)
        .frame(width: size.width, height: size.height)
    }

    private var heading: some View {
        VStack(spacing: 4) {
            HStack(spacing: 8) {
                Image(systemName: modeIcon)
                    .font(.system(size: 21, weight: .heavy))
                    .foregroundStyle(modeTint)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.system(size: 26, weight: .black, design: .rounded))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            Text(hint)
                .font(.system(size: 14, weight: .medium, design: .rounded))
                .foregroundStyle(Theme.ink.opacity(0.7))
                .multilineTextAlignment(.center)
        }
    }

    // MARK: Start controls

    private var startBar: some View {
        startControls
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 6)
            .frame(maxWidth: 600)
            .frame(maxWidth: .infinity)
            .background {
                // Fades in over the top padding only, so the difficulty chips always sit on a
                // solid backdrop rather than over the scrolling cards.
                LinearGradient(stops: [.init(color: Theme.creamDeep.opacity(0), location: 0),
                                       .init(color: Theme.creamDeep, location: mode == .versusAI ? 0.13 : 0.22)],
                               startPoint: .top, endPoint: .bottom)
                    .ignoresSafeArea(edges: .bottom)
            }
    }

    private var startControls: some View {
        VStack(spacing: 10) {
            if mode == .versusAI {
                difficultyPicker
            }
            BigButton(title: startTitle,
                      subtitle: "\(Theme.setEmoji(selected)) \(Catalog.shared.set(selected)?.name ?? "")",
                      icon: "play.fill", tint: Theme.accent) { start() }
        }
    }

    /// Three chips; the coloured highlight slides to the chosen one.
    private var difficultyPicker: some View {
        HStack(spacing: 8) {
            ForEach(AILevel.allCases, id: \.self) { (l: AILevel) in
                let on = level == l
                Button {
                    guard level != l else { return }
                    SoundEngine.shared.tap()
                    Haptics.shared.select()
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.75)) { level = l }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: levelIcon(l))
                            .font(.system(size: 13, weight: .bold))
                            .symbolEffect(.bounce, value: on)
                        Text(l.title)
                            .font(.system(size: 15, weight: .heavy, design: .rounded))
                    }
                    .foregroundStyle(on ? Color.white : Theme.ink.opacity(0.75))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .background {
                        if on {
                            Capsule()
                                .fill(levelTint(l).gradient)
                                .shadow(color: levelTint(l).opacity(0.4), radius: 6, x: 0, y: 3)
                                .matchedGeometryEffect(id: "level", in: levelSpace)
                        } else {
                            Capsule().fill(Color.white.opacity(0.75))
                        }
                    }
                }
                .buttonStyle(PressableStyle())
                .accessibilityLabel("难度：\(l.title)")
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }

    private func levelIcon(_ l: AILevel) -> String {
        switch l {
        case .easy: "heart.fill"
        case .normal: "star.fill"
        case .hard: "flame.fill"
        }
    }

    private func levelTint(_ l: AILevel) -> Color {
        switch l {
        case .easy: Color(hex: 0x5CC46B)
        case .normal: Color(hex: 0x4CA8E8)
        case .hard: Color(hex: 0xF0566A)
        }
    }

    private var dailyButton: some View {
        let day = Daily.dayKey()
        let dset = Daily.set(day)
        return BigButton(title: "每日挑战",
                         subtitle: "今天全员同一副牌 · \(Catalog.shared.set(dset)?.name ?? "") · 今日最高 \(app.profile.dailyBest[day] ?? 0)",
                         icon: "calendar", tint: Color(hex: 0x5CC46B)) {
            app.open(.solo(set: dset, daily: true))
        }
    }

    // MARK: Texts

    private var title: String {
        switch mode {
        case .solo: "单人经典 · 选择角色组"
        case .versusAI: "人机对战 · 选择角色组"
        case .online: "联机对战 · 选择角色组"
        }
    }

    private var hint: String {
        switch mode {
        case .solo: "一直合成到罐子满为止，连锁越长分数越高"
        default: "每套角色有不同的技能和主角大招，双方可以选不同的组"
        }
    }

    private var startTitle: String {
        switch mode {
        case .solo: "开始"
        case .versusAI: "开始对战"
        case .online: "去创建 / 加入房间"
        }
    }

    private var modeIcon: String {
        switch mode {
        case .solo: "star.fill"
        case .versusAI: "cpu.fill"
        case .online: "person.2.fill"
        }
    }

    private var modeTint: Color {
        switch mode {
        case .solo: Color(hex: 0x4CB6E8)
        case .versusAI: Color(hex: 0x8F7BEA)
        case .online: Color(hex: 0xFF7A59)
        }
    }

    // MARK: Actions

    private func start() {
        app.updateProfile {
            $0.lastSet = selected
            $0.lastAILevel = level.rawValue
        }
        switch mode {
        case .solo: app.open(.solo(set: selected))
        case .versusAI: app.open(.versusAI(set: selected, level: level))
        case .online: app.open(.onlineLobby)
        }
    }

    private func choose(_ id: String) {
        guard selected != id else { return }
        SoundEngine.shared.tap()
        Haptics.shared.select()
        withAnimation(.spring(response: 0.42, dampingFraction: 0.82)) { selected = id }
        guard !reduceMotion else { return }
        // A little wave runs along the chosen set's tier ladder.
        wave = id
        Task {
            try? await Task.sleep(for: .milliseconds(220))
            if wave == id { wave = nil }
        }
    }

    // MARK: Cards

    private func skillCharacters(_ set: String) -> [CharacterInfo] {
        Catalog.shared.characters
            .filter { (c: CharacterInfo) -> Bool in c.set == set && c.skill != nil }
            .sorted { (a: CharacterInfo, b: CharacterInfo) -> Bool in a.tier < b.tier }
    }

    /// A set: its crown as a 3D figure (drag to turn, tap to hop), name, a 2D tier ladder and,
    /// when `showSkills`, its skills. Tapping anywhere else on the card chooses the set.
    private func setCard(_ set: SetInfo, showSkills: Bool) -> some View {
        let isOn = selected == set.id
        let tint = Theme.setColor(set.id)
        let crown = Catalog.shared.crown(of: set.id)
        let members = Catalog.shared.characters.filter { (c: CharacterInfo) -> Bool in c.set == set.id }
        let have = members.filter { (c: CharacterInfo) -> Bool in app.profile.isUnlocked(c) }.count
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                if let crown {
                    Character3DView(crown, interactive: true, autoSpin: true)
                        .frame(width: 84, height: 84)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(Theme.setEmoji(set.id)) \(set.name)")
                        .font(.system(size: 19, weight: .heavy, design: .rounded))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    Text("主角：\(crown?.name ?? "")")
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .opacity(0.7)
                    HStack(spacing: 6) {
                        cardChip("\(skillCharacters(set.id).count) 个技能", icon: "sparkles", tint: tint)
                        cardChip("已收录 \(have)/\(members.count)", icon: "book.fill", tint: tint)
                    }
                }
                Spacer(minLength: 4)
                Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 26, weight: .bold))
                    .foregroundStyle(isOn ? tint : Theme.ink.opacity(0.25))
                    .contentTransition(.symbolEffect(.replace))
                    .accessibilityHidden(true)
            }
            tierLadder(set.id)
            if showSkills {
                // Fades in where it sits: sliding would carry its badges over the tier ladder's.
                skillList(skillCharacters(set.id))
                    .transition(.opacity)
            }
        }
        .foregroundStyle(Theme.ink)
        .padding(14)
        .background {
            shape
                .fill(Color.white.opacity(isOn ? 0.9 : 0.55))
                .overlay {
                    // The chosen card takes a light wash of its set colour from the top.
                    shape.fill(LinearGradient(colors: [tint.opacity(isOn ? 0.26 : 0), tint.opacity(0)],
                                              startPoint: .top, endPoint: .center))
                }
                .shadow(color: isOn ? tint.opacity(0.45) : Theme.ink.opacity(0.06),
                        radius: isOn ? 14 : 6, x: 0, y: isOn ? 6 : 3)
        }
        .overlay(shape.strokeBorder(isOn ? tint : Color.clear, lineWidth: 3))
        .contentShape(shape)
        .onTapGesture { choose(set.id) }
        .pressBounce()
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { choose(set.id) }
    }

    private func cardChip(_ text: String, icon: String, tint: Color) -> some View {
        HStack(spacing: 3) {
            Image(systemName: icon).font(.system(size: 9, weight: .bold))
            Text(text).font(.system(size: 11, weight: .bold, design: .rounded))
        }
        .lineLimit(1)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(Capsule().fill(tint.opacity(0.22)))
    }

    /// The set's 12 tiers, side by side (each in its own square, so they never overlap). A just
    /// chosen set ripples once, left to right.
    private func tierLadder(_ set: String) -> some View {
        let waving = wave == set
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 1) {
                ForEach(1...12, id: \.self) { (tier: Int) in
                    if let c = Catalog.shared.character(set: set, tier: tier) {
                        CharacterBadge(info: c, size: 26, locked: !app.profile.isUnlocked(c) && tier > 5)
                            .offset(y: waving ? -5 : 0)
                            .animation(.spring(response: 0.24, dampingFraction: 0.55).delay(Double(tier) * 0.03),
                                       value: waving)
                    }
                }
            }
            // Room for the ripple, so it is not clipped by the scroll view.
            .padding(.vertical, 5)
        }
    }

    private func skillList(_ skills: [CharacterInfo]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(skills) { (c: CharacterInfo) in
                if let skill = c.skillValue {
                    HStack(alignment: .top, spacing: 8) {
                        CharacterBadge(info: c, size: 30)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 5) {
                                Text(c.tier == 12 ? "大招" : "\(c.tier)级")
                                    .font(.system(size: 11, weight: .heavy, design: .rounded))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Capsule().fill(Theme.tierSwiftUI(c.tier)))
                                Text("\(c.name)「\(skill.title)」")
                                    .font(.system(size: 13, weight: .heavy, design: .rounded))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.8)
                            }
                            Text(mode == .solo ? skill.soloText : skill.versusText)
                                .font(.system(size: 12, weight: .medium, design: .rounded))
                                .opacity(0.8)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Wide layout: the chosen set's skills, beside the cards.
    private func skillsPanel(_ set: String) -> some View {
        GlassCard(cornerRadius: 22) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "sparkles")
                        .foregroundStyle(Color(hex: 0xE09A00))
                    Text("\(Theme.setShortName(set)) · 技能")
                }
                .font(.system(size: 16, weight: .heavy, design: .rounded))
                skillList(skillCharacters(set))
            }
            .foregroundStyle(Theme.ink)
        }
    }
}
