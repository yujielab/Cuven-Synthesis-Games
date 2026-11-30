import MergeCore
import SwiftUI

/// Choose a character set (and AI difficulty for versus).
struct SetPickerView: View {
    let mode: GameMode
    @Environment(AppModel.self) private var app
    @State private var selected = "A"
    @State private var level: AILevel = .normal

    var body: some View {
        ZStack {
            PlayfulBackground()
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 14) {
                    Text(title).font(.system(size: 26, weight: .black, design: .rounded)).foregroundStyle(Theme.ink)
                    Text(hint).font(.system(size: 14, weight: .medium, design: .rounded))
                        .foregroundStyle(Theme.ink.opacity(0.7)).multilineTextAlignment(.center)
                    ForEach(Catalog.shared.sets) { set in
                        setCard(set)
                    }
                    if mode == .solo {
                        let day = Daily.dayKey()
                        let dset = Daily.set(day)
                        BigButton(title: "每日挑战", subtitle: "今天全员同一副牌 · \(Catalog.shared.set(dset)?.name ?? "") · 今日最高 \(app.profile.dailyBest[day] ?? 0)",
                                  icon: "calendar", tint: Color(hex: 0x5CC46B)) {
                            app.open(.solo(set: dset, daily: true))
                        }
                    }
                }
                .padding(20)
                .frame(maxWidth: 600)
                .frame(maxWidth: .infinity)
            }
            .safeAreaInset(edge: .bottom) { startBar }
        }
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            selected = app.profile.lastSet
            level = AILevel(rawValue: app.profile.lastAILevel) ?? .normal
        }
    }

    /// Difficulty and the start button stay pinned at the bottom, so starting never needs a scroll.
    private var startBar: some View {
        VStack(spacing: 10) {
            if mode == .versusAI {
                Picker("难度", selection: $level) {
                    ForEach(AILevel.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 4)
            }
            BigButton(title: startTitle, icon: "play.fill", tint: Theme.accent) { start() }
        }
        .padding(.horizontal, 20)
        .padding(.top, 18)
        .padding(.bottom, 6)
        .frame(maxWidth: 600)
        .frame(maxWidth: .infinity)
        .background {
            // Fades in over the top padding only, so the (translucent) difficulty switch
            // always sits on a solid backdrop rather than over the scrolling cards.
            LinearGradient(stops: [.init(color: Theme.creamDeep.opacity(0), location: 0),
                                   .init(color: Theme.creamDeep, location: mode == .versusAI ? 0.13 : 0.22)],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea(edges: .bottom)
        }
    }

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

    private func setCard(_ set: SetInfo) -> some View {
        let isOn = selected == set.id
        let skills = Catalog.shared.characters.filter { $0.set == set.id && $0.skill != nil }.sorted { $0.tier < $1.tier }
        return Button {
            selected = set.id
            SoundEngine.shared.tap()
            Haptics.shared.select()
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    CharacterBadge(info: Catalog.shared.crown(of: set.id), size: 58)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(Theme.setEmoji(set.id)) \(set.name)")
                            .font(.system(size: 19, weight: .heavy, design: .rounded))
                        Text("主角：\(Catalog.shared.crown(of: set.id)?.name ?? "")")
                            .font(.system(size: 13, weight: .semibold, design: .rounded)).opacity(0.7)
                    }
                    Spacer()
                    Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 24, weight: .bold))
                        .foregroundStyle(isOn ? Theme.setColor(set.id) : Theme.ink.opacity(0.25))
                }
                // tier ladder
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 1) {
                        ForEach(1...12, id: \.self) { tier in
                            CharacterBadge(info: Catalog.shared.character(set: set.id, tier: tier), size: 27,
                                           locked: !app.profile.isUnlocked(Catalog.shared.character(set: set.id, tier: tier)!) && tier > 5)
                        }
                    }
                }
                Group {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(skills) { c in
                            HStack(alignment: .top, spacing: 6) {
                                Text(c.tier == 12 ? "大招" : "\(c.tier)级")
                                    .font(.system(size: 11, weight: .heavy, design: .rounded))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 6).padding(.vertical, 2)
                                    .background(Capsule().fill(Theme.tierSwiftUI(c.tier)))
                                let skill = c.skillValue!
                                Text("\(c.name)「\(skill.title)」\(mode == .solo ? skill.soloText : skill.versusText)")
                                    .font(.system(size: 12, weight: .medium, design: .rounded))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
            }
            .foregroundStyle(Theme.ink)
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 22).fill(.white.opacity(isOn ? 0.85 : 0.55)))
            .overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(isOn ? Theme.setColor(set.id) : .clear, lineWidth: 3))
        }
        .buttonStyle(PressableStyle())
    }
}
