import MergeCore
import SwiftUI

/// Character album: everything you have made or captured, with skills.
struct AlbumView: View {
    @Environment(AppModel.self) private var app
    @State private var set = "A"
    @State private var detail: CharacterInfo?
    @State private var debugOpened = false

    var body: some View {
        ZStack {
            PlayfulBackground()
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 14) {
                    let unlocked = Catalog.shared.characters.filter { app.profile.isUnlocked($0) }.count
                    Text("图鉴 \(unlocked)/\(Catalog.shared.characters.count)")
                        .font(.system(size: 28, weight: .black, design: .rounded)).foregroundStyle(Theme.ink)
                    Text("合成出来、或在对战中从对手那里抢到，就会收录")
                        .font(.system(size: 13, weight: .medium, design: .rounded)).foregroundStyle(Theme.ink.opacity(0.7))
                    Picker("角色组", selection: $set) {
                        ForEach(Catalog.shared.sets) { s in Text("\(Theme.setEmoji(s.id)) \(Theme.setShortName(s.id))").tag(s.id) }
                    }
                    .pickerStyle(.segmented)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                        ForEach(1...12, id: \.self) { tier in
                            if let c = Catalog.shared.character(set: set, tier: tier) { cell(c) }
                        }
                    }
                    statsCard
                }
                .padding(20)
                .frame(maxWidth: 600)
                .frame(maxWidth: .infinity)
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $detail) { c in
            AlbumDetail(info: c).presentationDetents([.fraction(0.85), .large])
        }
        .task { await openDebugDetail() }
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

    private func cell(_ c: CharacterInfo) -> some View {
        let unlocked = app.profile.isUnlocked(c)
        return Button {
            SoundEngine.shared.tap()
            detail = c
        } label: {
            VStack(spacing: 4) {
                CharacterBadge(info: c, size: 74, locked: !unlocked)
                Text(unlocked ? c.name : "？？？").font(.system(size: 13, weight: .bold, design: .rounded)).lineLimit(1)
                HStack(spacing: 3) {
                    Circle().fill(Theme.tierSwiftUI(c.tier)).frame(width: 8, height: 8)
                    Text("\(c.tier) 级").font(.system(size: 11, weight: .semibold, design: .rounded)).opacity(0.7)
                    if c.skill != nil { Image(systemName: "sparkles").font(.system(size: 10)).foregroundStyle(Color(hex: 0xF5B700)) }
                }
            }
            .foregroundStyle(Theme.ink)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 18).fill(.white.opacity(unlocked ? 0.75 : 0.4)))
        }
        .buttonStyle(PressableStyle())
    }

    private var statsCard: some View {
        let p = app.profile
        let rows: [(String, String)] = [
            ("段位", Rank.title(xp: p.xp)),
            ("单人最高（\(Theme.setEmoji("A")) / \(Theme.setEmoji("B")) / \(Theme.setEmoji("C"))）",
             "\(p.soloBest["A"] ?? 0) / \(p.soloBest["B"] ?? 0) / \(p.soloBest["C"] ?? 0)"),
            ("人机对战", "\(p.versusWins) 胜 \(p.versusLosses) 负"),
            ("联机对战", "\(p.onlineWins) 胜 \(p.onlineLosses) 负"),
            ("最长连锁", "\(p.bestChain) 连"),
            ("主角登场", "\(p.heroesCalled) 次"),
        ]
        return VStack(spacing: 8) {
            ForEach(rows, id: \.0) { r in
                HStack {
                    Text(r.0).opacity(0.7)
                    Spacer()
                    Text(r.1).fontWeight(.heavy)
                }
                .font(.system(size: 14, design: .rounded))
            }
        }
        .foregroundStyle(Theme.ink)
        .padding(16)
        .glassEffect(.regular, in: .rect(cornerRadius: 20))
    }
}

struct AlbumDetail: View {
    let info: CharacterInfo
    @Environment(AppModel.self) private var app

    var body: some View {
        let unlocked = app.profile.isUnlocked(info)
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 12) {
                if unlocked {
                    Character3DView(info)
                        .frame(maxWidth: .infinity)
                        .frame(height: 230)
                        .padding(.top, 16)
                } else {
                    CharacterBadge(info: info, size: 150, locked: true)
                        .padding(.top, 20)
                }
                VStack(spacing: 2) {
                    Text(unlocked ? info.name : "？？？").font(.system(size: 26, weight: .black, design: .rounded))
                    if unlocked {
                        Text("拖动转一转 · 轻点会跳")
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                            .opacity(0.55)
                    }
                }
                HStack(spacing: 6) {
                    Circle().fill(Theme.tierSwiftUI(info.tier)).frame(width: 12, height: 12)
                    Text("\(Catalog.shared.set(info.set)?.name ?? "") · \(info.tier) 级")
                        .font(.system(size: 14, weight: .semibold, design: .rounded)).opacity(0.75)
                }
                if let skill = info.skillValue {
                    VStack(spacing: 4) {
                        Text(info.tier == 12 ? "主角大招「\(skill.title)」" : "技能「\(skill.title)」")
                            .font(.system(size: 17, weight: .heavy, design: .rounded)).foregroundStyle(Color(hex: 0xE09A00))
                        Text("对战：\(skill.versusText)").font(.system(size: 14, weight: .medium, design: .rounded))
                        Text("单人：\(skill.soloText)").font(.system(size: 14, weight: .medium, design: .rounded)).opacity(0.75)
                    }
                    .multilineTextAlignment(.center)
                }
                HStack(spacing: 24) {
                    VStack {
                        Text("\(app.profile.madeCount(info))").font(.system(size: 22, weight: .bold, design: .rounded))
                        Text("合成次数").font(.system(size: 12, weight: .semibold, design: .rounded))
                    }
                    VStack {
                        Text("\(app.profile.trophyCount(info))").font(.system(size: 22, weight: .bold, design: .rounded))
                        Text("抢到次数").font(.system(size: 12, weight: .semibold, design: .rounded))
                    }
                }
                .padding(.top, 4)
                if unlocked && ARQuickLook.canShow(info) {
                    Button {
                        SoundEngine.shared.tap()
                        ARQuickLook.present(info)
                    } label: {
                        Label("放到桌上看看", systemImage: "arkit")
                            .font(.system(size: 16, weight: .bold, design: .rounded))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                    }
                    .buttonStyle(.glass)
                    .padding(.top, 6)
                }
            }
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, 24)
            .padding(.bottom, 28)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.cream)
    }
}
